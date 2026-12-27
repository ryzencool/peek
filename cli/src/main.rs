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

mod ask;
mod hold;
mod skill;
mod wire;

const LOADER: &[u8] = include_bytes!(concat!(env!("OUT_DIR"), "/loader.dylib"));
const HELPER: &[u8] = include_bytes!(concat!(env!("OUT_DIR"), "/helper.dylib"));
const BROWSERS: &[u8] = include_bytes!("../agent/browsers.cjs");

/// The command, for the signals passed on to it.
static CHILD: AtomicI32 = AtomicI32::new(0);
/// The signal that stopped it.
static STOPPED: AtomicI32 = AtomicI32::new(0);

fn main() -> ExitCode {
    let mut args: Vec<OsString> = env::args_os().skip(1).collect();
    // After `--` it is a command, whatever it is called.
    let is_command = args.first().is_some_and(|a| a == "--");
    if is_command {
        args.remove(0);
    }
    if args.first().is_none_or(|a| a == "--help" || a == "-h") {
        println!("Usage: peek <command>...\n\nRuns the command and shows the apps, devices and pages it tests in Peek, e.g.\n  peek nsh test form.test.tsx --target macos --headless\n  peek argent e2e run checkout\n  peek pnpm playwright test\n\nFor agents:\n  peek show [<test>]                      how it went, as pictures to read\n  peek review [<test>] [-m <question>]    what the person says of it\n  peek skill [--install | --remove]       how to work with Peek");
        return ExitCode::from(if args.is_empty() { 2 } else { 0 });
    }
    let dir = wire::dir();
    if args[0] == "--drives" {
        drives(&dir, &args[1..]);
        return ExitCode::SUCCESS;
    }
    if !is_command && let Some(what @ ("show" | "review" | "skill")) = args[0].to_str() {
        let rest: Vec<_> = args[1..].iter().map(|a| a.to_string_lossy().into_owned()).collect();
        return if what == "skill" { skill::main(&dir, &rest) } else { ask::main(&dir, what, &rest) };
    }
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
            // Quoted, as its folder may have a space in its name.
            let mut options = env::var("NODE_OPTIONS").unwrap_or_default();
            options.push_str(&format!(" --require \"{}\"", loader.with_file_name("browsers.cjs").display()));
            command.env("NODE_OPTIONS", options.trim());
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
    // What Argent does, it does in a server all share: that is not to be held.
    let holds = if e2e(&words).is_none() { hold::Holds::listen(&dir, run).ok() } else { None };
    if let Some(holds) = &holds {
        command.env("PEEK_HOLDS", &holds.file);
    }
    let folder = env::current_dir().unwrap_or_default();
    let title = title(&args, &folder);
    command.env("PEEK_TITLE", &title);
    let said: Vec<String> = args.iter().map(|a| a.to_string_lossy().into_owned()).collect();
    let started = wire::run(run, &title, &folder, device(&args, env::var("ANDROID_SERIAL").ok()).as_deref(), &said);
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
            let _ = wire::tell(&dir, &wire::end(run, 127, None, None));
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
    let (why, at) = match code {
        0 => (None, None),
        _ => {
            let written = written.lock().unwrap();
            (why(&written), at(&written))
        }
    };
    // Stopped by a person, it has not failed, whatever code it ends with.
    let told = match STOPPED.load(Ordering::Relaxed) {
        0 => code,
        signal => 128 + signal,
    };
    let _ = wire::tell(&dir, &wire::end(run, told, why.as_deref(), at.as_deref()));
    if told != 0 && hold::touched() {
        eprintln!("peek: a person had the app in their hands during this run");
    }
    drop(holds);
    // Whoever mends it sees at once how it looked.
    if code != 0 && told <= 128 && let Some(said) = ask::failed(&dir, run) {
        for line in said.lines() {
            eprintln!("peek: {line}");
        }
    }
    ExitCode::from(code as u8)
}

/// The device a command drives: the one it names; `android` for the only
/// one of those there is; or empty for a test of Argent's that leaves the
/// choice to it. (A headless one is in a simulator of its own, whatever it
/// names: `drives` tells which.)
fn device(args: &[OsString], serial: Option<String>) -> Option<String> {
    let words: Vec<_> = args.iter().map(|a| a.to_string_lossy()).collect();
    if words.iter().any(|w| w == "--headless") {
        return None;
    }
    let after = |names: &[&str]| {
        words.iter().enumerate().find_map(|(i, w)| match w.split_once('=') {
            Some((name, value)) if names.contains(&name) => Some(value.to_owned()),
            _ if names.contains(&&**w) => words.get(i + 1).map(|w| w.clone().into_owned()),
            _ => None,
        })
    };
    // Of several, `name=id` each, the first.
    let named = after(&["--device", "--udid", "--serial"]).map(|id| id.rsplit('=').next().unwrap_or(&id).to_owned());
    // Xcode's: `platform=iOS Simulator,name=iPhone 17`.
    let xcode = || {
        let destination = after(&["-destination"])?;
        let of = |key: &str| destination.split(',').find_map(|p| p.trim().strip_prefix(key).map(str::to_owned));
        of("id=").or_else(|| of("name="))
    };
    let android = || (after(&["--target"])? == "android").then(|| "android".to_owned());
    named.or_else(xcode).or(serial).or_else(android).or_else(|| e2e(&words).map(|_| String::new()))
}

