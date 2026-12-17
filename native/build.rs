fn main() {
    // Match the Flutter runner so dyld can load the bridge on modern macOS.
    if std::env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("macos") {
        println!("cargo:rustc-link-arg-cdylib=-mmacosx-version-min=12.0");
        // Avoid misaligned LINKEDIT string pools with Xcode 27 and chained fixups.
        println!("cargo:rustc-link-arg-cdylib=-Wl,-no_fixup_chains");
    }
}
