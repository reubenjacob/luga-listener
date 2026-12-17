"""Install missing Luga Listener models, verifying each downloaded release archive."""
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import tarfile
import tempfile

MODELS = {
    "sherpa-onnx-omnilingual-asr-1600-languages-1B-ctc-v2-int8-2026-02-05":
        "f4deae6e6cbf4ca785b89eaa3836156581208bf977ea2e6d7ae84d7efcfc3a40",
    "sherpa-onnx-whisper-small":
        "486a46afbb7ba798507190ffe02fea2dd726049af212e774537efac6afb210a6",
    "sherpa-onnx-whisper-small.en":
        "0cdba2b8aaab69e04847f3427cc9709574112e67913a1a84b7fec3a8729faa9a",
    "sherpa-onnx-zipformer-small-en-2023-06-26":
        "c8bff1091c26c49731cddbcd60ef18061142ea11523df1b73bf1b14451b9c15e",
    "sherpa-onnx-nemo-parakeet-tdt-0.6b-v3-int8":
        "a2bc508667e1016024d4a335627c1f3d866a0b9e70a2279fed299b18e756e3d1",
    "sherpa-onnx-nemo-parakeet_tdt_transducer_110m-en-36000-int8":
        "f628312e9fdf8686374cb01a69425c41732529d540860311f16f37cbc32cfe9b",
    "sherpa-onnx-omnilingual-asr-1600-languages-300M-ctc-v2-int8-2026-02-05":
        "951b32409aade32bd525310bb39e9666773ba3fc611a39e817f620936d76c631",
}
BASE = "https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/"


def install(root, name, expected):
    dest = root / name
    parts = ["model"] if "omnilingual" in name else ["encoder", "decoder", "joiner"]
    required = ["tokens.txt", *(p + ".int8.onnx" for p in parts)]
    if "whisper" in name:
        prefix = name.removeprefix("sherpa-onnx-whisper-")
        required = [f"{prefix}-{f}" for f in ("tokens.txt", "encoder.int8.onnx", "decoder.int8.onnx")]
    elif "zipformer" in name:
        required = ["tokens.txt", *(p + "-epoch-99-avg-1.int8.onnx" for p in parts)]
    if all((dest / f).is_file() and (dest / f).stat().st_size for f in required):
        print("Installed", name)
        return
    if dest.exists():
        raise SystemExit(f"Incomplete model at {dest}. Move it aside before retrying.")
    with tempfile.TemporaryDirectory(dir=root) as temp:
        archive = Path(temp) / "model.tar.bz2"
        subprocess.run(["curl", "-fL", "--retry", "3", "-o", archive,
                        BASE + name + ".tar.bz2"], check=True)
        digest = hashlib.sha256()
        with archive.open("rb") as data:
            for block in iter(lambda: data.read(1024 * 1024), b""):
                digest.update(block)
        if digest.hexdigest() != expected:
            raise SystemExit(f"Archive checksum mismatch for {name}")
        staged = Path(temp) / name
        staged.mkdir()
        with tarfile.open(archive, "r|bz2") as source:
            for member in source:
                path = Path(member.name)
                if not member.isfile() or not path.is_relative_to(name) or ".." in path.parts:
                    continue
                if path.suffix == ".onnx" and path.name not in required:
                    continue
                target = Path(temp) / path
                target.parent.mkdir(parents=True, exist_ok=True)
                with source.extractfile(member) as data, target.open("xb") as out:
                    shutil.copyfileobj(data, out)
        if not all((staged / f).is_file() for f in required):
            raise SystemExit(f"Unexpected layout for {name}")
        staged.rename(dest)
        print("Installed", name)


if __name__ == "__main__":
    directory = Path(os.environ.get("STUDIO_MODELS_DIR") or Path(__file__).resolve().parents[1] / ".models")
    directory.mkdir(parents=True, exist_ok=True)
    for model, checksum in MODELS.items():
        install(directory, model, checksum)
