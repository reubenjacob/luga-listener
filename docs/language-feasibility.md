# Luga Listener · Local language feasibility

## Recommendation

Use **Omnilingual ASR CTC 300M v2** for Malayalam, Hindi and Tamil. Both candidates fit the memory budget on this 24 GB M4 Pro. Only Omnilingual delivered useful output in all three languages on this small sample. These measurements come from standalone Rust experiments. Omnilingual has since joined the two Parakeet models in the desktop menu. Whisper remains experimental.

## Results

Five human recordings per language from the [Google FLEURS development splits](https://huggingface.co/datasets/google/fleurs), about 202 seconds in total. Selected the first five files per language in archive order with matching transcripts and WAV size no larger than 1,600,000 bytes. No user recordings were used. The selection favors short, read speech. It cannot establish conversational accuracy, dialect coverage or mixed-language quality.

| Language | Audio | Omnilingual whole clip | Omnilingual 4 s windows | Whisper Small whole clip |
|---|---:|---:|---:|---:|
| Malayalam | 82.0 s | 8.3% | 15.3% | 149.9% |
| Hindi | 63.9 s | 8.1% | 21.8% | 25.4% |
| Tamil | 55.7 s | 15.4% | 20.2% | 22.5% |

Lower is better. The percentages are character error rates computed as total Unicode code-point edit distance divided by total reference code points. Both texts were case folded and NFC normalized, retaining only letters, marks and numbers. Spaces and punctuation were excluded. Repetitive insertions can push the error above 100%, as happened with Malayalam in Whisper. A second Omnilingual pass used 57 independent four-second windows, padding tails shorter than half a second to half a second. The scoring script concatenates window outputs per clip.

| CPU inference, four threads | Peak process RSS | Total decode time | Decode time / audio time |
|---|---:|---:|---:|
| Omnilingual 300M v2 INT8 | 0.99 GiB | 26.12 s | 0.13 |
| Whisper Small multilingual INT8 | 1.34 GiB | 114.45 s | 0.57 |

Times exclude model load, file conversion and UI. Peak resident memory is the maximum across child processes for each model run on macOS, with one model loaded per process. A base M4 was not measured. The aggregate speed does not guarantee the app's half-second preview cadence. No microphone or sustained load benchmark was performed.

## Integration implications

- [Meta's CTC model](https://github.com/facebookresearch/omnilingual-asr/blob/main/src/omnilingual_asr/models/inference/README.md) does not take a forced language. The Rust backend returned token timestamps. Validate grapheme grouping and word alignment before enabling word highlighting. Prefer voice-activity or pause-based segmentation for final captions, and test overlapping context for previews.
- [Whisper language codes](https://github.com/openai/whisper/blob/main/whisper/tokenizer.py) were explicitly set to ml, hi and ta in transcription mode. The default sherpa-onnx token budget truncated many clips. Raising the limits to 32 tokens per second and 440 context tokens improved Hindi and Tamil. Malayalam still showed severe repetition. No Whisper alignment was requested. Avoid shipping this configuration as a general fallback.
- Both adapters already exist in the project's sherpa-onnx dependency. Integration would require model-specific file discovery, decoder selection, separate timestamp handling and tests of native-script rendering, searchable text, SRT export and bilingual speech. Omnilingual now has a dedicated CTC adapter, with separate character-to-word timing and bounded pause-based segmentation.

## Repeat the probe

Models came from the sherpa-onnx release archives for [Omnilingual 300M v2](https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/sherpa-onnx-omnilingual-asr-1600-languages-300M-ctc-v2-int8-2026-02-05.tar.bz2) and [Whisper Small](https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/sherpa-onnx-whisper-small.tar.bz2). The local working directory under .models/feasibility includes the extracted model folders, references and test results. Audio was converted to mono 16 kHz PCM16 using FFmpeg.

```sh
cargo build --release --manifest-path native/Cargo.toml --example language_probe
cd .models/feasibility
probe=../../native/target/release/examples/language_probe
for lang in ml hi ta; do
  "$probe" sherpa-onnx-omni* auto "$lang"?.wav > "omnilingual-$lang.jsonl"
  "$probe" sherpa-onnx-whisper-small "$lang" "$lang"?.wav > "tuned-whisper-$lang.jsonl"
done
"$probe" sherpa-onnx-omni* auto ???-??.wav > windows.jsonl
python3 ../../scripts/score_languages.py .
```

The original dev WAV identifiers below correspond in order to the files numbered 0 through 4. Reference text comes from column four of each dev.tsv.

| Split | WAV identifiers |
|---|---|
| ml_in | 10132261924607763748, 10150508008933154143, 10174448706395835589, 10298982723747847977, 1033719994014006240 |
| hi_in | 10003386135529782184, 10028896103651079035, 10096022508053277080, 10211077472389368581, 10267477486953643935 |
| ta_in | 10105741974673023255, 10229295588311841863, 10232827384701487425, 10256197264036976693, 10270431525105329521 |
