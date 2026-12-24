mod cli;
mod snapshot;

use cli::{ACTION, DOWNLOAD, Docker, READ};
use serde_json::{Value, json};
use std::env;
use std::process::ExitCode;

type Result<T> = std::result::Result<T, String>;

fn message(ru: &'static str, en: &'static str) -> &'static str {
    if env::var("DOCKERUI_LANGUAGE").as_deref() == Ok("ru") {
        ru
    } else {
        en
    }
}

fn contexts(raw: &str) -> Result<Vec<(String, String)>> {
    let mut known = Vec::new();
    for line in raw.lines().filter(|s| !s.trim().is_empty()) {
        let row: Value =
            serde_json::from_str(line).map_err(|e| format!("docker context ls — {e}"))?;
        let (Some(name), Some(endpoint)) = (row["Name"].as_str(), row["DockerEndpoint"].as_str())
        else {
            continue;
        };
        if !endpoint.starts_with("unix:///")
            || name.is_empty()
            || !row["Error"].as_str().unwrap_or("").is_empty()
        {
            continue;
        }
        let item = (name.to_owned(), endpoint.to_owned());
        if row["Current"] == true {
            known.insert(0, item);
        } else {
            known.push(item);
        }
    }
    Ok(known)
}

fn container_id(value: &str) -> bool {
    value.len() == 64 && value.bytes().all(|b| b.is_ascii_hexdigit())
}

fn image_name(value: &str) -> bool {
    value.starts_with(|c: char| c.is_ascii_alphanumeric() || c == '[')
        && value
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b"_-./:@[]".contains(&b))
}

fn port_binding(value: &str) -> bool {
    matches!(value.split(':').collect::<Vec<_>>().as_slice(), ["127.0.0.1", host, guest]
        if [host, guest].iter().all(|p| p.parse::<u16>().is_ok_and(|n| n > 0)))
}

fn operation<'a>(op: &'a str, args: &'a [&'a str]) -> Result<(Vec<&'a str>, u64)> {
    match (op, args) {
        ("logs", [id]) if container_id(id) => {
            Ok((vec!["logs", "--timestamps", "--tail", "300", id], READ))
        }
        ("start" | "stop" | "restart" | "remove", [id]) if container_id(id) => {
            Ok((vec![if op == "remove" { "rm" } else { op }, id], ACTION))
        }
        ("pull", [image]) if image_name(image) => Ok((vec!["pull", image], DOWNLOAD)),
        ("run", [name, image, network, restart, ports @ ..]) => {
            if !name.starts_with(|c: char| c.is_ascii_alphanumeric())
                || !name
                    .bytes()
                    .all(|b| b.is_ascii_alphanumeric() || b"_.-".contains(&b))
                || !image_name(image)
                || !matches!(*network, "bridge" | "none" | "host")
                || !matches!(*restart, "no" | "on-failure" | "always" | "unless-stopped")
            {
                return Err(crate::message(
                    "Проверьте имя, образ, сеть и политику перезапуска.",
                    "Check the name, image, network and restart policy.",
                )
                .into());
            }
            let mut cmd = vec![
                "run",
                "--detach",
                "--name",
                name,
                "--network",
                network,
                "--restart",
                restart,
            ];
            match ports {
                [] => {}
                [binding] if *network == "bridge" && port_binding(binding) => {
                    cmd.extend(["--publish", *binding])
                }
                _ => {
                    return Err(crate::message(
                        "Проверьте порты контейнера.",
                        "Check the container ports.",
                    )
                    .into());
                }
            }
            cmd.push(image);
            Ok((cmd, DOWNLOAD))
        }
        _ => Err(crate::message(
            "Некорректная команда DockerUI.",
            "Invalid DockerUI command.",
        )
        .into()),
    }
}

fn run(args: &[String]) -> Result<String> {
    if args.len() < 2 && args != ["contexts"] {
        return Err(crate::message(
            "Укажите команду и контекст.",
            "Provide a command and context.",
        )
        .into());
    }
    let binary = cli::executable()?;
    let names = Docker {
        binary,
        endpoint: None,
    }
    .execute(&["context", "ls", "--format", "{{json .}}"], READ)?;
    let local = contexts(&names)?;
    let argv = args.iter().map(String::as_str).collect::<Vec<_>>();
    if argv == ["contexts"] {
        return Ok(json!(local.iter().map(|(name, _)| name).collect::<Vec<_>>()).to_string());
    }
    let (op, context, rest) = (&argv[0], &argv[1], &argv[2..]);
    let endpoint = local
        .iter()
        .find(|(name, _)| name == context)
        .ok_or(crate::message(
            "Выберите локальный контекст Docker с Unix-сокетом.",
            "Select a local Docker context with a Unix socket.",
        ))?;
    let docker = Docker {
        binary,
        endpoint: Some(&endpoint.1),
    };
    if *op == "snapshot" && rest.is_empty() {
        return snapshot::read(&docker).map(|data| data.to_string());
    }
    let (command, timeout) = operation(op, rest)?;
    let output = docker.execute(&command, timeout)?;
    match *op {
        "run" => output
            .lines()
            .rev()
            .find(|line| container_id(line.trim()))
            .map(|id| id.trim().to_owned())
            .ok_or(
                crate::message(
                    "Обновите список для проверки запуска контейнера.",
                    "Refresh the list to check whether the container started.",
                )
                .into(),
            ),
        "logs" => Ok(output),
        _ => Ok(String::new()),
    }
}

fn main() -> ExitCode {
    match run(&env::args().skip(1).collect::<Vec<_>>()) {
        Ok(data) => {
            print!("{data}");
            ExitCode::SUCCESS
        }
        Err(message) => {
            eprintln!("{message}");
            ExitCode::FAILURE
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn local_contexts_only() {
        let raw = r#"{"Name":"prod","DockerEndpoint":"ssh://example.org"}
{"Name":"dev","DockerEndpoint":"unix:///tmp/dev"}
{"Name":"default","Current":true,"DockerEndpoint":"unix:///var/run/docker.sock"}"#;
        let names = contexts(raw).unwrap();
        assert_eq!(names.len(), 2);
        assert_eq!(names[0].0, "default");
    }

    #[test]
    fn only_expected_operations() {
        let id = "a".repeat(64);
        assert_eq!(operation("remove", &[&id]).unwrap().0, vec!["rm", &id]);
        assert!(operation("stop", &["--all"]).is_err());
        assert!(operation("pull", &["--quiet"]).is_err());
        assert!(operation("run", &["web", "-v", "bridge", "no"]).is_err());
        assert!(operation("run", &["web", "nginx", "bridge", "no", "0.0.0.0:8080:80"]).is_err());
        assert!(
            operation(
                "run",
                &["web", "nginx", "bridge", "no", "127.0.0.1:8080:80"]
            )
            .is_ok()
        );
    }
}
