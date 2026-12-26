//! `peek <command…>` runs a command as it is, and shows the apps it tests in
//! Peek: `peek nsh test form.test.tsx --target macos --headless`, or the
//! device it drives: `peek argent e2e run checkout`. The same output, input,
//! signals and exit code; without Peek, the same run.

use std::{
    env,
    ffi::OsString,
    fs,
    hash::{DefaultHasher, Hash, Hasher},
    io::{self, IsTerminal, Read, Write},
    os::unix::process::ExitStatusExt,
    path::{Path, PathBuf},
    process::{Command, ExitCode, Stdio},
    sync::{
        Arc, Mutex,
        atomic::{AtomicI32, Ordering},
    },
    thread,
};

mod wire;

const LOADER: &[u8] = include_bytes!(concat!(env!("OUT_DIR"), "/loader.dylib"));
const HELPER: &[u8] = include_bytes!(concat!(env!("OUT_DIR"), "/helper.dylib"));

/// The command, for the signals passed on to it.
static CHILD: AtomicI32 = AtomicI32::new(0);
/// The signal that stopped it.
static STOPPED: AtomicI32 = AtomicI32::new(0);

fn main() -> ExitCode {
    let mut args: Vec<OsString> = env::args_os().skip(1).collect();
    if args.first().is_some_and(|a| a == "--") {
        args.remove(0);
    }
    if args.first().is_none_or(|a| a == "--help" || a == "-h") {
        println!("Usage: peek <command>...\n\nRuns the command and shows the apps and devices it tests in Peek, e.g.\n  peek nsh test form.test.tsx --target macos --headless\n  peek argent e2e run checkout");
        return ExitCode::from(if args.is_empty() { 2 } else { 0 });
    }
    let dir = wire::dir();
    let run = std::process::id();
    let mut command = Command::new(&args[0]);
    command.args(&args[1..]);
    let words: Vec<_> = args.iter().map(|a| a.to_string_lossy()).collect();
    match libraries(&dir) {
        // Argent's server may start with it, and outlives the run by far; what
        // it drives is seen without the library.
        _ if e2e(&words).is_some() => {}
        Ok((loader, helper)) => {
            through_shells(&mut command, &loader);
            let mut inserted = loader.into_os_string();
            if let Some(others) = env::var_os("DYLD_INSERT_LIBRARIES") {
                inserted.push(":");
                inserted.push(others);
            }
            command
                .env("DYLD_INSERT_LIBRARIES", inserted)
                .env("PEEK_HELPER", helper)
                .env("PEEK_RUN", run.to_string());
        }
        Err(e) => eprintln!("peek: its window can't come forward: {e}"),
    }
    let folder = env::current_dir().unwrap_or_default();
    let title = title(&args, &folder);
    command.env("PEEK_TITLE", &title);
    let started = wire::run(run, &title, &folder, device(&args).as_deref());
    if wire::tell(&dir, &started).is_err() {
        open_peek(dir.clone(), started);
    }

    // A terminal keeps its own (colours, progress); else what is written is
    // read on its way.
    let read = |terminal: bool| if terminal { Stdio::inherit() } else { Stdio::piped() };
    command.stdout(read(io::stdout().is_terminal())).stderr(read(io::stderr().is_terminal()));
    let mut child = match command.spawn() {
        Ok(child) => child,
        Err(e) => {
            eprintln!("peek: {}: {e}", args[0].to_string_lossy());
            let _ = wire::tell(&dir, &wire::end(run, 127, None));
            return ExitCode::from(127);
        }
    };
    CHILD.store(child.id() as i32, Ordering::Relaxed);
    pass_signals_on();
    let written = Arc::new(Mutex::new(String::new()));
    let out = child.stdout.take().map(|from| pass_on(from, io::stdout(), written.clone()));
    let err = child.stderr.take().map(|from| pass_on(from, io::stderr(), written.clone()));
    let status = child.wait();
    for thread in [out, err].into_iter().flatten() {
        let _ = thread.join();
    }
    let code = status.map_or(1, |s| s.code().unwrap_or_else(|| 128 + s.signal().unwrap_or(0)));
    let why = (code != 0).then(|| why(&written.lock().unwrap())).flatten();
    // Stopped by a person, it has not failed, whatever code it ends with.
    let told = match STOPPED.load(Ordering::Relaxed) {
        0 => code,
        signal => 128 + signal,
    };
    let _ = wire::tell(&dir, &wire::end(run, told, why.as_deref()));
    ExitCode::from(code as u8)
}

