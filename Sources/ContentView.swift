import SwiftUI

struct ContentView: View {
    @ObservedObject var recorder: Recorder
    @Environment(\.colorScheme) private var scheme

    private var palette: Palette { Palette(scheme) }
    private var isRecording: Bool { recorder.phase == .recording }
    private var isPlaying: Bool { recorder.playing != nil }

    var body: some View {
        VStack(spacing: 14) {
            header
            screen
            keys
            recordings
        }
        .padding(.horizontal, 16)
        .padding(.top, 11)
        .frame(width: 380)
        .frame(minHeight: 640, idealHeight: 720, maxHeight: .infinity)
        .background(palette.body)
        .ignoresSafeArea()
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 2) {
            ForEach(Language.allCases) { language in
                let isSelected = recorder.language == language
                Button { recorder.language = language } label: {
                    Text(language.rawValue)
                        .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? palette.ink : palette.label)
                        .frame(width: 24, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(language.name)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .help(language.name)
            }
            Spacer()
            Text("ringtape")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(palette.ink)
        }
        .padding(.leading, 60) // room for the window buttons
        .frame(height: 16)
    }

    // MARK: - Screen

    private var screen: some View {
        VStack(spacing: 14) {
            HStack {
                Text(statusText).foregroundStyle(isRecording || isPlaying ? Palette.accent : Palette.screenLabel)
                Spacer()
                Text(recorder.playing?.pathExtension ?? recorder.format.rawValue).foregroundStyle(Palette.screenLabel)
            }
            .font(.tiny)

            Group {
                if let notice {
                    noticeView(notice)
                } else {
                    SoundRing(trace: recorder.trace, sweep: recorder.sweep,
                              mode: isRecording ? .recording : isPlaying ? .playing : .still)
                        .accessibilityElement()
                        .accessibilityLabel(L("Sound level"))
                        .accessibilityValue(L("%d percent", Int(currentLevel * 100)))
                }
            }
            .frame(height: 190)

            SegmentClock(seconds: Int(recorder.seconds), isLit: isRecording || isPlaying)
                .frame(height: 54)
                .accessibilityElement()
                .accessibilityLabel(isPlaying ? L("Playback position") : L("Recording time"))
                .accessibilityValue(Duration.seconds(Int(recorder.seconds)).formatted(.time(pattern: .hourMinuteSecond)))
        }
        .padding(16)
        .background(Palette.screen, in: RoundedRectangle(cornerRadius: 8))
    }

    private struct Notice {
        let title: String
        let detail: String
        var opensSettings = false
    }

    private var notice: Notice? {
        if let message = recorder.message {
            return Notice(title: L("Heads up"), detail: message)
        }
        if recorder.waitingForPermission {
            return Notice(title: L("Waiting for macOS"),
                          detail: L("Click Allow if you are asked for permission."))
        }
        if recorder.onlySilence {
            return Notice(title: isRecording ? L("Only silence so far") : L("Only silence recorded"),
                          detail: L("Is something playing? Then allow Ringtape to record system audio and start a new recording."),
                          opensSettings: true)
        }
        return nil
    }

    private func noticeView(_ notice: Notice) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Spacer(minLength: 0)
            Text(notice.title)
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(Palette.screenInk)
            Text(notice.detail)
                .font(.system(size: 13))
                .foregroundStyle(Palette.screenLabel)
                .lineLimit(5)
                .fixedSize(horizontal: false, vertical: true)
            if notice.opensSettings {
                Button(L("Open privacy settings"), action: recorder.openPrivacySettings)
                    .buttonStyle(.plain)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Palette.accent)
                    .padding(.top, 4)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var statusText: String {
        switch recorder.phase {
        case .idle: playingNumber.map { L("playing %@", Self.label($0)) } ?? L("ready")
        case .starting: L("starting")
        case .recording: L("recording")
        case .stopping: L("saving")
        }
    }

    private var currentLevel: Double {
        guard isRecording || isPlaying, recorder.sweep > 0 else { return 0 }
        return recorder.trace[(recorder.sweep - 1) % Recorder.traceLength]
    }

    private var playingNumber: Int? {
        recorder.recordings.firstIndex { isPlaying($0) }.map { recorder.recordings.count - $0 }
    }

    private func isPlaying(_ recording: Recorder.Recording) -> Bool {
        recorder.playing?.lastPathComponent == recording.url.lastPathComponent
    }

    private static func label(_ number: Int) -> String { String(format: "%02d", number) }

    // MARK: - Keys

