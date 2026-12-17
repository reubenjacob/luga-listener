"""Build the host desktop bundle. Run with Python 3.10+."""
import os
from pathlib import Path
import shutil
import subprocess
import sys

root = Path(__file__).resolve().parents[1]
os.chdir(root / "desktop")
platform, library = {
    "darwin": ("macos", "libparakeet_native.dylib"),
    "linux": ("linux", "libparakeet_native.so"),
    "win32": ("windows", "parakeet_native.dll"),
}[sys.platform]


def run(tool, *args):
    subprocess.run([shutil.which(tool) or tool, *args], check=True)


if platform == "macos":
    from sparkle import install, bundle
    sparkle = install()

run("flutter", "pub", "get")
if "--use-generated" not in sys.argv:
    run("flutter_rust_bridge_codegen", "generate")
run("cargo", "build", "--manifest-path", "../native/Cargo.toml",
    "--features", "desktop", "--release")
run("flutter", "test")
run("flutter", "build", platform, "--release",
    *([] if os.getenv("CI") else [f"--dart-define=STUDIO_MODELS_DIR={root / '.models'}"]))
pattern = {
    "macos": "macos/Build/Products/Release/Luga Listener.app/Contents/MacOS",
    "linux": "linux/*/release/bundle",
    "windows": "windows/*/runner/Release",
}[platform]
destination, = Path("build").glob(pattern)
target = root / "native/target/release"
# Avoid rewriting a library mapped by an already-running release.
staged = destination / (library + ".new")
shutil.copy2(target / library, staged)
staged.replace(destination / library)
if platform == "macos":
    app = destination.parent.parent
    if "Sparkle.framework" not in subprocess.check_output(
            ["otool", "-L", destination / app.stem], text=True):
        raise RuntimeError("Sparkle was not linked into the macOS runner")
    framework = destination.parent / "Frameworks/Sparkle.framework"
    if framework.exists():
        shutil.rmtree(framework)
    run("ditto", sparkle / "Sparkle.framework", framework)
    shutil.copy2(sparkle / "LICENSE", destination.parent / "Resources/Sparkle-LICENSE")
    run("codesign", "--force", "--sign", "-", destination / library)
    run("codesign", "--force", "--sign", "-", "--entitlements",
        "macos/Runner/Release.entitlements", app)
    run("codesign", "--verify", "--deep", "--strict", app)
    run(sys.executable, "-c", "import ctypes, sys; ctypes.CDLL(sys.argv[1])",
        (destination / library).resolve())
    if os.getenv("GITHUB_REF", "").startswith("refs/tags/v"):
        run("lipo", "-verify_arch", "arm64", destination / library)
        bundle.parent.mkdir(parents=True, exist_ok=True)
        run("ditto", "-c", "-k", "--keepParent", app, bundle)
print(destination.resolve())