/// The device a command drives: the one it names, or empty for a test of
/// Argent's that leaves the choice to it. (A headless one is in a simulator
/// of its own, whatever it names.)
fn device(args: &[OsString]) -> Option<String> {
    let words: Vec<_> = args.iter().map(|a| a.to_string_lossy()).collect();
    if words.iter().any(|w| w == "--headless") {
        return None;
    }
    let named = words.iter().enumerate().find_map(|(i, w)| match w.split_once('=') {
        Some(("--device" | "--udid" | "--serial", id)) => Some(id),
        _ if matches!(&**w, "--device" | "--udid" | "--serial") => words.get(i + 1).map(|w| &**w),
        _ => None,
    });
    // Of several, `name=id` each, the first.
    let named = named.map(|id| id.rsplit('=').next().unwrap_or(id).to_owned());
    named.or_else(|| e2e(&words).map(|_| String::new()))
}

/// The test an `argent e2e run` is of.
fn e2e<'a>(words: &'a [std::borrow::Cow<str>]) -> Option<&'a str> {
    let at = words.windows(2).position(|w| w[0] == "e2e" && w[1] == "run")?;
    words[..at].iter().any(|w| w.contains("argent")).then_some(())?;
    words[at + 2..].iter().find(|w| !w.starts_with('-')).map(|w| &**w)
}

/// What the run is called: its test file, else its command; after the
/// project it is in.
fn title(args: &[OsString], folder: &Path) -> String {
    let project = folder
        .ancestors()
        .find(|d| d.join(".git").exists())
        .unwrap_or(folder)
        .file_name()
        .map(|n| n.to_string_lossy().into_owned())
        .unwrap_or_default();
    let all: Vec<_> = args.iter().map(|a| a.to_string_lossy()).collect();
    let words = || all.iter();
    let stem = |path: &str| {
        let name = path.trim_end_matches('/').rsplit('/').next().unwrap_or(path);
        name.trim_end_matches(".yaml").trim_end_matches(".yml").to_owned()
    };
    let what = words()
        .find(|a| a.contains(".test."))
        .and_then(|a| a.rsplit('/').next().and_then(|n| n.split(".test.").next()).map(str::to_owned))
        .or_else(|| e2e(&all).map(stem))
        .or_else(|| words().next().and_then(|a| a.rsplit('/').next().map(str::to_owned)))
        .unwrap_or_default();
    if project.is_empty() { what } else { format!("{project} · {what}") }
}

/// The system's own programs (`sh`, `env`) start what they run without the
/// library, as in `peek pnpm test`: there `nsh` is one that puts it back.
fn through_shells(command: &mut Command, loader: &Path) {
    use std::os::unix::fs::PermissionsExt;
    let Some(bin) = loader.parent().map(|d| d.join("bin")) else { return };
    let paths = env::var_os("PATH").unwrap_or_default();
    let found = env::split_paths(&paths).filter(|d| *d != bin).map(|d| d.join("nsh")).find(|p| p.is_file());
    let (Some(nsh), Ok(path)) = (found, env::join_paths([bin.clone()].into_iter().chain(env::split_paths(&paths)))) else {
        return;
    };
    let quoted = |p: &Path| format!("'{}'", p.to_string_lossy().replace('\'', r"'\''"));
    let script = format!("#!/bin/sh\nDYLD_INSERT_LIBRARIES={} exec {} \"$@\"\n", quoted(loader), quoted(&nsh));
    let shim = bin.join("nsh");
    let put = || {
        if fs::read_to_string(&shim).is_ok_and(|s| s == script) {
            return Ok(());
        }
        fs::create_dir_all(&bin)?;
        let part = bin.join(format!("nsh.{}", std::process::id()));
        fs::write(&part, &script)?;
        fs::set_permissions(&part, fs::Permissions::from_mode(0o755))?;
        fs::rename(&part, &shim)
    };
    if put().is_ok() {
        command.env("PATH", path);
    }
}

