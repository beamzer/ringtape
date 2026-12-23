import AppKit
import AVFoundation

@MainActor
final class Recorder: ObservableObject {
    enum Phase { case idle, starting, recording, stopping }

    struct Recording: Identifiable, Equatable {
        let url: URL
        let date: Date
        let bytes: Int
        var id: URL { url }
    }

    @Published private(set) var phase = Phase.idle
    /// What the clock shows: the length of the recording, or the position during playback.
    @Published private(set) var seconds: Double = 0
    /// The recording that is playing now.
    @Published private(set) var playing: URL?
    @Published private(set) var playingDuration: Double = 0
    /// Levels as a ring buffer: `sweep` counts the samples, the newest is at `(sweep - 1) % traceLength`.
    @Published private(set) var trace = [Double](repeating: 0, count: Recorder.traceLength)
    @Published private(set) var sweep = 0
    nonisolated static let traceLength = 180
    @Published private(set) var recordings: [Recording] = []
    @Published private(set) var message: String?
    /// Nothing but silence: either nothing is playing, or macOS has not granted permission.
    @Published private(set) var onlySilence = false
    /// macOS blocks the start for as long as its permission prompt is open.
    @Published private(set) var waitingForPermission = false
    @Published var language = Language.current {
        didSet {
            Language.current = language
            UserDefaults.standard.set([language.rawValue], forKey: "AppleLanguages")
        }
    }
    @Published var format: RecordingFormat {
        didSet { UserDefaults.standard.set(format.rawValue, forKey: "format") }
    }
    @Published var folder: URL {
        didSet {
            UserDefaults.standard.set(folder.path, forKey: "folder")
            refreshRecordings()
        }
    }

    private let engineQueue = DispatchQueue(label: "ringtape.engine", qos: .userInitiated)
    private var tap: SystemAudioTap?
    private var file: RecordingFile?
    private var timer: Timer?
    private var activity: NSObjectProtocol?
    private var afterStop: [() -> Void] = []
    private var player: AVAudioPlayer?
    private var playerTimer: Timer?
    /// The same file as `player`, to read the level at the playback position.
    private var meterFile: AVAudioFile?

    var isBusy: Bool { phase != .idle }