/// `xcrun simctl …`, somewhere in a run: starting an app on a simulator, it
/// says which one the run drives.
fn drives(dir: &Path, args: &[OsString]) {
    let words: Vec<_> = args.iter().map(|a| a.to_string_lossy()).collect();
    let run = env::var("PEEK_RUN").ok().and_then(|r| r.parse().ok());
    if let (Some(run), Some(device)) = (run, simulator(&words)) {
        let _ = wire::tell(dir, &wire::drives(run, device));
    }
}

fn simulator<'a>(words: &'a [std::borrow::Cow<str>]) -> Option<&'a str> {
    let at = words.iter().position(|w| w == "simctl")?;
    let starts = words[at..].iter().any(|w| matches!(&**w, "install" | "launch" | "openurl"));
    let is_id = |w: &str| w.len() == 36 && w.split('-').map(str::len).eq([8, 4, 4, 4, 12]);
    starts.then(|| words[at..].iter().find(|w| is_id(w)).map(|w| &**w))?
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
        .or_else(|| words().find(|a| a.ends_with(".yaml") || a.ends_with(".yml")).map(|a| stem(a)))
        // `node look.mjs` is about the script.
        .or_else(|| {
            words().skip(1).find_map(|a| {
                let name = a.rsplit('/').next()?;
                let (stem, kind) = name.rsplit_once('.')?;
                (!a.starts_with('-') && !stem.is_empty() && matches!(kind, "js" | "mjs" | "cjs" | "ts" | "mts" | "tsx" | "py" | "rb" | "sh")).then(|| stem.to_owned())
            })
        })
        .or_else(|| words().next().and_then(|a| a.rsplit('/').next().map(str::to_owned)))
        .unwrap_or_default();
    if project.is_empty() { what } else { format!("{project} · {what}") }
}

/// The system's own programs (`sh`, `env`) start what they run without the
/// library, as in `peek pnpm test`: there `node` and `nsh` are ones that put
/// it back. And `xcrun` is one that says which simulator is driven. Each
/// stands before the real one on the path, whichever that is where it is
/// called.
fn through_shells(command: &mut Command, loader: &Path) {
    use std::os::unix::fs::PermissionsExt;
    let (Some(bin), Ok(peek)) = (loader.parent().map(|d| d.join("bin")), env::current_exe()) else { return };
    let quoted = |p: &Path| format!("'{}'", p.to_string_lossy().replace('\'', r"'\''"));
    let library = format!("DYLD_INSERT_LIBRARIES={} ", quoted(loader));
    let first = format!("[ \"$1\" = simctl ] && {} --drives \"$@\"\n", quoted(&peek));
    let paths = env::var_os("PATH").unwrap_or_default();
    let mut path: Vec<PathBuf> = env::split_paths(&paths).filter(|d| !d.starts_with(&bin)).collect();
    for (name, first, with) in [("nsh", "", &*library), ("node", "", &*library), ("xcrun", &*first, "")] {
        // One that is not there must not seem to be.
        if !path.iter().any(|d| d.join(name).is_file()) {
            continue;
        }
        let dir = bin.join(name);
        let script = format!(
            "#!/bin/sh\n{first}IFS=:\nfor d in $PATH; do\n    case $d in {}/*) continue ;; esac\n    \
             [ -f \"$d/{name}\" ] && [ -x \"$d/{name}\" ] && {with}exec \"$d/{name}\" \"$@\"\ndone\nexit 127\n",
            quoted(&bin)
        );
        let put = || {
            if fs::read_to_string(dir.join(name)).is_ok_and(|s| s == script) {
                return Ok(());
            }
            fs::create_dir_all(&dir)?;
            // Whole or not at all: another run may call it meanwhile.
            let part = dir.join(format!("{name}.{}", std::process::id()));
            fs::write(&part, &script)?;
            fs::set_permissions(&part, fs::Permissions::from_mode(0o755))?;
            fs::rename(&part, dir.join(name))
        };
        if put().is_ok() {
            path.insert(0, dir);
        }
    }
    if let Ok(path) = env::join_paths(path) {
        command.env("PATH", path);
    }
}