    private var keys: some View {
        HStack(spacing: 16) {
            Button(action: recorder.toggle) {
                RoundedRectangle(cornerRadius: isRecording ? 4 : 15)
                    .fill(.white)
                    .frame(width: isRecording ? 26 : 30, height: isRecording ? 26 : 30)
            }
            .buttonStyle(KeyStyle(shape: Circle(), fill: Palette.accent))
            .frame(width: 116, height: 116)
            .keyboardShortcut("r")
            .disabled(recorder.phase == .starting || recorder.phase == .stopping)
            .accessibilityLabel(isRecording ? L("Stop and save") : L("Start recording"))
            .help((isRecording ? L("Stop and save") : L("Start recording")) + " (⌘R)")

            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    ForEach(RecordingFormat.allCases) { formatKey($0) }
                }
                Button(action: recorder.chooseFolder) {
                    HStack(spacing: 8) {
                        Image(systemName: "folder").font(.system(size: 14, weight: .light))
                        Text(recorder.folder.lastPathComponent)
                            .font(.tiny)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(palette.ink)
                    .padding(.horizontal, 12)
                }
                .buttonStyle(KeyStyle(shape: RoundedRectangle(cornerRadius: 8)))
                .accessibilityLabel(L("Choose a folder. Now: %@", recorder.folder.lastPathComponent))
                .help(L("Choose a folder. Now: %@", recorder.folder.path))
            }
            .frame(height: 116)
            .disabled(recorder.isBusy)
        }
        .padding(.bottom, 3)
    }

    private func formatKey(_ format: RecordingFormat) -> some View {
        let isSelected = recorder.format == format
        return Button { recorder.format = format } label: {
            VStack(alignment: .leading) {
                Circle()
                    .fill(isSelected ? Palette.accent : palette.label.opacity(0.45))
                    .frame(width: 6, height: 6)
                Spacer(minLength: 0)
                Text(format.rawValue)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isSelected ? palette.ink : palette.label)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(9)
        }
        .buttonStyle(KeyStyle(shape: RoundedRectangle(cornerRadius: 8)))
        .accessibilityLabel(format.label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .help(format.label)
    }

    // MARK: - Recordings

    private var recordings: some View {
        VStack(spacing: 0) {
            HStack {
                Text(L("recordings"))
                Spacer()
                Text("\(recorder.recordings.count)").monospacedDigit()
            }
            .font(.tiny)
            .foregroundStyle(palette.label)
            .padding(.bottom, 7)

            palette.line.frame(height: 1)

            if recorder.recordings.isEmpty {
                Text(L("Press the orange key to begin."))
                    .font(.system(size: 13))
                    .foregroundStyle(palette.label)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(recorder.recordings.enumerated()), id: \.element.id) { index, recording in
                            row(recording, number: recorder.recordings.count - index)
                            palette.line.frame(height: 1)
                        }
                    }
                }
                .scrollIndicators(.automatic)
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func row(_ recording: Recorder.Recording, number: Int) -> some View {
        VStack(spacing: 0) {
            rowInfo(recording, number: number)
            if isPlaying(recording) {
                Timeline(position: recorder.seconds, duration: recorder.playingDuration, onSeek: recorder.seek)
                    .frame(height: 22)
                    .padding(.bottom, 8)
            }
        }
    }

    private func rowInfo(_ recording: Recorder.Recording, number: Int) -> some View {
        HStack(spacing: 12) {
            Text(Self.label(number))
                .font(.system(size: 20, weight: .light).monospacedDigit())
                .foregroundStyle(palette.ink)
                .frame(minWidth: 28, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                Text(recording.date.formatted(dateStyle))
                    .font(.system(size: 13).monospacedDigit())
                    .foregroundStyle(palette.ink)
                Text("\(recording.url.pathExtension)  \(recording.bytes.formatted(.byteCount(style: .file).locale(recorder.language.locale)))")
                    .font(.tiny)
                    .foregroundStyle(palette.label)
            }
            Spacer()
            playButton(recording)
            rowButton("arrow.up.right", L("Show in Finder")) {
                NSWorkspace.shared.activateFileViewerSelecting([recording.url])
            }
        }
        .frame(height: 46)
        .help(recording.url.lastPathComponent)
    }

    private var dateStyle: Date.FormatStyle {
        Date.FormatStyle(locale: recorder.language.locale).day().month(.abbreviated).hour().minute()
    }

    /// A triangle that turns into an orange key with a square while this recording plays.
    private func playButton(_ recording: Recorder.Recording) -> some View {
        let isActive = isPlaying(recording)
        return Button { recorder.togglePlaying(recording.url) } label: {
            Image(systemName: isActive ? "stop.fill" : "play")
                .font(.system(size: isActive ? 11 : 13))
                .foregroundStyle(isActive ? .white : palette.ink)
                .frame(width: 30, height: 30)
                .background(isActive ? Palette.accent : .clear, in: Circle())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(recorder.isBusy)
        .opacity(recorder.isBusy ? 0.35 : 1)
        .accessibilityLabel(isActive ? L("Stop playing") : L("Play"))
        .help(isActive ? L("Stop playing") : recorder.isBusy ? L("You can play this after recording") : L("Play"))
    }

    private func rowButton(_ symbol: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13))
                .foregroundStyle(palette.ink)
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .help(title)
    }
}
