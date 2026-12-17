#!/usr/bin/env bash
# Run a clean, native-architecture Linux build with Docker. Only tracked files are sent.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
git archive HEAD | docker run --rm -i -e CI=true -e CARGO_BUILD_JOBS=4 -e FLUTTER_SUPPRESS_ANALYTICS=true rust:slim bash -ec '
mkdir /src && cd /src && tar xf -
apt-get update -qq
apt-get install -y --no-install-recommends git curl ca-certificates unzip xz-utils zip python3 clang cmake ninja-build pkg-config libgtk-3-dev libasound2-dev liblzma-dev libglu1-mesa
git clone --depth 1 -b 3.35.1 https://github.com/flutter/flutter.git /opt/flutter
export PATH="/opt/flutter/bin:$PATH"
flutter config --enable-linux-desktop
cargo test --locked --manifest-path engine/Cargo.toml
cargo test --locked --manifest-path native/Cargo.toml --release --features desktop
python3 scripts/package.py --use-generated
cd desktop
dart analyze
ldd build/linux/*/release/bundle/libparakeet_native.so
'
