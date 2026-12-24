use crate::Result;
use std::io::{self, Read};
use std::path::Path;
use std::process::{Command, Stdio};
use std::thread;
use std::time::{Duration, Instant};

const LIMIT: usize = 8 * 1024 * 1024;
pub const READ: u64 = 8;
pub const ACTION: u64 = 45;
pub const DOWNLOAD: u64 = 600;

pub fn executable() -> Result<&'static str> {
    [
        "/opt/homebrew/bin/docker",
        "/usr/local/bin/docker",
        "/Applications/Docker.app/Contents/Resources/bin/docker",
    ]
    .into_iter()
    .find(|path| Path::new(path).is_file())
    .ok_or_else(|| {
        crate::message(
            "Установите Docker CLI через Homebrew или Docker Desktop.",
            "Install the Docker CLI using Homebrew or Docker Desktop.",
        )
        .into()
    })
}

fn drain(mut stream: impl Read) -> io::Result<Vec<u8>> {
    let mut bytes = Vec::new();
    stream
        .by_ref()
        .take(LIMIT as u64 + 1)
        .read_to_end(&mut bytes)?;
    // Keep consuming a large output so Docker can finish and close its pipes.
    if bytes.len() > LIMIT {
        io::copy(&mut stream, &mut io::sink())?;
    }
    Ok(bytes)
}

pub struct Docker<'a> {
    pub binary: &'a str,
    pub endpoint: Option<&'a str>,
}

impl Docker<'_> {
    pub fn execute(&self, args: &[&str], timeout: u64) -> Result<String> {
        let mut cmd = Command::new(self.binary);
        for key in [
            "DOCKER_HOST",
            "DOCKER_CONTEXT",
            "DOCKER_TLS",
            "DOCKER_TLS_VERIFY",
            "DOCKER_CERT_PATH",
        ] {
            cmd.env_remove(key);
        }
        cmd.env("PATH", "/opt/homebrew/bin:/usr/local/bin:/Applications/Docker.app/Contents/Resources/bin:/usr/bin:/bin:/usr/sbin:/sbin");
        if let Some(endpoint) = self.endpoint {
            cmd.args(["--host", endpoint]);
        }
        let mut child = cmd
            .args(args)
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn()
            .map_err(|e| {
                format!(
                    "{} — {e}",
                    crate::message(
                        "Не удалось запустить Docker CLI",
                        "Couldn’t launch the Docker CLI"
                    )
                )
            })?;
        let out = child.stdout.take().unwrap();
        let err = child.stderr.take().unwrap();
        let stdout = thread::spawn(move || drain(out));
        let stderr = thread::spawn(move || drain(err));
        let deadline = Instant::now() + Duration::from_secs(timeout);
        let status = loop {
            match child.try_wait() {
                Ok(Some(status)) => break status,
                Ok(None) if Instant::now() < deadline => thread::sleep(Duration::from_millis(20)),
                result => {
                    let _ = child.kill();
                    let _ = child.wait();
                    return Err(result.err().map(|e| e.to_string()).unwrap_or_else(|| {
                        crate::message(
                            "Docker не ответил вовремя. Обновите список перед повтором операции.",
                            "Docker timed out. Refresh the list before trying again.",
                        )
                        .into()
                    }));
                }
            }
        };
        let read = |handle: thread::JoinHandle<io::Result<Vec<u8>>>| -> Result<String> {
            let data = handle
                .join()
                .map_err(|_| {
                    crate::message(
                        "Ошибка чтения Docker CLI",
                        "Couldn’t read Docker CLI output",
                    )
                })?
                .map_err(|e| e.to_string())?;
            if data.len() > LIMIT && timeout != DOWNLOAD {
                return Err(crate::message(
                    "Слишком большой ответ Docker. Ограничение на поток — 8 МБ.",
                    "Docker response too large. Each stream is limited to 8 MB.",
                )
                .into());
            }
            Ok(String::from_utf8_lossy(&data).into_owned())
        };
        let errors = read(stderr)?;
        if !status.success() {
            let reason = errors.trim().chars().take(1500).collect::<String>();
            return Err(if reason.is_empty() {
                format!("Docker CLI — {status}")
            } else {
                reason
            });
        }
        let mut text = read(stdout)?;
        if args.first() == Some(&"logs") && !errors.is_empty() {
            if !text.ends_with('\n') && !text.is_empty() {
                text.push('\n');
            }
            text.push_str(&errors);
            let mut lines = text.lines().collect::<Vec<_>>();
            lines.sort_by_key(|line| line.split_whitespace().next());
            return Ok(lines.join("\n"));
        }
        Ok(text)
    }
}
