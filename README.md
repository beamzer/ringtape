# Ringtape

A small Mac app that records whatever your Mac is playing and saves it to a file.

*[Nederlands](#nederlands)*

![Ringtape while recording (light) and while playing a recording (dark)](docs/ringtape.png)

- Records all system audio, without a virtual audio driver. You keep hearing the sound, and the microphone is not used.
- Saves as M4A (AAC, 256 kbps) or WAV (16-bit).
- Plays recordings back in the app, with a timeline you can drag.
- Draws the last nine seconds of sound as a ring, while recording and during playback.
- English and Dutch, light and dark.

## Install

You need macOS 14.4 or later, on Apple silicon or Intel.

1. Download the zip from the [latest release](https://github.com/beamzer/ringtape/releases/latest) and open it.
2. Drag `Ringtape.app` to your Applications folder and open it.
3. macOS blocks the app the first time, because it is not notarized by Apple. Go to System Settings > Privacy & Security, scroll down and click **Open Anyway**.

### Build it yourself

You need Apple's Command Line Tools (`xcode-select --install`). Xcode is not needed.

```bash
./build.sh
```

This creates `Ringtape.app` in the project folder.

## Use

1. Press the orange key, or ⌘R, to start recording.
2. The first time, macOS asks whether Ringtape may record system audio. Allow it.
3. Press the key again to stop. The recording is saved in `Music/Ringtape`, unless you choose another folder.

Closing the window does not stop a recording. Quitting the app saves it first.

Ringtape follows the language of your Mac. Use **en** or **nl** at the top of the window to switch. The menu bar changes the next time you open the app.

## Good to know

- Everything your Mac plays is recorded, including notification sounds.
- Copy-protected films and series may come out silent.
- If you only record silence, check System Settings > Privacy & Security > Screen & System Audio Recording.
- The app is not signed with an Apple developer account. After each update, macOS may ask for permission again.
- A WAV recording stops at about 4 GB, which is roughly 6 hours at 48 kHz.

## How it works

Ringtape uses a Core Audio process tap, available since macOS 14.4. If you switch output devices while recording, for example by plugging in headphones, it is designed to reconnect and continue in the same file.

| File | Contents |
| --- | --- |
| `Sources/SystemAudioTap.swift` | Captures the system audio |
| `Sources/RecordingFile.swift` | Writes M4A and WAV files |
| `Sources/Recorder.swift` | State, recording, playback and files |
| `Sources/ContentView.swift`, `Sources/Design.swift` | The window and its parts |
| `Sources/Localization.swift`, `Resources/nl.lproj` | Languages |

To add a text, write `L("English text")` in the code and add the Dutch version to `Resources/nl.lproj/Localizable.strings`.

## Versions

You find the version under Ringtape > About Ringtape. The app does not check for updates.

To publish a new version, raise `CFBundleShortVersionString` in `Info.plist` and merge that to `main`. GitHub then builds the app and publishes the release. Without a new number, GitHub only checks that the app builds.

| Change | Example |
| --- | --- |
| Fixes only | 1.0.0 → 1.0.1 |
| New features | 1.0.0 → 1.1.0 |
| Something works differently than before | 1.0.0 → 2.0.0 |

## License

[MIT](LICENSE)

---

## Nederlands

Ringtape is een kleine Mac-app die opneemt wat je Mac afspeelt en dat als bestand bewaart.

**Installeren.** Je hebt macOS 14.4 of nieuwer nodig. Download de zip van de [nieuwste release](https://github.com/beamzer/ringtape/releases/latest), open hem en sleep `Ringtape.app` naar je map Programma's. De eerste keer houdt macOS de app tegen, omdat hij niet door Apple is gecontroleerd. Klik dan in Systeeminstellingen > Privacy en beveiliging op **Open toch**.

**Versie.** Die vind je in het menu Ringtape > Over Ringtape. De app zoekt niet zelf naar updates.

**Gebruiken.** Druk op de oranje toets of ⌘R om op te nemen, en nog een keer om te stoppen. De eerste keer vraagt macOS of Ringtape systeemgeluid mag opnemen. Opnames komen in `Muziek/Ringtape`, tenzij je een andere map kiest.

**Taal.** Ringtape volgt de taal van je Mac. Met **en** en **nl** bovenin het venster wissel je. De menubalk volgt als je de app opnieuw opent.

**Alleen stilte?** Kijk in Systeeminstellingen > Privacy en beveiliging of Ringtape systeemgeluid mag opnemen.

**Licentie.** [MIT](LICENSE): je mag de code gebruiken en aanpassen, zolang de licentietekst erbij blijft.