/// The libraries on disk, each version in a folder of its own.
fn libraries(dir: &Path) -> io::Result<(PathBuf, PathBuf)> {
    let mut hasher = DefaultHasher::new();
    (LOADER, HELPER).hash(&mut hasher);
    let lib = dir.join("lib").join(format!("{:016x}", hasher.finish()));
    fs::create_dir_all(&lib)?;
    fs::create_dir_all(dir.join("apps"))?;
    let put = |name: &str, bytes: &[u8]| {
        let path = lib.join(name);
        if !path.exists() {
            // Whole or not at all: another run may load it meanwhile.
            let part = lib.join(format!("{name}.{}", std::process::id()));
            fs::write(&part, bytes)?;
            fs::rename(&part, &path)?;
        }
        Ok::<_, io::Error>(path)
    };
    Ok((put("loader.dylib", LOADER)?, put("helper.dylib", HELPER)?))
}

/// Starts Peek behind what is in front, and tells it of the run once it
/// listens. The command does not wait for it.
fn open_peek(dir: PathBuf, started: serde_json::Value) {
    thread::spawn(move || {
        let opened = Command::new("/usr/bin/open")
            .args(["-g", "-b", "io.github.ryzencool.peek"])
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .status();
        if !opened.is_ok_and(|s| s.success()) {
            return;
        }
        for _ in 0..100 {
            if wire::tell(&dir, &started).is_ok() {
                return;
            }
            thread::sleep(std::time::Duration::from_millis(100));
        }
    });
}

/// How much of what a command wrote is kept, to say why it failed.
const KEPT: usize = 64 * 1024;

/// Writes on what `from` gives, at once, and keeps its last part.
fn pass_on(
    mut from: impl Read + Send + 'static,
    mut to: impl Write + Send + 'static,
    written: Arc<Mutex<String>>,
) -> thread::JoinHandle<()> {
    thread::spawn(move || {
        let mut buffer = [0; 8192];
        while let Ok(size @ 1..) = from.read(&mut buffer) {
            let _ = to.write_all(&buffer[..size]).and_then(|()| to.flush());
            let mut written = written.lock().unwrap();
            written.push_str(&String::from_utf8_lossy(&buffer[..size]));
            if written.len() > 2 * KEPT {
                let cut = written.ceil_char_boundary(written.len() - KEPT);
                written.drain(..cut);
            }
        }
    })
}

/// Why a test failed: the line under the name of the first one that did,
/// else the first error in what the command wrote.
fn why(written: &str) -> Option<String> {
    let lines: Vec<String> = written.lines().map(plain).filter(|l| !l.is_empty()).collect();
    let failed = lines.iter().position(|l| l.starts_with(['✗', '✘', '×']));
    // Argent says it in the step's own line: `✗ 2 tap Buy — no such element`.
    let step = failed.and_then(|i| {
        let step = lines[i].trim_start_matches(['✗', '✘', '×', ' ']);
        step.starts_with(|c: char| c.is_ascii_digit()).then(|| step.split_once(" — ").map(|(_, why)| why.to_owned()))?
    });
    let line = step.as_ref().or_else(|| failed.and_then(|i| lines.get(i + 1))
        .filter(|l| !l.starts_with(['✓', '✗', '✘', '×'])))
        .or_else(|| lines.iter().find(|l| ["rror:", "expected", "panicked"].iter().any(|w| l.contains(w))))
        .or_else(|| failed.map(|i| &lines[i]))?;
    Some(line.chars().take(240).collect())
}

