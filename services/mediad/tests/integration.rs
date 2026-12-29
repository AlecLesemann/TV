//! Runs integration.py when the builder has what it needs (python3-dbus, python3-gi, ffmpeg, dbus-daemon).
use std::process::Command;
#[test]
fn media_service() {
    let ready = Command::new("python3").args(["-c", "import dbus, gi, shutil, sys; sys.exit(not (shutil.which('ffmpeg') and shutil.which('dbus-daemon')))"]).status().is_ok_and(|s| s.success());
    if !ready { eprintln!("skipped: the builder lacks python3-dbus, python3-gi, ffmpeg or dbus-daemon"); return; }
    let s = Command::new("python3").args([concat!(env!("CARGO_MANIFEST_DIR"), "/tests/integration.py"), env!("CARGO_BIN_EXE_tvos-mediad")]).status().unwrap();
    assert!(s.success());
}
