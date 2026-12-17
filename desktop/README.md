# Luga Listener desktop prototype

[Explore the desktop architecture](../docs/architecture-v2.html) or open the [original diagram](../docs/architecture.html). Both files work offline.

See the [language feasibility report](../docs/language-feasibility.md) for the Omnilingual and Whisper Small comparison.

## English corrections

Install llama.cpp with the llama-completion executable (on macOS, `brew install llama.cpp`). From the repository root, run the following commands.

```sh
python3 scripts/download_editor.py
dart desktop/tool/check_editor.dart .models
```

The downloader verifies the 1.12 GB [Qwen2.5 1.5B Instruct Q4_K_M](https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF) file. Keep it beside the speech model folders. Set STUDIO_MODELS_DIR for a custom location and LUGA_LLAMA for a custom executable. LUGA_EDITOR_CPU=1 disables GPU acceleration.

The right pane processes finalized captions and saved transcripts in local batches. Hide it to cancel. The app uses a short list of common English words and skips passages with non-Latin scripts. This heuristic can miss English and misclassify other languages. Numbers and large changes are checked, but names and meaning can still change. Review before copying. Suggestions are generated on demand and never written to the library or SRT. Windows uses a temporary prompt file removed after processing. macOS and Linux use standard input.

## Working with recordings

The sort menu beside Library orders results by creation date, title or caption count. Luga Listener remembers the order. Click **Select** to mark multiple rows, or Command-click / Ctrl-click a row. Shift-click selects a range. **Select all** applies to the current search results. Use **Delete selected** to review the count and choose what to move to Trash. With transcripts retained, transcript-only items are skipped. **Done** exits selection mode.


Use the trash icon in the toolbar to review a recording before deleting it. **Keep transcript and subtitles** is checked by default. This moves the library audio and imported source copy to system Trash. Clear the checkbox to move the entire session folder instead. Files outside the library are unaffected. Both apps use the same library, so a transcript-only entry also loses playback in Swift.

Click or drag the waveform to seek. Space toggles playback and Command-F or Ctrl-F focuses library search. Copy the transcript or export an SRT from the transcript toolbar.

Run commands from the repository root. The existing Swift app still builds separately with `make app`. The Rust core is in `engine`, the hardware and inference adapters are in `native`, and Flutter owns the screen and interaction state in `desktop/lib`.

## Test the core and Swift reference

```sh
cargo test --manifest-path engine/Cargo.toml
cargo run --manifest-path engine/Cargo.toml -- check ~/Documents/ParakeetStudio/*/
swift build -c release --arch arm64 --product FluidReference -debug-info-format none
ffmpeg -v error -i input.wav -ac 1 -ar 16000 -f f32le - |
  cargo run --manifest-path engine/Cargo.toml -- reference .build/release/FluidReference > reference.json
```

The reference process uses FluidAudio v3 on Apple silicon and may download models on first use. It stays alive between four-second requests. The JSON output is for evaluation only. The reference process does not copy audio or create a library entry.

## Portable CLI

