"""Install the local English correction model in the speech model directory."""
import hashlib
import os
from pathlib import Path
import subprocess
import tempfile

name = "qwen2.5-1.5b-instruct-q4_k_m.gguf"
revision = "91cad51170dc346986eccefdc2dd33a9da36ead9"
url = f"https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF/resolve/{revision}/{name}"
expected = "6a1a2eb6d15622bf3c96857206351ba97e1af16c30d7a74ee38970e434e9407e"


def verify(path):
    sha = hashlib.sha256()
    with path.open("rb") as f:
        for block in iter(lambda: f.read(1024 * 1024), b""):
            sha.update(block)
    if sha.hexdigest() != expected:
        raise SystemExit(f"Checksum mismatch for {path}")


if __name__ == "__main__":
    folder = Path(os.environ.get("STUDIO_MODELS_DIR") or Path(__file__).resolve().parents[1] / ".models")
    folder.mkdir(parents=True, exist_ok=True)
    target = folder / name
    if target.exists():
        verify(target)
    else:
        with tempfile.TemporaryDirectory(dir=folder) as tmp:
            staged = Path(tmp) / name
            subprocess.run(["curl", "-fL", "--retry", "3", "-o", staged, url], check=True)
            verify(staged)
            staged.rename(target)
    print("Verified", target)
