import AVFoundation
import CoreAudio

struct RecorderError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

private func check(_ status: OSStatus, _ what: String) throws {
    guard status == noErr else { throw RecorderError(L("%@ failed (error %d).", what, status)) }
}

private func address(_ selector: AudioObjectPropertySelector,
                     _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
}

/// Listens in on everything the Mac plays, through a Core Audio process tap (macOS 14.4+).
/// The sound stays audible and the microphone is not used.
/// All methods must be called on `queue`.
final class SystemAudioTap: @unchecked Sendable {
    private let queue: DispatchQueue
    private let ioQueue = DispatchQueue(label: "ringtape.io", qos: .userInteractive)
    private let onBuffer: (AVAudioPCMBuffer) -> Void
    private let onFailure: (Error) -> Void

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var ioProcID: AudioDeviceIOProcID?

    private var isRunning = false
    private var restartPending = false
    private var outputDeviceID = AudioObjectID(kAudioObjectUnknown)
    private var outputSampleRate: Double = 0
    private var deviceListener: AudioObjectPropertyListenerBlock?

    init(queue: DispatchQueue,
         onBuffer: @escaping (AVAudioPCMBuffer) -> Void,
         onFailure: @escaping (Error) -> Void) {
        self.queue = queue
        self.onBuffer = onBuffer
        self.onFailure = onFailure
    }

