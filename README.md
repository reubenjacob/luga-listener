# Luga Listener

Local desktop transcription, playback, searchable recordings and subtitle export. The Flutter interface uses a Rust engine with seven downloadable speech models and optional on-device English correction. Audio and transcripts stay on the computer.

- [Build the desktop app and install models](desktop/README.md)
- [Architecture](docs/architecture-v2.html)
- [Language evaluation](docs/language-feasibility.md)
- [Desktop tests and macOS updates](docs/releases.md)

## Original Swift application · Parakeet Studio

A native macOS desktop app for live recording and transcription of existing audio files with NVIDIA Parakeet TDT. FluidAudio runs the Core ML model locally on Apple silicon. The model downloads once on first launch; after it is cached, inference runs without a network connection. Recordings and imported source audio are stored with SRT subtitles in `~/Documents/ParakeetStudio`.

## Requirements

- Apple silicon Mac only (arm64)
- macOS 14 or newer
- Xcode command line tools / Swift 6

## Build and launch

```sh
make app
open ".build/Parakeet Studio.app"
```

The app asks for microphone access on first recording. Use the input menu to select an input or keep Automatic, which prefers the highest nominal sample rate and then up to two channels. Import an existing audio file with **Transcribe audio**. Each session has its own folder with the recorded or imported audio, `subtitles.srt`, and `session.json`. Choose Export SRT from a recording to save a subtitle copy elsewhere.

Model files are fetched from FluidAudio's model registry at first launch. After they are cached, transcription is performed locally.

## Flutter and Rust migration

The original Swift app remains the working macOS reference. The [desktop prototype](desktop/README.md) has separate Rust and Flutter build paths. It is experimental and has not passed the portable inference or packaging checks.