Install Rust, the native build toolchain, and ALSA development headers on Linux. Building needs access to the Cargo registry and sherpa-onnx native libraries. Supply an extracted [sherpa-onnx Parakeet TDT v3 transducer](https://k2-fsa.github.io/sherpa/onnx/c-api/html/structSherpaOnnxOfflineRecognizerConfig.html) directory containing tokens.txt and encoder, decoder and joiner ONNX files. Both .int8.onnx and .onnx suffixes are accepted, with int8 preferred. Omnilingual CTC uses model.int8.onnx and tokens.txt instead.

```sh
cargo build --release --manifest-path native/Cargo.toml
native/target/release/parakeet_native devices
native/target/release/parakeet_native mic "$MODEL" ./sessions ""
ffmpeg -i input.caf -ac 1 -ar 16000 -c:a pcm_s16le input.wav
native/target/release/parakeet_native file "$MODEL" ./sessions input.wav
```

Use a device name in place of the empty string to override the default. Press Enter to stop. The capture queue holds eight seconds of audio. An overrun or device failure stops processing with an error. A failed run may leave a partial WAV without a session index. The last partial 20 ms microphone block may be lost. Parakeet uses four-second windows. Omnilingual prefers pauses after half a window, with an eight-second limit for live capture and a 24-second limit for file imports. Window boundaries can split words. The microphone produces revisable previews every half second. Slow machines skip stale previews to prioritize the saved transcript. The CLI command `preview MODEL LIBRARY AUDIO` replays a file at capture speed to test this path without recording. The latest and rolling mean in the app track estimated first previews. The metrics file measures finalized words.

Mono 16 kHz PCM16 WAV imports work directly. Install FFmpeg and ffprobe for other formats including CAF, MP3, M4A and stereo WAV. Converted imports retain a source copy alongside the normalized WAV.

Each successful run writes audio.wav, session.json, subtitles.srt and metrics.json in a new UUID directory. Session timestamps use seconds. Search rebuilds library.sqlite3 from the session folders and skips unreadable manifests. Existing Swift session metadata is supported. Legacy CAF playback uses a temporary WAV and leaves the source untouched. Playback speed changes also affect pitch. Leave original session folders intact.

## Build the desktop app

Install Flutter with desktop support, Python 3.10+, Cargo Expand and the matching bridge generator. On each host run

```sh
cargo install cargo-expand --version 1.0.127 --locked
cargo install flutter_rust_bridge_codegen --version 2.11.1 --locked
python3 scripts/package.py
```

The script generates bindings, builds the Rust library, runs widget tests and places the library beside the Flutter executable. The output is a local build. Verify native runtime dependencies on a clean machine before distributing it. No Windows installer, Linux distribution package or macOS notarization is provided.

The default library is ~/Documents/ParakeetStudio. Set STUDIO_ROOT to use a separate test library, STUDIO_MODEL to prefill the model path and STUDIO_LIBRARY to override the native library location. Refresh devices or switch models between sessions. Use Transcribe audio to pick a file or Record to capture live audio. Automatic input prefers the highest nominal sample rate, then up to two channels. Select a cue to seek or drag the playback slider. Export SRT saves a copy. The model path and Analytics switch are remembered in .desktop.json inside the library.

### Check the macOS release with real speech

The macOS build targets macOS 12 or later and the host CPU architecture. Models stay outside the signed app. Install all seven models from the repository root with Python 3.10+ and curl. The downloader checks SHA-256 for new downloads and skips installed models.

```sh
python3 scripts/download_models.py
```

Restart the app after installation. Open the model selector at the bottom of the sidebar between sessions. The app remembers your selection.

| Dropdown option | Use |
|---|---|
| Parakeet v3 | Multilingual NeMo transducer |
| Parakeet 110M | Small English transducer |
| Omnilingual 300M | CTC v2 with automatic recognition including Malayalam, Hindi and Tamil |
| Omnilingual 1B | Larger CTC v2 for the same languages, with higher inference cost |
| Whisper Small | Experimental multilingual decoder with an optional language hint |
| Whisper Small.en | English-only Whisper |
| Zipformer Small | Lightweight English transducer |

Whisper Small offers Automatic, English, Malayalam, Hindi and Tamil. The setting persists. Whisper delivers phrase-level timings after pauses or six seconds and skips partial previews. For low-latency English, try Zipformer Small or Parakeet 110M. See [release and test instructions](../docs/releases.md).

Omnilingual uses no forced language setting. Its word timings are estimated from character timestamps. Scripts without spaces may display a full phrase as one highlight. Model accuracy and punctuation vary by language. **Add model folder** accepts compatible local NeMo transducer or Omnilingual CTC folders. Set `STUDIO_MODELS_DIR` to relocate the model directory. An explicit `STUDIO_MODEL` overrides the saved choice at launch.

After packaging, test the generated Dart bindings, streamed transcript, saved audio and SQLite search in a temporary library. Then launch the release with the model field populated.

```sh
export STUDIO_MODEL="$PWD/.models/sherpa-onnx-nemo-parakeet-tdt-0.6b-v3-int8"
bin="$PWD/desktop/build/macos/Build/Products/Release/Luga Listener.app/Contents/MacOS"
dart desktop/tool/check_transcription.dart "$bin/libparakeet_native.dylib" "$STUDIO_MODEL" "$STUDIO_MODEL/test_wavs/en.wav"
dart desktop/tool/check_models.dart "$bin/libparakeet_native.dylib" .models
"$bin/Luga Listener"
```

The second check switches through all seven models, repeats Whisper with English selected and returns to v3, verifies recognition and waveform data, and cleans up a temporary library. If the local feasibility samples exist, it also verifies timed words, subtitles and search in all three Indic scripts. Append `--trash` to test both Trash actions on the generated sample sessions.

An optional domain.json in the library root provides single-word spelling correction and searchable parent concepts. For example

```json
{"aliases":{"postgres":"PostgreSQL"},"parents":{"PostgreSQL":"Database","Database":"Software"}}
```

Aliases apply after recognition and use lower-case keys. Parent links use canonical spelling. This does not change decoder probabilities.

## Compare on Apple silicon

```sh
scripts/benchmark.sh recording.wav "$MODEL" new-results-folder
python3 scripts/compare.py human-timed-session.json new-results-folder/sessions/*/session.json
```

Both paths use the same PCM samples and warm up on silence. Inspect reference.log and native.log for process CPU time and peak resident memory from macOS time. The reference includes a child process. Use metrics.json and the reference log for inference time and word delays. File runs estimate emission time from the window end plus decode time, without simulating backlog. Microphone runs use elapsed wall time. The comparison reports normalized word edit distance and mean absolute start-time difference for matching words. A machine transcript measures agreement only. Use reviewed human timestamps and text to assess accuracy.

Before switching away from Swift, validate portable decoding offline, sustained microphone capture for an hour, input disconnects and switching, model changes, vocabulary effects, CAF playback, search and package startup on macOS, Linux and Windows. Benchmark before deciding whether to ship a FluidAudio adapter.
