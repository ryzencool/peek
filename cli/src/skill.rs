//! `peek skill`: how agents work with Peek, as a skill they load when it is
//! of use. One file, for Codex and Cursor, and a link to it for Claude Code.

use std::{
    fs, io,
    os::unix::fs::symlink,
    path::{Path, PathBuf},
    process::ExitCode,
};

const SKILL: &str = include_str!("../../skill/SKILL.md");

pub fn main(dir: &Path, args: &[String]) -> ExitCode {
    let home = PathBuf::from(std::env::var_os("HOME").unwrap_or_default());
    let done = match args.first().map(|a| &**a) {
        None => {
            print!("{SKILL}");
            Ok(())
        }
        Some("--install") => install(&home, dir),
        Some("--update") => update(&home, dir),
        Some("--remove") => remove(&home, dir),
        Some(_) => {
            println!("Usage: peek skill [--install | --remove]");
            return ExitCode::from(2);
        }
    };
    match done {
        Ok(()) => ExitCode::SUCCESS,
        Err(e) => {
            eprintln!("peek: {e}");
            ExitCode::FAILURE
        }
    }
}

fn file(home: &Path) -> PathBuf {
    home.join(".agents/skills/peek/SKILL.md")
}

fn link(home: &Path) -> PathBuf {
    home.join(".claude/skills/peek")
}

const TO: &str = "../../.agents/skills/peek";

/// As it was written last: one the person has changed is theirs.
fn is_ours(home: &Path, dir: &Path) -> bool {
    fs::read_to_string(file(home)).is_ok_and(|now| now == SKILL || fs::read_to_string(dir.join("skill.md")).is_ok_and(|last| now == last))
}

fn write(home: &Path, dir: &Path) -> io::Result<()> {
    let file = file(home);
    fs::create_dir_all(file.parent().unwrap())?;
    fs::create_dir_all(dir)?;
    fs::write(dir.join("skill.md"), SKILL)?;
    fs::write(file, SKILL)
}

fn install(home: &Path, dir: &Path) -> io::Result<()> {
    let taken = |path: &Path| io::Error::other(format!("{} is there already, and not Peek's: it stays as it is", path.display()));
    if fs::symlink_metadata(file(home).parent().unwrap()).is_ok() && !is_ours(home, dir) {
        return Err(taken(&file(home)));
    }
    write(home, dir)?;
    let link = link(home);
    if !home.join(".claude").is_dir() || fs::read_link(&link).is_ok_and(|to| to == Path::new(TO)) {
        return Ok(());
    }
    if fs::symlink_metadata(&link).is_ok() {
        return Err(taken(&link));
    }
    fs::create_dir_all(link.parent().unwrap())?;
    symlink(TO, link)
}

/// To what this version says, where it is installed.
fn update(home: &Path, dir: &Path) -> io::Result<()> {
    if is_ours(home, dir) { write(home, dir) } else { Ok(()) }
}

fn remove(home: &Path, dir: &Path) -> io::Result<()> {
    if fs::read_link(link(home)).is_ok_and(|to| to == Path::new(TO)) {
        fs::remove_file(link(home))?;
    }
    if is_ours(home, dir) {
        fs::remove_file(file(home))?;
        // Only when there is nothing else in it.
        let _ = fs::remove_dir(file(home).parent().unwrap());
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn it_comes_and_goes_and_leaves_what_is_the_persons() {
        let home = std::env::temp_dir().join(format!("pk-skill-{}", std::process::id()));
        let dir = home.join(".peek");
        fs::create_dir_all(home.join(".claude")).unwrap();
        update(&home, &dir).unwrap();
        assert!(!file(&home).exists(), "only where it is wanted");
        install(&home, &dir).unwrap();
        install(&home, &dir).unwrap();
        assert_eq!(fs::read_to_string(link(&home).join("SKILL.md")).unwrap(), SKILL);
        // An older one is brought up to date.
        fs::write(file(&home), "old").unwrap();
        fs::write(dir.join("skill.md"), "old").unwrap();
        update(&home, &dir).unwrap();
        assert_eq!(fs::read_to_string(file(&home)).unwrap(), SKILL);
        remove(&home, &dir).unwrap();
        assert!(!file(&home).exists() && fs::symlink_metadata(link(&home)).is_err());
        // The person's own.
        fs::create_dir_all(file(&home).parent().unwrap()).unwrap();
        fs::write(file(&home), "mine").unwrap();
        assert!(install(&home, &dir).is_err());
        update(&home, &dir).unwrap();
        remove(&home, &dir).unwrap();
        assert_eq!(fs::read_to_string(file(&home)).unwrap(), "mine");
        fs::remove_dir_all(&home).unwrap();
    }

    #[test]
    fn agents_can_read_it() {
        let head = SKILL.strip_prefix("---\nname: peek\ndescription: ").unwrap().split("\n---\n").next().unwrap();
        assert!(head.len() < 1024 && !head.contains(": "), "{}", head.len());
    }
}
