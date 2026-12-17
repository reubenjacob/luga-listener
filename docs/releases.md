# Desktop tests and releases

GitHub Actions builds the Flutter desktop app and runs Rust tests, widget tests and Dart analysis on Ubuntu, Windows and macOS. CI uses the generated bridge files in Git. Regenerate them with the standard local packaging command after Rust API changes.

For a full Linux desktop build and tests in a disposable container, run `scripts/test-linux.sh`. It uses the committed HEAD and excludes local models and recordings. For a Linux engine check from macOS with Docker, run from the repository root.

```sh
docker run --rm -v "$PWD/engine:/src:ro" -w /src -e CARGO_TARGET_DIR=/tmp/target rust:slim cargo test --locked
```

This checks the shared Rust engine. The Windows desktop runner requires Windows and the Visual Studio C++ toolchain. Check microphone permissions, playback, device switching and platform Trash on interactive desktops.

## macOS updates

Use **Luga Listener → Check for Updates…** in a packaged release. Sparkle checks daily and asks before installing. The first published release must include appcast.xml at the [latest feed URL](https://github.com/reubenjacob/luga-listener/releases/latest/download/appcast.xml). Keep the signed feed on every latest release. Models are external. After downloading a CI build, install models using scripts/download_models.py and choose one with **Add model folder…**. Restart to discover siblings.

The workflow currently uses ad hoc app signing. Sparkle validates the archive and feed independently. Configure Developer ID signing and Apple notarization before general distribution. Windows and Linux currently have build checks only.

### Publishing from a version tag

1. The maintainer must configure the repository Actions secret `SPARKLE_PRIVATE_KEY` with the base64 EdDSA key corresponding to the public key in the runner plist. Keep the original Keychain entry under account `com.lugalabs.listener` backed up securely. Never commit private keys. Restrict release tags to trusted maintainers.
2. Increase both the version and numeric build in desktop/pubspec.yaml. Push a matching tag such as `v0.1.1` for `0.1.1+2`.
3. After all three hosts pass, the release job signs and verifies the Apple silicon archive and feed and publishes them to GitHub Releases. Test from an older installed build before announcing the update.

To rehearse locally on Apple silicon without a GitHub secret or publishing, use the matching version in GITHUB_REF.

```sh
CI=true GITHUB_REF=refs/tags/v0.1.0 python3 scripts/package.py
python3 scripts/release.py
```

The second command uses the macOS Keychain. Output goes to .build/listener-release. See the [Sparkle publishing guide](https://sparkle-project.org/documentation/publishing/).
