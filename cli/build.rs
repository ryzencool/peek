//! The two libraries the command puts in tested apps (`agent/`), built here
//! and embedded.

use std::{env, path::Path, process::Command};

fn main() {
    println!("cargo:rerun-if-changed=agent");
    let out = env::var("OUT_DIR").unwrap();
    for (source, name, flags) in [
        ("agent/loader.c", "loader.dylib", &[][..]),
        ("agent/helper.m", "helper.dylib", &["-fobjc-arc", "-framework", "Cocoa", "-framework", "QuartzCore"][..]),
    ] {
        let status = Command::new("clang")
            .args(["-dynamiclib", "-O2", "-Wall", "-Werror", "-Wno-deprecated-declarations"])
            .args(["-arch", "arm64", "-arch", "x86_64", "-mmacosx-version-min=14.0"])
            .args(flags)
            .arg("-o")
            .arg(Path::new(&out).join(name))
            .arg(source)
            .status()
            .expect("clang runs (xcode-select --install)");
        assert!(status.success(), "{source} did not build");
    }
}
