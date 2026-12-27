//! What an agent asks of Peek: `peek show`, how a test went, as pictures to
//! read; `peek review`, what the person says of it. Peek has the recordings,
//! and answers in words that name files.

use std::{
    env, io,
    path::Path,
    process::{Command, ExitCode, Stdio},
    thread,
    time::Duration,
};

use crate::wire;

const USAGE: &str = "Usage: peek show [<test>]\n       peek review [<test>] [-m <question>]";
/// A message holds 2 KB.
const QUESTION: usize = 400;

/// How a run that failed looked, if Peek recorded it. The run is over: it
/// does not wait long.
pub fn failed(dir: &Path, run: u32) -> Option<String> {
    let answer = wire::Answer::listen(dir, run).ok()?;
    wire::tell(dir, &wire::ask(run, "failed", None, Path::new(""), None)).ok()?;
    answer.wait(Duration::from_secs(4)).ok().filter(|a| !a.is_empty())
}

pub fn main(dir: &Path, what: &str, args: &[String]) -> ExitCode {
    let (name, question) = match parse(what, args) {
        Ok(asked) => asked,
        Err(help) => {
            println!("{USAGE}");
            return ExitCode::from(if help { 0 } else { 2 });
        }
    };
    let me = std::process::id();
    let answer = match wire::Answer::listen(dir, me) {
        Ok(answer) => answer,
        Err(e) => {
            eprintln!("peek: no answer can be had in {}: {e}", dir.display());
            return ExitCode::FAILURE;
        }
    };
    let folder = env::current_dir().unwrap_or_default();
    let asked = wire::ask(me, what, name.as_deref(), &folder, question.as_deref());
    if wire::tell(dir, &asked).is_err() && !open(|| wire::tell(dir, &asked).is_ok()) {
        eprintln!("peek: Peek is not running, and can't be opened");
        return ExitCode::FAILURE;
    }
    let said = if what == "review" { person(&answer, || wire::tell(dir, &asked).is_ok()) } else { answer.wait(Duration::from_secs(60)) };
    match said {
        // What could not be done begins with this.
        Ok(said) => match said.strip_prefix("!") {
            Some(trouble) => {
                eprintln!("peek: {trouble}");
                ExitCode::FAILURE
            }
            None => {
                println!("{}", said.trim_end());
                ExitCode::SUCCESS
            }
        },
        Err(_) => {
            eprintln!("peek: Peek does not answer");
            ExitCode::FAILURE
        }
    }
}

/// As long as a person takes. Peek is asked `again` now and then: one that
/// was closed and opened meanwhile knows of nothing.
fn person(answer: &wire::Answer, again: impl Fn() -> bool) -> io::Result<String> {
    let mut missing = 0;
    loop {
        match answer.wait(Duration::from_secs(3)) {
            Err(e) if missing >= 10 || !matches!(e.kind(), io::ErrorKind::WouldBlock | io::ErrorKind::TimedOut) => return Err(e),
            Err(_) => missing = if again() { 0 } else { missing + 1 },
            said => return said,
        }
    }
}

type Asked = (Option<String>, Option<String>);

/// The test, and the question; else whether help was asked for.
fn parse(what: &str, args: &[String]) -> Result<Asked, bool> {
    let (mut name, mut question) = (None, None);
    let mut args = args.iter();
    while let Some(arg) = args.next() {
        match &**arg {
            "-h" | "--help" => return Err(true),
            "-m" | "--message" if what == "review" => question = Some(args.next().ok_or(false)?.chars().take(QUESTION).collect()),
            _ if arg.starts_with('-') || name.is_some() => return Err(false),
            // As it is called in Peek, whichever way it was given.
            _ => {
                let file = arg.rsplit('/').next().unwrap_or(arg);
                name = Some(file.split(".test.").next().unwrap_or(file).to_owned());
            }
        }
    }
    Ok((name, question))
}

/// Opens Peek behind what is in front, until it `hears`.
pub fn open(hears: impl Fn() -> bool) -> bool {
    let opened = Command::new("/usr/bin/open")
        .args(["-g", "-b", "io.github.ryzencool.peek"])
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status();
    opened.is_ok_and(|s| s.success())
        && (0..100).any(|_| {
            thread::sleep(Duration::from_millis(100));
            hears()
        })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_test_and_a_question() {
        let parse = |what: &str, args: &[&str]| parse(what, &args.iter().map(|a| a.to_string()).collect::<Vec<_>>());
        assert_eq!(parse("show", &[]), Ok((None, None)));
        assert_eq!(parse("show", &["e2e/form.test.tsx"]), Ok((Some("form".into()), None)));
        assert_eq!(parse("review", &["form", "-m", "Better?"]), Ok((Some("form".into()), Some("Better?".into()))));
        assert_eq!(parse("review", &["-m"]), Err(false));
        assert_eq!(parse("show", &["-m", "x"]), Err(false));
        assert_eq!(parse("show", &["a", "b"]), Err(false));
        assert_eq!(parse("review", &["--help"]), Err(true));
    }
}
