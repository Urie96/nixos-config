use std::env;
use std::path::{Path, PathBuf};
use std::process::ExitCode;

/// Files or directories that mark a project root.
///
/// `.git` may be a file (worktrees, submodules), so markers are only ever
/// tested with `exists()`, never with `is_dir()`.
const MARKERS: &[&str] = &[
    ".git",
    "Cargo.toml",
    "go.mod",
    "package.json",
    "Pipfile",
    "setup.py",
    "pyproject.toml",
    "poetry.lock",
    ".lazy.lua",
    "pom.xml",
];

const USAGE: &str = "\
find-project-root - print the root directory of the current project

Usage: find-project-root [OPTIONS] [PATH]

Starting at PATH (default: the current directory) and walking up through its
ancestors, print the first directory that contains a project marker such as
.git, Cargo.toml, go.mod or package.json. If PATH is a file, its parent
directory is used as the starting point.

Options:
  -h, --help     Print this help and exit
  -V, --version  Print version information and exit
  --             Treat all following arguments as paths

Exit status:
  0  a project root was found and printed
  1  no project root was found
  2  invalid arguments, or the starting path could not be resolved
";

enum Outcome {
    Root(PathBuf),
    NotFound,
    Help,
    Version,
}

fn main() -> ExitCode {
    let outcome = match run() {
        Ok(outcome) => outcome,
        Err(message) => {
            eprintln!("find-project-root: {message}");
            return ExitCode::from(2);
        }
    };

    match outcome {
        Outcome::Root(root) => {
            println!("{}", root.display());
            ExitCode::SUCCESS
        }
        Outcome::NotFound => ExitCode::from(1),
        Outcome::Help => {
            print!("{USAGE}");
            ExitCode::SUCCESS
        }
        Outcome::Version => {
            println!("{} {}", env!("CARGO_PKG_NAME"), env!("CARGO_PKG_VERSION"));
            ExitCode::SUCCESS
        }
    }
}

fn run() -> Result<Outcome, String> {
    let mut start_arg: Option<PathBuf> = None;
    let mut parse_flags = true;

    for arg in env::args_os().skip(1) {
        if parse_flags {
            match arg.to_str() {
                Some("-h" | "--help") => return Ok(Outcome::Help),
                Some("-V" | "--version") => return Ok(Outcome::Version),
                Some("--") => {
                    parse_flags = false;
                    continue;
                }
                // A lone "-" is treated as a path, not an option.
                Some(flag) if flag.starts_with('-') && flag != "-" => {
                    return Err(format!("unknown option `{flag}` (try --help)"));
                }
                _ => {}
            }
        }

        if start_arg.is_some() {
            return Err("too many arguments (try --help)".to_owned());
        }
        start_arg = Some(PathBuf::from(arg));
    }

    let start = match start_arg {
        Some(path) if path.is_absolute() => path,
        Some(path) => current_dir()?.join(path),
        None => current_dir()?,
    };

    // Resolve symlinks and `..` once, so that walking up uses the physical
    // path (the same thing git sees via getcwd()). It also rejects paths that
    // do not exist instead of silently walking up from them.
    let start = start
        .canonicalize()
        .map_err(|error| format!("{}: {error}", start.display()))?;

    let mut dir: &Path = if start.is_dir() {
        &start
    } else {
        start.parent().unwrap_or(&start)
    };

    loop {
        if MARKERS.iter().any(|marker| dir.join(marker).exists()) {
            return Ok(Outcome::Root(dir.to_path_buf()));
        }

        match dir.parent() {
            Some(parent) => dir = parent,
            None => return Ok(Outcome::NotFound),
        }
    }
}

fn current_dir() -> Result<PathBuf, String> {
    env::current_dir().map_err(|error| format!("cannot determine current directory: {error}"))
}
