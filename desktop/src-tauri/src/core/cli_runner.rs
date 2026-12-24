use std::io::{ErrorKind, Read};
use std::path::{Path, PathBuf};
use std::process::{Child, Command, ExitStatus, Stdio};
use std::sync::mpsc::{self, Receiver};
use std::sync::{Arc, Mutex, PoisonError};
use std::thread;
use std::time::{Duration, Instant};

use serde::Serialize;

pub const DEFAULT_TIMEOUT: Duration = Duration::from_secs(20);

const AUTH_PROMPT_MARKER: &str = "Authentication required";
const MAX_MESSAGE_CHARS: usize = 300;
/// Time a timed-out CLI and its children get to exit after SIGTERM before they are killed.
#[cfg(unix)]
const TERMINATION_GRACE: Duration = Duration::from_secs(2);
/// A child process of the CLI may keep the pipes open after it exits; stop waiting for EOF after this.
const DRAIN_TIMEOUT: Duration = Duration::from_secs(1);
const POLL_INTERVAL: Duration = Duration::from_millis(50);
/// Without it, every run flashes a console window.
#[cfg(windows)]
const CREATE_NO_WINDOW: u32 = 0x0800_0000;

#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(tag = "kind", rename_all = "camelCase")]
pub enum CliError {
    LaunchFailed {
        reason: String,
    },
    AuthenticationRequired,
    TimedOut,
    ExitFailure {
        code: i32,
        message: String,
    },
    /// Killed by a signal not sent by the runner (a crash, or the system).
    TerminatedBySignal {
        signal: i32,
    },
}

/// Runs one read-only command of the Antigravity CLI and returns its output. Blocks the calling thread.
pub struct CliRunner {
    pub executable: PathBuf,
    /// The CLI writes a new log per run by default; a fixed path keeps a single, overwritten file.
    pub log_file: PathBuf,
    pub timeout: Duration,
}

impl CliRunner {
    pub fn run_slash(&self, command: &str) -> Result<Vec<u8>, CliError> {
        self.run(
            &["-p", command, "--output-format", "json"],
            None,
            self.timeout,
        )
    }

    pub fn list_models(&self) -> Result<Vec<u8>, CliError> {
        self.run(&["models"], None, self.timeout)
    }

    fn run(
        &self,
        args: &[&str],
        cwd: Option<&Path>,
        timeout: Duration,
    ) -> Result<Vec<u8>, CliError> {
        finish(self.spawn(args, cwd)?, timeout)
    }

    fn spawn(&self, args: &[&str], cwd: Option<&Path>) -> Result<Child, CliError> {
        let mut command = Command::new(&self.executable);
        command
            // A global flag: it must come before a subcommand such as `models`.
            .arg("--log-file")
            .arg(&self.log_file)
            .args(args)
            // Without a closed stdin the CLI may wait for input instead of exiting.
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped());
        if let Some(cwd) = cwd {
            command.current_dir(cwd);
        }
        #[cfg(unix)]
        {
            use std::os::unix::process::CommandExt;
            // The CLI and its children share a group, so a timeout can kill them all.
            command.process_group(0);
        }
        #[cfg(windows)]
        {
            use std::os::windows::process::CommandExt;
            command.creation_flags(CREATE_NO_WINDOW);
        }
        command.spawn().map_err(|error| CliError::LaunchFailed {
            reason: error.to_string(),
        })
    }
}

fn finish(mut child: Child, timeout: Duration) -> Result<Vec<u8>, CliError> {
    let stdout = PipeCollector::start(child.stdout.take());
    let stderr = PipeCollector::start(child.stderr.take());

    let status = wait_for_exit(&mut child, timeout);
    if status.is_none() {
        kill_tree(&mut child);
    }

    let drain_deadline = Instant::now() + DRAIN_TIMEOUT;
    let output = stdout.finish(drain_deadline);
    let errors = stderr.finish(drain_deadline);
    let combined = [output.as_slice(), errors.as_slice()].concat();
    let text = String::from_utf8_lossy(&combined);

    if text.contains(AUTH_PROMPT_MARKER) {
        return Err(CliError::AuthenticationRequired);
    }
    let Some(status) = status else {
        return Err(CliError::TimedOut);
    };
    #[cfg(unix)]
    if let Some(signal) = std::os::unix::process::ExitStatusExt::signal(&status) {
        return Err(CliError::TerminatedBySignal { signal });
    }
    if !status.success() {
        return Err(CliError::ExitFailure {
            // Only a signal leaves no code, and it is handled above.
            code: status.code().unwrap_or(-1),
            message: text.chars().take(MAX_MESSAGE_CHARS).collect(),
        });
    }
    Ok(output)
}

/// Returns `None` when the process is still running after `timeout`.
fn wait_for_exit(child: &mut Child, timeout: Duration) -> Option<ExitStatus> {
    let mut status = None;
    poll_until(timeout, || {
        status = child.try_wait().ok().flatten();
        status.is_some()
    });
    status
}

