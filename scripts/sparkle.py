"""Fetch the pinned updater runtime and release tools."""
import hashlib
from pathlib import Path
import subprocess

root = Path(__file__).resolve().parents[1]
releases = root / ".build/listener-release"
bundle = releases / "Luga-Listener-macos-arm64.zip"


def install():
    def run(*args):
        subprocess.run(args, check=True)

    sparkle = root / ".build/sparkle"
    sparkle.mkdir(parents=True, exist_ok=True)
    archive = sparkle / "release.tar.xz"
    digest = "34940e60a4f8a0b1c3bcbb8a6ecc15a0708b55d0b667e9a3bfc732df354bb89e"
    if not archive.exists() or hashlib.sha256(archive.read_bytes()).hexdigest() != digest:
        run("curl", "-fL", "--retry", "3", "-o", archive,
            "https://github.com/sparkle-project/Sparkle/releases/download/2.11.0/Sparkle-2.11.0.tar.xz")
    if hashlib.sha256(archive.read_bytes()).hexdigest() != digest:
        raise ValueError("Sparkle archive checksum mismatch")
    run("tar", "-xf", archive, "-C", sparkle)
    return sparkle