/// A line without the terminal's colours.
fn plain(line: &str) -> String {
    let mut out = String::with_capacity(line.len());
    let mut chars = line.chars();
    while let Some(c) = chars.next() {
        if c == '\u{1b}' {
            if chars.next() == Some('[') {
                chars.by_ref().find(|c| c.is_ascii_alphabetic());
            }
        } else if !c.is_control() {
            out.push(c);
        }
    }
    out.trim().to_owned()
}

/// Told to stop, the command is told so too; Ctrl-C reaches it by itself.
fn pass_signals_on() {
    extern "C" fn pass(signal: libc::c_int) {
        STOPPED.store(signal, Ordering::Relaxed);
        // SAFETY: `kill` may be called in a signal handler.
        unsafe { libc::kill(CHILD.load(Ordering::Relaxed), signal) };
    }
    extern "C" fn stay(signal: libc::c_int) {
        STOPPED.store(signal, Ordering::Relaxed);
    }
    // SAFETY: handlers that only store a number and call `kill`.
    unsafe {
        libc::signal(libc::SIGTERM, pass as *const () as libc::sighandler_t);
        libc::signal(libc::SIGHUP, pass as *const () as libc::sighandler_t);
        libc::signal(libc::SIGINT, stay as *const () as libc::sighandler_t);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_run_is_called_by_its_project_and_test() {
        let args = |line: &str| line.split(' ').map(OsString::from).collect::<Vec<_>>();
        let folder = Path::new("/nowhere/counter");
        assert_eq!(title(&args("nsh test tests/form.test.tsx --headless"), folder), "counter · form");
        assert_eq!(title(&args("/bin/nsh test"), folder), "counter · nsh");
        assert_eq!(title(&args("argent e2e run --json e2e/checkout.yaml"), folder), "counter · checkout");
        assert_eq!(title(&args("npx @swmansion/argent e2e run checkout"), folder), "counter · checkout");
    }

    #[test]
    fn a_run_says_which_device_it_drives() {
        let of = |line: &str| device(&line.split(' ').map(OsString::from).collect::<Vec<_>>());
        assert_eq!(of("argent e2e run checkout --device emulator-5554").as_deref(), Some("emulator-5554"));
        assert_eq!(of("argent e2e run chat --device=alice=A1 --device bob=B2").as_deref(), Some("A1"));
        assert_eq!(of("argent e2e run checkout").as_deref(), Some(""));
        assert_eq!(of("nsh test a.test.tsx --target ios --device A1").as_deref(), Some("A1"));
        assert_eq!(of("nsh test a.test.tsx --target ios --device A1 --headless"), None);
        assert_eq!(of("nsh test a.test.tsx --target macos --headless"), None);
    }

    #[test]
    fn a_line_loses_its_colours() {
        assert_eq!(plain("\u{1b}[32m✓\u{1b}[0m counts (1.5s)  "), "✓ counts (1.5s)");
    }

    #[test]
    fn a_failure_says_why() {
        let written = "\u{1b}[31m✗\u{1b}[0m a.tsx › counts (1s)\n    expected 3 to be 2\n    at x\nerror 1 test: 1 failed";
        assert_eq!(why(written).as_deref(), Some("expected 3 to be 2"));
        assert_eq!(why("warn: a\nError: no such file\n").as_deref(), Some("Error: no such file"));
        assert_eq!(why("✓ a\n✗ b (1s)\n✗ c (1s)").as_deref(), Some("✗ b (1s)"));
        let argent = "E2E test \"buy\" on A1\n  ✓  1 launch (2s)\n  ✗  2 tap Buy (5s) — no such element\n  ·  3 tap Pay\n\nFAIL — 1 passed";
        assert_eq!(why(argent).as_deref(), Some("no such element"));
        assert_eq!(why("nothing to say"), None);
    }
}