/// Checks `is_done` until it returns true, or returns false once `timeout` has passed.
fn poll_until(timeout: Duration, mut is_done: impl FnMut() -> bool) -> bool {
    let started = Instant::now();
    loop {
        if is_done() {
            return true;
        }
        if started.elapsed() >= timeout {
            return false;
        }
        thread::sleep(POLL_INTERVAL);
    }
}

#[cfg(unix)]
fn kill_tree(child: &mut Child) {
    let group = -(child.id() as i32);
    // SAFETY: `kill` takes no pointer. The group is the one created for this child.
    let signal_group = |signal| unsafe { libc::kill(group, signal) == 0 };

    signal_group(libc::SIGTERM);
    // Wait for the whole group: a child that ignores SIGTERM can outlive the CLI.
    let exited = poll_until(TERMINATION_GRACE, || {
        // Reaps the CLI, which would otherwise stay in the group as a zombie.
        let _ = child.try_wait();
        !signal_group(0)
    });
    if !exited {
        signal_group(libc::SIGKILL);
    }
    // Reaps the CLI if the loop missed its exit; the kill keeps `wait` from blocking if it left its group.
    let _ = child.kill();
    let _ = child.wait();
}

/// No graceful step: Windows has no SIGTERM, and a console-less process cannot be asked to close.
#[cfg(windows)]
fn kill_tree(child: &mut Child) {
    use std::os::windows::process::CommandExt;
    let _ = Command::new("taskkill")
        .args(["/PID", &child.id().to_string(), "/T", "/F"])
        .creation_flags(CREATE_NO_WINDOW)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status();
    // If taskkill failed, `wait` would block until the CLI exits by itself.
    let _ = child.kill();
    let _ = child.wait();
}

/// Collects a pipe's output on its own thread, so a stuck writer can never hang the caller.
struct PipeCollector {
    buffer: Arc<Mutex<Vec<u8>>>,
    reached_end: Receiver<()>,
}

impl PipeCollector {
    fn start(pipe: Option<impl Read + Send + 'static>) -> Self {
        let buffer = Arc::new(Mutex::new(Vec::new()));
        let (end_sender, reached_end) = mpsc::channel();
        let shared = Arc::clone(&buffer);
        thread::spawn(move || {
            if let Some(mut pipe) = pipe {
                let mut chunk = [0; 8192];
                loop {
                    match pipe.read(&mut chunk) {
                        Ok(0) => break,
                        Ok(count) => shared
                            .lock()
                            .unwrap_or_else(PoisonError::into_inner)
                            .extend_from_slice(&chunk[..count]),
                        Err(error) if error.kind() == ErrorKind::Interrupted => {}
                        Err(_) => break,
                    }
                }
            }
            let _ = end_sender.send(());
        });
        Self {
            buffer,
            reached_end,
        }
    }

    /// Waits for EOF up to `deadline`, then returns whatever was read.
    fn finish(self, deadline: Instant) -> Vec<u8> {
        let remaining = deadline.saturating_duration_since(Instant::now());
        let _ = self.reached_end.recv_timeout(remaining);
        std::mem::take(&mut self.buffer.lock().unwrap_or_else(PoisonError::into_inner))
    }
}

#[cfg(test)]
mod tests {
    use std::sync::MutexGuard;

    use tempfile::TempDir;

    use super::super::fixtures::write_executable;
    use super::*;

    /// On Linux, a script cannot run while a process forked by another test still holds it open for
    /// writing, so these tests run one at a time.
    static ONE_AT_A_TIME: Mutex<()> = Mutex::new(());

    /// A throwaway script that stands in for the Antigravity CLI.
    struct FakeCli {
        directory: TempDir,
        runner: CliRunner,
        _guard: MutexGuard<'static, ()>,
    }

    impl FakeCli {
        fn new(script: &str) -> Self {
            let guard = ONE_AT_A_TIME.lock().unwrap_or_else(PoisonError::into_inner);
            let directory = TempDir::new().unwrap();
            #[cfg(unix)]
            let (name, contents) = ("antigravity", format!("#!/bin/sh\n{script}\n"));
            #[cfg(windows)]
            let (name, contents) = ("antigravity.cmd", format!("@echo off\r\n{script}\r\n"));
            let executable = directory.path().join(name);
            write_executable(&executable, &contents);
            let runner = CliRunner {
                executable,
                log_file: directory.path().join("cli.log"),
                timeout: DEFAULT_TIMEOUT,
            };
            Self {
                directory,
                runner,
                _guard: guard,
            }
        }
    }

    fn text(output: Vec<u8>) -> String {
        String::from_utf8(output).unwrap().trim_end().to_owned()
    }

