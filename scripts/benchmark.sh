#!/bin/bash
# Run from the repository root on Apple silicon, with an unused output path.
set -euo pipefail
audio=$1
model=$2
out=$3
mkdir "$out"
ffmpeg -v error -i "$audio" -ac 1 -ar 16000 -c:a pcm_s16le "$out/input.wav"
ffmpeg -v error -i "$out/input.wav" -f f32le "$out/input.f32"
cargo build --release --manifest-path engine/Cargo.toml
cargo build --release --manifest-path native/Cargo.toml
swift build --product FluidReference -c release --arch arm64 -debug-info-format none
/usr/bin/time -l engine/target/release/studio-engine reference .build/release/FluidReference \
  < "$out/input.f32" > "$out/reference.json" 2> "$out/reference.log"
/usr/bin/time -l native/target/release/parakeet_native file "$model" "$out/sessions" "$out/input.wav" \
  > "$out/windows.log" 2> "$out/native.log"
python3 scripts/compare.py "$out/reference.json" "$out"/sessions/*/session.json
