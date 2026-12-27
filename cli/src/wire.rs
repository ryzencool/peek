//! What the command tells Peek: one JSON message a datagram, over a Unix
//! socket in `~/.peek`. Nothing waits for an answer: a test runs the same
//! whether Peek is there or not. (Peek's end: `app/Sources/PeekKit/Wire.swift`.)

use std::{
    fs, io,
    os::unix::{fs::DirBuilderExt, net::UnixDatagram},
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
/// empty for one it does not name. `args`, to run it again, are left out
/// when they are too long for a message.
pub fn run(run: u32, title: &str, folder: &Path, device: Option<&str>, args: &[String]) -> Value {
    let args = (args.iter().map(|a| a.len() + 3).sum::<usize>() < 1000).then_some(args);
    json!({ "kind": "run", "run": run, "title": title, "folder": folder.to_string_lossy(), "device": device, "args": args })
}

/// The run turned out to drive that device.
pub fn drives(run: u32, device: &str) -> Value {
    json!({ "kind": "drives", "run": run, "device": device })
}

/// It ended, with 128 and the signal when stopped by one; `why` it failed,
/// as far as what it wrote says, and at which line of the test (`at`).
pub fn end(run: u32, code: i32, why: Option<&str>, at: Option<&str>) -> Value {
    json!({ "kind": "end", "run": run, "code": code, "why": why, "at": at })
}

/// Something asked of Peek, by the process `from`: the pictures of a run that
/// failed, of a test (by its `name`), or what the person says of it.
pub fn ask(from: u32, what: &str, name: Option<&str>, folder: &Path, question: Option<&str>) -> Value {
    json!({ "kind": "ask", "from": from, "what": what, "name": name, "folder": folder.to_string_lossy(), "question": question })
}

/// Where Peek leaves its answer: a file, and a word at the socket once it is
/// written.
pub struct Answer {
    socket: UnixDatagram,
    at: PathBuf,
}

impl Answer {
    pub fn listen(dir: &Path, from: u32) -> io::Result<Answer> {
        let asks = dir.join("asks");
        fs::DirBuilder::new().recursive(true).mode(0o700).create(&asks)?;
        let at = asks.join(from.to_string());
        let _ = fs::remove_file(at.with_extension("sock"));
        let _ = fs::remove_file(at.with_extension("txt"));
        Ok(Answer { socket: UnixDatagram::bind(at.with_extension("sock"))?, at })
    }

    pub fn wait(&self, patience: Duration) -> io::Result<String> {
        self.socket.set_read_timeout(Some(patience))?;
        while let Err(e) = self.socket.recv(&mut [0; 16]) {
            if e.kind() != io::ErrorKind::Interrupted {
                return Err(e);
            }
        }
        fs::read_to_string(self.at.with_extension("txt"))
    }
}

impl Drop for Answer {
    fn drop(&mut self) {
        let _ = fs::remove_file(self.at.with_extension("sock"));
        let _ = fs::remove_file(self.at.with_extension("txt"));
    }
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
        assert!(tell(&dir, &end(1, 0, None, None)).is_err(), "nobody listens");
        let peek = UnixDatagram::bind(dir.join("peek.sock")).unwrap();
        let sent = run(7, "计数", Path::new("/x"), None, &["nsh".into()]);
        tell(&dir, &sent).unwrap();
        let mut buffer = [0; 4096];
        let size = peek.recv(&mut buffer).unwrap();
        assert_eq!(serde_json::from_slice::<Value>(&buffer[..size]).unwrap(), sent);
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn an_answer_is_waited_for() {
        let dir = std::env::temp_dir().join(format!("pk-a{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let answer = Answer::listen(&dir, 7).unwrap();
        assert!(answer.wait(Duration::from_millis(20)).is_err(), "none yet");
        std::fs::write(dir.join("asks/7.txt"), "好").unwrap();
        UnixDatagram::unbound().unwrap().send_to(b"ready", dir.join("asks/7.sock")).unwrap();
        assert_eq!(answer.wait(Duration::from_secs(1)).unwrap(), "好");
        drop(answer);
        assert_eq!(std::fs::read_dir(dir.join("asks")).unwrap().count(), 0);
        std::fs::remove_dir_all(&dir).unwrap();
    }
}