    func start() throws {
        do {
            try open()
        } catch {
            close()
            throw error
        }
        isRunning = true
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.outputChanged() }
        deviceListener = listener
        var defaultDevice = address(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &defaultDevice, queue, listener)
        listenToSampleRate(add: true)
    }

    func stop() {
        isRunning = false
        if let listener = deviceListener {
            var defaultDevice = address(kAudioHardwarePropertyDefaultOutputDevice)
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &defaultDevice, queue, listener)
            listenToSampleRate(add: false)
            deviceListener = nil
        }
        close()
    }

    // MARK: - Output device changes while recording

    private func listenToSampleRate(add: Bool) {
        guard let listener = deviceListener, outputDeviceID != kAudioObjectUnknown else { return }
        var rate = address(kAudioDevicePropertyNominalSampleRate)
        if add {
            AudioObjectAddPropertyListenerBlock(outputDeviceID, &rate, queue, listener)
        } else {
            AudioObjectRemovePropertyListenerBlock(outputDeviceID, &rate, queue, listener)
        }
    }

    /// For example when headphones are plugged in: reconnect and continue in the same file.
    private func outputChanged() {
        guard isRunning, !restartPending else { return }
        restartPending = true
        queue.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.restart(attemptsLeft: 8) }
    }

    private func restart(attemptsLeft: Int) {
        guard isRunning else { restartPending = false; return }
        if let current = try? Self.defaultOutputDevice(), current == outputDeviceID,
           Self.sampleRate(of: current) == outputSampleRate, ioProcID != nil {
            restartPending = false
            return
        }
        listenToSampleRate(add: false)
        close()
        do {
            try open()
            listenToSampleRate(add: true)
            restartPending = false
        } catch {
            close()
            if attemptsLeft > 0 {
                queue.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                    self?.restart(attemptsLeft: attemptsLeft - 1)
                }
            } else {
                restartPending = false
                onFailure(error)
            }
        }
    }

    // MARK: - Core Audio

    private func open() throws {
        let output = try Self.defaultOutputDevice()
        outputDeviceID = output
        outputSampleRate = Self.sampleRate(of: output)
        let outputUID = try Self.uid(of: output)

        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        description.name = "Ringtape"
        description.uuid = UUID()
        description.isPrivate = true
        description.muteBehavior = .unmuted
        try check(AudioHardwareCreateProcessTap(description, &tapID), L("Listening to system audio"))

        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Ringtape",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapUIDKey: description.uuid.uuidString,
                kAudioSubTapDriftCompensationKey: true,
            ]],
        ]
        try check(AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &aggregateID),
                  L("Creating the recording device"))

        var streamDescription = try captureFormat()
        guard let format = AVAudioFormat(streamDescription: &streamDescription) else {
            throw RecorderError(L("The audio format of this system is not supported."))
        }

        let deliver = onBuffer
        try check(AudioDeviceCreateIOProcIDWithBlock(&ioProcID, aggregateID, ioQueue) { _, input, _, _, _ in
            // If the output device has inputs of its own (a USB headset), those come first; the tap is the last one.
            let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            guard let source = buffers.last, let data = source.mData, source.mDataByteSize > 0 else { return }
            let frames = source.mDataByteSize / format.streamDescription.pointee.mBytesPerFrame
            guard frames > 0, let copy = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames),
                  let target = copy.mutableAudioBufferList.pointee.mBuffers.mData else { return }
            copy.frameLength = frames
            memcpy(target, data, Int(frames * format.streamDescription.pointee.mBytesPerFrame))
            deliver(copy)
        }, L("Preparing the recording"))

        ignoreDeviceInputs()
        try check(AudioDeviceStart(aggregateID, ioProcID), L("Starting the recording"))
    }

    private func close() {
        if aggregateID != kAudioObjectUnknown {
            if let ioProcID {
                AudioDeviceStop(aggregateID, ioProcID)
                AudioDeviceDestroyIOProcID(aggregateID, ioProcID)
            }
            AudioHardwareDestroyAggregateDevice(aggregateID)
        }
        ioProcID = nil
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        if tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = AudioObjectID(kAudioObjectUnknown)
        }
    }

    private func inputStreams() -> [AudioStreamID] {
        var property = address(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(aggregateID, &property, 0, nil, &size) == noErr, size > 0 else { return [] }
        var streams = [AudioStreamID](repeating: 0, count: Int(size) / MemoryLayout<AudioStreamID>.size)
        guard AudioObjectGetPropertyData(aggregateID, &property, 0, nil, &size, &streams) == noErr else { return [] }
        return streams
    }

    private func captureFormat() throws -> AudioStreamBasicDescription {
        var result = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        if let stream = inputStreams().last {
            var property = address(kAudioStreamPropertyVirtualFormat)
            if AudioObjectGetPropertyData(stream, &property, 0, nil, &size, &result) == noErr, result.mSampleRate > 0 {
                return result
            }
        }
        var property = address(kAudioTapPropertyFormat)
        size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        try check(AudioObjectGetPropertyData(tapID, &property, 0, nil, &size, &result), L("Reading the audio format"))
        return result
    }

    /// Turns off any microphone inputs of the output device, so they are never opened.
    private func ignoreDeviceInputs() {
        let count = inputStreams().count
        guard count > 1, let ioProcID else { return }
        let headerSize = MemoryLayout<AudioHardwareIOProcStreamUsage>.offset(of: \.mStreamIsOn)!
        let size = headerSize + count * MemoryLayout<UInt32>.size
        let raw = UnsafeMutableRawPointer.allocate(byteCount: max(size, MemoryLayout<AudioHardwareIOProcStreamUsage>.size),
                                                   alignment: MemoryLayout<AudioHardwareIOProcStreamUsage>.alignment)
        defer { raw.deallocate() }
        raw.storeBytes(of: unsafeBitCast(ioProcID, to: UnsafeMutableRawPointer.self), as: UnsafeMutableRawPointer.self)
        raw.storeBytes(of: UInt32(count),
                       toByteOffset: MemoryLayout<AudioHardwareIOProcStreamUsage>.offset(of: \.mNumberStreams)!,
                       as: UInt32.self)
        for index in 0..<count {
            raw.storeBytes(of: index == count - 1 ? 1 : 0,
                           toByteOffset: headerSize + index * MemoryLayout<UInt32>.size, as: UInt32.self)
        }
        var property = address(kAudioDevicePropertyIOProcStreamUsage, kAudioObjectPropertyScopeInput)
        AudioObjectSetPropertyData(aggregateID, &property, 0, nil, UInt32(size), raw)
    }

    private static func defaultOutputDevice() throws -> AudioObjectID {
        var property = address(kAudioHardwarePropertyDefaultOutputDevice)
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        try check(AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &property, 0, nil, &size, &device),
                  L("Finding the output device"))
        guard device != kAudioObjectUnknown else { throw RecorderError(L("No sound output is available.")) }
        return device
    }

    private static func uid(of device: AudioObjectID) throws -> String {
        var property = address(kAudioDevicePropertyDeviceUID)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        try check(AudioObjectGetPropertyData(device, &property, 0, nil, &size, &value), L("Identifying the output device"))
        guard let value else { throw RecorderError(L("The output device was not recognized.")) }
        return value.takeRetainedValue() as String
    }

    private static func sampleRate(of device: AudioObjectID) -> Double {
        var property = address(kAudioDevicePropertyNominalSampleRate)
        var rate: Double = 0
        var size = UInt32(MemoryLayout<Double>.size)
        AudioObjectGetPropertyData(device, &property, 0, nil, &size, &rate)
        return rate
    }
}