    #[test]
    fn returns_output_with_log_flag_first() {
        #[cfg(unix)]
        let cli = FakeCli::new(r#"echo "$1|$3|$4|$5|$6""#);
        #[cfg(windows)]
        let cli = FakeCli::new("echo %1^|%3^|%4^|%5^|%6");

        assert_eq!(
            text(cli.runner.run_slash("/quota").unwrap()),
            "--log-file|-p|/quota|--output-format|json"
        );
    }

    #[test]
    fn lists_models_after_log_flag() {
        #[cfg(unix)]
        let cli = FakeCli::new(r#"echo "$1|$3|$#""#);
        #[cfg(windows)]
        let cli = FakeCli::new("echo %1^|%3^|3%4");

        assert_eq!(
            text(cli.runner.list_models().unwrap()),
            "--log-file|models|3"
        );
    }

    #[test]
    fn detects_auth_prompt() {
        #[cfg(unix)]
        let exit = "exit 1";
        #[cfg(windows)]
        let exit = "exit /b 1";
        let cli = FakeCli::new(&format!(
            "echo Authentication required. Please visit the URL to log in: >&2\n{exit}"
        ));

        assert_eq!(
            cli.runner.run_slash("/quota"),
            Err(CliError::AuthenticationRequired)
        );
    }

    #[cfg(unix)]
    #[test]
    fn auth_prompt_wins_over_timeout() {
        let mut cli = FakeCli::new("echo Authentication required >&2; sleep 30");
        cli.runner.timeout = Duration::from_secs(1);

        assert_eq!(
            cli.runner.run_slash("/quota"),
            Err(CliError::AuthenticationRequired)
        );
    }

    #[test]
    fn reports_exit_failure() {
        #[cfg(unix)]
        let cli = FakeCli::new("echo boom >&2; exit 3");
        #[cfg(windows)]
        let cli = FakeCli::new("echo boom >&2\r\nexit /b 3");

        match cli.runner.run_slash("/quota") {
            Err(CliError::ExitFailure { code: 3, message }) => assert_eq!(message.trim(), "boom"),
            other => panic!("unexpected result: {other:?}"),
        }
    }

    #[test]
    fn reports_launch_failure() {
        let mut cli = FakeCli::new("");
        cli.runner.executable = cli.directory.path().join("missing");

        assert!(matches!(
            cli.runner.list_models(),
            Err(CliError::LaunchFailed { .. })
        ));
    }

    #[test]
    fn times_out_stuck_cli() {
        #[cfg(unix)]
        let cli = FakeCli::new("trap '' TERM; sleep 30 & while true; do sleep 1; done");
        #[cfg(windows)]
        let cli = FakeCli::new("start /b ping -n 30 127.0.0.1 >nul\r\nping -n 30 127.0.0.1 >nul");
        assert_times_out_without_survivors(&cli);
    }

    #[cfg(unix)]
    #[test]
    fn kills_children_that_outlive_the_cli() {
        // The CLI exits on SIGTERM; its child ignores it.
        let cli = FakeCli::new("(trap '' TERM; while true; do sleep 1; done) & wait");
        assert_times_out_without_survivors(&cli);
    }

    fn assert_times_out_without_survivors(cli: &FakeCli) {
        let started = Instant::now();
        let child = cli.runner.spawn(&["models"], None).unwrap();
        let pid = child.id();

        let result = finish(child, Duration::from_secs(1));

        assert_eq!(result, Err(CliError::TimedOut));
        assert!(started.elapsed() < Duration::from_secs(10));
        // Killed orphans stay visible until the system reaps them.
        assert!(
            poll_until(Duration::from_secs(5), || is_gone(pid)),
            "process {pid} left survivors"
        );
    }

    #[cfg(unix)]
    fn is_gone(pid: u32) -> bool {
        // SAFETY: `kill` takes no pointer, and signal 0 only checks that the group exists.
        let result = unsafe { libc::kill(-(pid as i32), 0) };
        result == -1 && std::io::Error::last_os_error().raw_os_error() == Some(libc::ESRCH)
    }

    #[cfg(windows)]
    fn is_gone(pid: u32) -> bool {
        let output = Command::new("tasklist")
            .args(["/FI", &format!("PID eq {pid}"), "/NH"])
            .output()
            .unwrap();
        assert!(output.status.success());
        !String::from_utf8_lossy(&output.stdout)
            .split_whitespace()
            .any(|word| word == pid.to_string())
    }

    #[cfg(unix)]
    #[test]
    fn returns_output_while_a_child_holds_the_pipes() {
        let cli = FakeCli::new("echo done; sleep 5 &");
        let started = Instant::now();

        assert_eq!(text(cli.runner.list_models().unwrap()), "done");
        assert!(started.elapsed() < Duration::from_secs(4));
    }

    #[cfg(unix)]
    #[test]
    fn reports_signal() {
        let cli = FakeCli::new("kill -9 $$");

        assert_eq!(
            cli.runner.list_models(),
            Err(CliError::TerminatedBySignal { signal: 9 })
        );
    }

    #[cfg(unix)]
    #[test]
    fn caps_the_message_by_characters() {
        let cli = FakeCli::new("printf 'é%.0s' $(seq 400); exit 1");

        assert_eq!(
            cli.runner.list_models(),
            Err(CliError::ExitFailure {
                code: 1,
                message: "é".repeat(300)
            })
        );
    }
}