/// The libraries on disk, each version in a folder of its own.
fn libraries(dir: &Path) -> io::Result<(PathBuf, PathBuf)> {
    let mut hasher = DefaultHasher::new();
    (LOADER, HELPER, BROWSERS).hash(&mut hasher);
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
    put("browsers.cjs", BROWSERS)?;
    Ok((put("loader.dylib", LOADER)?, put("helper.dylib", HELPER)?))
}

/// Starts Peek behind what is in front, and tells it of the run once it
/// listens. The command does not wait for it.
fn open_peek(dir: PathBuf, started: serde_json::Value) {
    thread::spawn(move || {
        ask::open(|| wire::tell(&dir, &started).is_ok());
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

/// The line of code a test failed at, as `file:line`: the first one named
/// under the first test that failed.
fn at(written: &str) -> Option<String> {
    const CODE: [&str; 12] = ["tsx", "ts", "mts", "jsx", "js", "mjs", "cjs", "py", "rb", "rs", "swift", "yaml"];
    let lines: Vec<String> = written.lines().map(plain).collect();
    let failed = lines.iter().position(|l| l.starts_with(['✗', '✘', '×'])).unwrap_or(0);
    lines[failed..].iter().filter(|l| !l.contains("node_modules") && !l.contains("node:internal")).find_map(|line| {
        line.split(|c: char| c.is_whitespace() || "()'\"`,[]".contains(c)).find_map(|word| {
            let mut parts = word.trim_start_matches("file://").split(':');
            let (file, number) = (parts.next()?, parts.next()?);
            let kind = file.rsplit_once('.')?.1;
            (CODE.contains(&kind) && number.parse::<u32>().is_ok_and(|n| n > 0)).then(|| format!("{file}:{number}"))
        })
    })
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
        // One that is held hears it only once it goes on.
        hold::let_go();
    }
    extern "C" fn stay(signal: libc::c_int) {
        STOPPED.store(signal, Ordering::Relaxed);
        hold::let_go();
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
        assert_eq!(title(&args("node --test tools/look.mjs"), folder), "counter · look");
        assert_eq!(title(&args("argent e2e run --json e2e/checkout.yaml"), folder), "counter · checkout");
        assert_eq!(title(&args("maestro test flows/buy.yaml"), folder), "counter · buy");
        assert_eq!(title(&args("npx @swmansion/argent e2e run checkout"), folder), "counter · checkout");
    }

    #[test]
    fn a_run_says_which_device_it_drives() {
        let of = |line: &str| device(&line.split(' ').map(OsString::from).collect::<Vec<_>>(), None);
        assert_eq!(of("argent e2e run checkout --device emulator-5554").as_deref(), Some("emulator-5554"));
        assert_eq!(of("argent e2e run chat --device=alice=A1 --device bob=B2").as_deref(), Some("A1"));
        assert_eq!(of("argent e2e run checkout").as_deref(), Some(""));
        assert_eq!(of("nsh test a.test.tsx --target ios --device A1").as_deref(), Some("A1"));
        assert_eq!(of("nsh test a.test.tsx --target ios --device A1 --headless"), None);
        assert_eq!(of("nsh test a.test.tsx --target macos --headless"), None);
        assert_eq!(of("nsh test a.test.tsx --target android").as_deref(), Some("android"));
        assert_eq!(of("xcodebuild test -destination platform=iOS,name=Mine").as_deref(), Some("Mine"));
        assert_eq!(device(&["gradle".into()], Some("emulator-5556".into())).as_deref(), Some("emulator-5556"));
    }

    #[test]
    fn a_simulator_is_known_by_what_is_started_on_it() {
        let id = "A1A1A1A1-0000-4000-8000-000000000001";
        let of = |line: &str| simulator(&line.split(' ').map(Into::into).collect::<Vec<_>>()).map(str::to_owned);
        assert_eq!(of(&format!("simctl launch --console-pty {id} com.a.b")).as_deref(), Some(id));
        assert_eq!(of(&format!("simctl install {id} /x/A.app")).as_deref(), Some(id));
        assert_eq!(of("simctl list devices -j"), None);
        assert_eq!(of(&format!("simctl shutdown {id}")), None);
        assert_eq!(of("swift --version"), None);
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
        let nsh = "✗ fails.test.tsx › fails (2.1s)\n    expected false to be true\n    at <anonymous> (fails.test.tsx:7:31)\n    on screen: \"a.b:1\"";
        assert_eq!(at(nsh).as_deref(), Some("fails.test.tsx:7"));
        let node = "Error: expected\n    at run (/x/node_modules/a/b.js:3:1)\n    at file:///x/look.mjs:12:9\n    at node:internal/a.js:1:2";
        assert_eq!(at(node).as_deref(), Some("/x/look.mjs:12"));
        assert_eq!(at("nothing at 12:30"), None);
    }
}
