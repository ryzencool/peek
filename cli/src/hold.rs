//! Holds a test where it is, while a person looks closer or takes over: the
//! programs that give the app its orders are stopped, and the app goes on.
//! Peek says which, over a socket in `~/.peek/runs`, and says it again every
//! second: should Peek go away, the test goes on by itself. How long each
//! was held is left in a file, for the clock it goes by (`agent/loader.c`).

use std::{
    fs::{self, OpenOptions},
    io,
    os::{
        fd::AsRawFd,
        unix::{fs::DirBuilderExt, net::UnixDatagram},
    },
    path::{Path, PathBuf},
    ptr,
    sync::atomic::{AtomicBool, AtomicI32, AtomicU64, Ordering},
    thread,
    time::{Duration, Instant},
};

const SLOTS: usize = 64;

/// As in `loader.c`.
#[repr(C)]
struct Slot {
    pid: AtomicI32,
    unused: i32,
    held: AtomicU64,
}

/// Those stopped now, for the signals that end it all.
static STOPPED: [AtomicI32; SLOTS] = [const { AtomicI32::new(0) }; SLOTS];
/// A person had the app in their hands.
static TOUCHED: AtomicBool = AtomicBool::new(false);

pub fn touched() -> bool {
    TOUCHED.load(Ordering::Relaxed)
}

/// Lets go of all of them. May be called in a signal handler.
pub fn let_go() {
    for slot in &STOPPED {
        let pid = slot.swap(0, Ordering::Relaxed);
        if pid > 0 {
            // SAFETY: only a signal.
            unsafe { libc::kill(pid, libc::SIGCONT) };
        }
    }
}

/// The run's socket and file; gone with it.
pub struct Holds {
    socket: PathBuf,
    pub file: PathBuf,
}

impl Holds {
    pub fn listen(dir: &Path, run: u32) -> io::Result<Holds> {
        let runs = dir.join("runs");
        fs::DirBuilder::new().recursive(true).mode(0o700).create(&runs)?;
        let holds = Holds { socket: runs.join(format!("{run}.sock")), file: runs.join(format!("{run}.held")) };
        let _ = fs::remove_file(&holds.socket);
        let file = OpenOptions::new().read(true).write(true).create(true).truncate(true).open(&holds.file)?;
        let size = SLOTS * size_of::<Slot>();
        file.set_len(size as u64)?;
        // SAFETY: a file of that size, all zeros, which `Slot` may be; the
        // mapping is never undone.
        let slots = unsafe {
            let at = libc::mmap(ptr::null_mut(), size, libc::PROT_READ | libc::PROT_WRITE, libc::MAP_SHARED, file.as_raw_fd(), 0);
            if at == libc::MAP_FAILED {
                return Err(io::Error::last_os_error());
            }
            &*at.cast::<[Slot; SLOTS]>()
        };
        let socket = UnixDatagram::bind(&holds.socket)?;
        thread::spawn(move || obey(&socket, slots));
        Ok(holds)
    }
}

impl Drop for Holds {
    fn drop(&mut self) {
        let_go();
        let _ = fs::remove_file(&self.socket);
        let _ = fs::remove_file(&self.file);
    }
}

/// Peek's orders: `hold` and the processes, `go`, and `touched`.
fn obey(socket: &UnixDatagram, slots: &[Slot; SLOTS]) {
    let mut held: Vec<(i32, Instant)> = Vec::new();
    let mut buffer = [0; 1024];
    loop {
        // Unheard of for so long, Peek is gone.
        let _ = socket.set_read_timeout((!held.is_empty()).then_some(Duration::from_secs(4)));
        let order = match socket.recv(&mut buffer) {
            Ok(size) => String::from_utf8_lossy(&buffer[..size]).into_owned(),
            Err(e) if e.kind() == io::ErrorKind::Interrupted => continue,
            Err(_) => "go".to_owned(),
        };
        let mut words = order.split(' ');
        match words.next() {
            Some("hold") => {
                for pid in words.filter_map(|w| w.parse().ok()).filter(|p| *p > 1) {
                    if held.len() < SLOTS && !held.iter().any(|(p, _)| *p == pid) && take(slots, pid).is_some() {
                        STOPPED[held.len()].store(pid, Ordering::Relaxed);
                        held.push((pid, Instant::now()));
                        // SAFETY: only a signal.
                        unsafe { libc::kill(pid, libc::SIGSTOP) };
                    }
                }
            }
            Some("go") => {
                for (pid, since) in held.drain(..) {
                    if let Some(slot) = take(slots, pid) {
                        slot.held.fetch_add(since.elapsed().as_nanos() as u64, Ordering::Release);
                    }
                }
                let_go();
            }
            Some("touched") => TOUCHED.store(true, Ordering::Relaxed),
            _ => {}
        }
    }
}

/// The process's own slot, or the next free one.
fn take(slots: &[Slot; SLOTS], pid: i32) -> Option<&Slot> {
    let slot = slots.iter().find(|s| matches!(s.pid.load(Ordering::Relaxed), p if p == pid || p == 0))?;
    slot.pid.store(pid, Ordering::Release);
    Some(slot)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::process::Command;

    /// How `ps` calls what the process does.
    fn state(pid: u32) -> String {
        let out = Command::new("ps").args(["-o", "state=", "-p", &pid.to_string()]).output().unwrap();
        String::from_utf8_lossy(&out.stdout).trim().to_owned()
    }

    #[test]
    fn a_test_is_held_and_goes_on() {
        let dir = std::env::temp_dir().join(format!("pk-h{}", std::process::id()));
        let holds = Holds::listen(&dir, 7).unwrap();
        let mut child = Command::new("sleep").arg("30").spawn().unwrap();
        let peek = UnixDatagram::unbound().unwrap();
        let say = |order: &str| {
            peek.send_to(order.as_bytes(), &holds.socket).unwrap();
            thread::sleep(Duration::from_millis(150));
        };
        say(&format!("hold {}", child.id()));
        assert!(state(child.id()).starts_with('T'));
        // Said again, it is the same.
        say(&format!("hold {}", child.id()));
        say("go");
        assert!(state(child.id()).starts_with('S'));
        let file = fs::read(&holds.file).unwrap();
        assert_eq!(i32::from_ne_bytes(file[..4].try_into().unwrap()), child.id() as i32);
        assert!(u64::from_ne_bytes(file[8..16].try_into().unwrap()) > 200_000_000);
        say(&format!("hold {}", child.id()));
        drop(holds);
        thread::sleep(Duration::from_millis(100));
        assert!(state(child.id()).starts_with('S'), "nothing stays held");
        child.kill().unwrap();
        child.wait().unwrap();
        fs::remove_dir_all(&dir).unwrap();
    }
}