    init() {
        let defaults = UserDefaults.standard
        format = defaults.string(forKey: "format").flatMap(RecordingFormat.init) ?? .m4a
        folder = defaults.string(forKey: "folder").map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.urls(for: .musicDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Ringtape", isDirectory: true)
        refreshRecordings()
    }

    func toggle() {
        switch phase {
        case .idle: start()
        case .recording: stop()
        case .starting, .stopping: break
        }
    }

    func start() {
        guard phase == .idle else { return }
        // Otherwise the playback itself would end up in the new recording.
        stopPlaying()
        message = nil
        onlySilence = false
        seconds = 0
        clearTrace()

        let url: URL
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            url = newFileURL()
        } catch {
            message = L("The recordings folder cannot be used: %@", error.localizedDescription)
            return
        }

        phase = .starting
        let fail: (Error) -> Void = { [weak self] error in
            DispatchQueue.main.async { self?.stop(because: error) }
        }
        let file = RecordingFile(url: url, format: format, onFailure: fail)
        let tap = SystemAudioTap(queue: engineQueue, onBuffer: { file.append($0) }, onFailure: fail)
        self.file = file
        self.tap = tap

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, self.phase == .starting, self.tap === tap else { return }
            self.waitingForPermission = true
        }
        engineQueue.async {
            let result = Result { try tap.start() }
            DispatchQueue.main.async { self.didStart(result) }
        }
    }

    private func didStart(_ result: Result<Void, Error>) {
        waitingForPermission = false
        switch result {
        case .success:
            phase = .recording
            activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled],
                                                             reason: "Recording audio")
            let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        case .failure(let error):
            message = error.localizedDescription
            tap = nil
            file = nil
            finishStopping()
        }
    }

    private func tick() {
        guard phase == .recording, let status = file?.takeStatus() else { return }
        seconds = status.seconds
        addToTrace(peak: status.level)
        onlySilence = !status.hasSound && status.seconds > 4
    }

    private func clearTrace() {
        trace = [Double](repeating: 0, count: Self.traceLength)
        sweep = 0
    }

    private func addToTrace(peak: Float) {
        // Scale from -60 dB (empty) to 0 dB (full).
        let decibels = 20 * log10(max(Double(peak), 0.001))
        trace[sweep % Self.traceLength] = min(max((decibels + 60) / 60, 0), 1)
        sweep += 1
    }

    func stop(because error: Error? = nil) {
        guard phase == .recording, let tap, let file else { return }
        phase = .stopping
        timer?.invalidate()
        timer = nil
        engineQueue.async {
            tap.stop()
            let status = file.finish()
            DispatchQueue.main.async { self.didStop(file.url, status, error) }
        }
    }

    private func didStop(_ url: URL, _ status: RecordingFile.Status?, _ error: Error?) {
        tap = nil
        file = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        if let status {
            seconds = status.seconds
            onlySilence = !status.hasSound
        }
        if let error {
            message = error.localizedDescription
        } else if status == nil {
            message = L("Nothing was recorded.")
        }
        refreshRecordings()
        finishStopping()
    }

    private func finishStopping() {
        phase = .idle
        let actions = afterStop
        afterStop = []
        actions.forEach { $0() }
    }

    /// For quitting the app: finish the file properly first.
    func stopThen(_ action: @escaping () -> Void) {
        // While starting there is no file yet and the permission prompt may still be open, so do not wait for it.
        guard phase == .recording || phase == .stopping else { action(); return }
        afterStop.append(action)
        stop()
    }

    // MARK: - Playback

    func togglePlaying(_ url: URL) {
        if playing == url { stopPlaying() } else { play(url) }
    }

    func play(_ url: URL) {
        guard phase == .idle else { return }
        stopPlaying()
        message = nil
        onlySilence = false
        do {
            let player = try AVAudioPlayer(contentsOf: url)
            meterFile = try AVAudioFile(forReading: url)
            guard player.play() else { throw RecorderError(L("Playback does not start.")) }
            self.player = player
            playing = url
            playingDuration = player.duration
        } catch {
            meterFile = nil
            message = L("This recording cannot be played. The file may be damaged or incomplete.")
            return
        }
        seconds = 0
        clearTrace()
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.playerTick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        playerTimer = timer
    }

    func stopPlaying() {
        playerTimer?.invalidate()
        playerTimer = nil
        player?.stop()
        player = nil
        meterFile = nil
        playing = nil
    }

    func seek(to position: Double) {
        guard let player else { return }
        // Stay just before the end: exactly at the end AVAudioPlayer starts over.
        player.currentTime = min(max(position, 0), max(player.duration - 0.05, 0))
        seconds = player.currentTime
        if let meterFile {
            meterFile.framePosition = min(AVAudioFramePosition(seconds * meterFile.processingFormat.sampleRate),
                                          meterFile.length)
        }
    }

    private func playerTick() {
        guard let player else { return }
        guard player.isPlaying else {
            seconds = playingDuration
            stopPlaying()
            return
        }
        seconds = player.currentTime
        addToTrace(peak: peak(upTo: seconds))
    }

    /// Highest peak between the previous sample and `position`, read straight from the file.
    private func peak(upTo position: Double) -> Float {
        guard let file = meterFile else { return 0 }
        let rate = file.processingFormat.sampleRate
        let end = min(AVAudioFramePosition(position * rate), file.length)
        // After a hiccup, skip ahead instead of catching up on everything.
        if end - file.framePosition > AVAudioFramePosition(rate / 2) {
            file.framePosition = end - AVAudioFramePosition(rate / 20)
        }
        let count = end - file.framePosition
        guard count > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(count)),
              (try? file.read(into: buffer, frameCount: AVAudioFrameCount(count))) != nil,
              let channels = buffer.floatChannelData else { return 0 }
        var peak: Float = 0
        for channel in 0..<Int(buffer.format.channelCount) {
            for frame in 0..<Int(buffer.frameLength) { peak = max(peak, abs(channels[channel][frame])) }
        }
        return peak
    }

    // MARK: - Files

    private func newFileURL() -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let name = "\(L("Recording")) \(formatter.string(from: Date()))"
        var url = folder.appendingPathComponent("\(name).\(format.rawValue)")
        var number = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(name) (\(number)).\(format.rawValue)")
            number += 1
        }
        return url
    }

    func refreshRecordings() {
        let keys: Set<URLResourceKey> = [.creationDateKey, .fileSizeKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys),
                                                                  options: .skipsHiddenFiles)) ?? []
        recordings = files
            .filter { url in
                // Recordings made in either language belong in the list.
                ["Recording ", "Opname "].contains { url.lastPathComponent.hasPrefix($0) }
                    && RecordingFormat(rawValue: url.pathExtension) != nil
            }
            .filter { !isBusy || $0.lastPathComponent != file?.url.lastPathComponent }
            .map { url in
                let values = try? url.resourceValues(forKeys: keys)
                return Recording(url: url, date: values?.creationDate ?? .distantPast, bytes: values?.fileSize ?? 0)
            }
            .sorted { $0.date > $1.date }
        // Deleted, or another folder chosen: without a row in the list there is no stop button either.
        if let playing, !recordings.contains(where: { $0.url.lastPathComponent == playing.lastPathComponent }) {
            stopPlaying()
        }
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = folder
        panel.prompt = L("Choose")
        panel.message = L("Choose the folder where recordings are saved.")
        if panel.runModal() == .OK, let url = panel.url { folder = url }
    }

    func openPrivacySettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
    }
}
