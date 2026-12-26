//! What the command tells Peek: one JSON message a datagram, over a Unix
//! socket in `~/.peek`. Nothing waits for an answer: a test runs the same
//! whether Peek is there or not. (Peek's end: `app/Sources/PeekKit/Wire.swift`.)

use std::{
    io,
    os::unix::net::UnixDatagram,
    path::{Path, PathBuf},
    time::Duration,
};

use serde_json::{Value, json};

/// Where the sockets are: `PEEK_DIR`, else `~/.peek`. Short, as a socket's
/// path holds 103 bytes.
pub fn dir() -> PathBuf {
    std::env::var_os("PEEK_DIR").map_or_else(
        || PathBuf::from(std::env::var_os("HOME").unwrap_or_default()).join(".peek"),
        PathBuf::from,
    )
}

/// A command started; `run` is its `peek` process, `device` what it drives:
/// empty for one it does not name.
pub fn run(run: u32, title: &str, folder: &Path, device: Option<&str>) -> Value {
    json!({ "kind": "run", "run": run, "title": title, "folder": folder.to_string_lossy(), "device": device })
}

/// The run turned out to drive that device.
pub fn drives(run: u32, device: &str) -> Value {
    json!({ "kind": "drives", "run": run, "device": device })
}

/// It ended, with 128 and the signal when stopped by one; `why` it failed,
/// as far as what it wrote says.
pub fn end(run: u32, code: i32, why: Option<&str>) -> Value {
    json!({ "kind": "end", "run": run, "code": code, "why": why })
}

/// Tells Peek; an error when it is not there.
pub fn tell(dir: &Path, message: &Value) -> io::Result<()> {
    let socket = UnixDatagram::unbound()?;
    socket.set_write_timeout(Some(Duration::from_millis(50)))?;
    socket.send_to(message.to_string().as_bytes(), dir.join("peek.sock")).map(drop)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_message_arrives_as_it_was_sent() {
        let dir = std::env::temp_dir().join(format!("pk-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        assert!(tell(&dir, &end(1, 0, None)).is_err(), "nobody listens");
        let peek = UnixDatagram::bind(dir.join("peek.sock")).unwrap();
        let sent = run(7, "计数", Path::new("/x"), None);
        tell(&dir, &sent).unwrap();
        let mut buffer = [0; 4096];
        let size = peek.recv(&mut buffer).unwrap();
        assert_eq!(serde_json::from_slice::<Value>(&buffer[..size]).unwrap(), sent);
        std::fs::remove_dir_all(&dir).unwrap();
    }
}
