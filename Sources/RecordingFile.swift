import AVFoundation

enum RecordingFormat: String, CaseIterable, Identifiable {
    case m4a, wav
    var id: String { rawValue }
    var label: String {
        switch self {
        case .m4a: L("M4A (compact)")
        case .wav: L("WAV (uncompressed)")
        }
    }

    fileprivate func settings(for inputRate: Double) -> [String: Any] {
        switch self {
        case .m4a:
            [AVFormatIDKey: kAudioFormatMPEG4AAC,
             AVSampleRateKey: inputRate == 44100 ? 44100.0 : 48000.0,
             AVNumberOfChannelsKey: 2,
             AVEncoderBitRateKey: 256_000]
        case .wav:
            [AVFormatIDKey: kAudioFormatLinearPCM,
             AVSampleRateKey: inputRate,
             AVNumberOfChannelsKey: 2,
             AVLinearPCMBitDepthKey: 16,
             AVLinearPCMIsFloatKey: false,
             AVLinearPCMIsBigEndianKey: false]
        }
    }
}

/// Writes incoming buffers on its own queue, so a slow disk does not disturb the recording.
final class RecordingFile: @unchecked Sendable {
    struct Status {
        var seconds: Double = 0
        var level: Float = 0
        var hasSound = false
    }

    let url: URL
    private let format: RecordingFormat
    private let onFailure: (Error) -> Void
    private let queue = DispatchQueue(label: "ringtape.file", qos: .userInitiated)
    private var file: AVAudioFile?
    private var converter: AVAudioConverter?
    private var failed = false

    private let lock = NSLock()
    private var status = Status()

    /// A WAV file cannot be larger than 4 GB.
    private static let maxWavFrames: AVAudioFramePosition = 4_200_000_000 / 4

    init(url: URL, format: RecordingFormat, onFailure: @escaping (Error) -> Void) {
        self.url = url
        self.format = format
        self.onFailure = onFailure
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        queue.async { [self] in
            guard !failed else { return }
            do {
                try write(buffer)
            } catch {
                failed = true
                onFailure(error)
            }
        }
    }

    /// Returns the status and resets the level for the next sample.
    func takeStatus() -> Status {
        lock.withLock {
            defer { status.level = 0 }
            return status
        }
    }

    /// Finishes the file. Returns `nil` if nothing was recorded.
    func finish() -> Status? {
        queue.sync {
            guard let file else { return nil }
            if !failed { try? flushConverter() }
            if #available(macOS 15.0, *) { file.close() }
            self.file = nil
            return lock.withLock { status }
        }
    }

    private func write(_ buffer: AVAudioPCMBuffer) throws {
        let file = try self.file ?? {
            let created = try AVAudioFile(forWriting: url,
                                          settings: format.settings(for: buffer.format.sampleRate),
                                          commonFormat: .pcmFormatFloat32, interleaved: true)
            self.file = created
            return created
        }()

        measure(buffer)

        if buffer.format == file.processingFormat {
            try flushConverter()
            try file.write(from: buffer)
        } else {
            if converter?.inputFormat != buffer.format {
                try flushConverter()
                converter = AVAudioConverter(from: buffer.format, to: file.processingFormat)
            }
            try convert(buffer, into: file)
        }

        lock.withLock { status.seconds = Double(file.length) / file.processingFormat.sampleRate }
        if format == .wav, file.length >= Self.maxWavFrames {
            throw RecorderError(L("The WAV file has reached its maximum size. Everything up to now has been saved."))
        }
    }

    private func flushConverter() throws {
        guard converter != nil, let file else { return }
        try convert(nil, into: file)
        converter = nil
    }

    /// Converts to the format of the file; `nil` flushes the last samples.
    private func convert(_ input: AVAudioPCMBuffer?, into file: AVAudioFile) throws {
        guard let converter else { throw RecorderError(L("This audio format cannot be converted.")) }
        let ratio = converter.outputFormat.sampleRate / converter.inputFormat.sampleRate
        let capacity = AVAudioFrameCount(Double(input?.frameLength ?? 0) * ratio) + 4096
        guard let output = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: capacity) else { return }
        var pending = input
        var conversionError: NSError?
        converter.convert(to: output, error: &conversionError) { _, inputStatus in
            if let next = pending {
                pending = nil
                inputStatus.pointee = .haveData
                return next
            }
            inputStatus.pointee = input == nil ? .endOfStream : .noDataNow
            return nil
        }
        if let conversionError { throw conversionError }
        if output.frameLength > 0 { try file.write(from: output) }
    }

    private func measure(_ buffer: AVAudioPCMBuffer) {
        guard buffer.format.commonFormat == .pcmFormatFloat32 else { return }
        var peak: Float = 0
        for part in UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList) {
            guard let data = part.mData?.assumingMemoryBound(to: Float.self) else { continue }
            for index in 0..<Int(part.mDataByteSize) / MemoryLayout<Float>.size { peak = max(peak, abs(data[index])) }
        }
        lock.withLock {
            status.level = max(status.level, peak)
            if peak > 0 { status.hasSound = true }
        }
    }
}
