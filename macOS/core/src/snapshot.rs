use crate::{
    Result,
    cli::{Docker, READ},
};
use serde_json::{Value, json};
use std::thread;

// The template selects only fields needed for display. Never emit inspect's Env or mounts.
const INSPECT: &str = r#"{"id":{{json .Id}},"started":{{json .State.StartedAt}},"exit":{{json .State.ExitCode}},"policy":{{json .HostConfig.RestartPolicy.Name}},"project":{{with .Config.Labels}}{{json (index . "com.docker.compose.project")}}{{else}}null{{end}},"files":{{with .Config.Labels}}{{json (index . "com.docker.compose.project.config_files")}}{{else}}null{{end}}}"#;

fn rows(data: &str) -> Result<Vec<Value>> {
    data.lines()
        .filter(|line| !line.trim().is_empty())
        .map(|line| {
            serde_json::from_str(line).map_err(|e| {
                format!(
                    "{} — {e}",
                    crate::message("Ответ Docker", "Docker response")
                )
            })
        })
        .collect()
}

fn text<'a>(row: &'a Value, key: &str) -> &'a str {
    row[key].as_str().filter(|s| !s.is_empty()).unwrap_or("—")
}

fn container(row: &Value, details: &Value) -> Value {
    let project = details["project"].as_str().filter(|s| !s.is_empty());
    let path = details["files"]
        .as_str()
        .and_then(|v| v.split(',').next())
        .filter(|p| p.starts_with('/') && !p.chars().any(char::is_control));
    let started = details["started"]
        .as_str()
        .filter(|s| !s.starts_with("0001-"));
    json!({
        "id":row["ID"], "name":text(row,"Names"), "image":text(row,"Image"),
        "state":text(row,"State"), "ports":text(row,"Ports"),
        "project":project, "composePath":path, "exitCode":details["exit"],
        "policy":details["policy"], "lastStart":started
    })
}

fn containers(docker: &Docker) -> Result<Vec<Value>> {
    let data = docker.execute(
        &[
            "container",
            "ls",
            "--all",
            "--no-trunc",
            "--format",
            "{{json .}}",
        ],
        READ,
    )?;
    let entries = rows(&data)?;
    let mut result = Vec::new();
    for chunk in entries.chunks(100) {
        let mut cmd = vec!["container", "inspect", "--format", INSPECT];
        for row in chunk {
            let id = text(row, "ID");
            if !crate::container_id(id) {
                return Err(crate::message(
                    "Неверный идентификатор контейнера.",
                    "Invalid container ID.",
                )
                .into());
            }
            cmd.push(id);
        }
        let details = rows(&docker.execute(&cmd, READ)?)?;
        for row in chunk {
            if let Some(info) = details.iter().find(|info| info["id"] == row["ID"]) {
                result.push(container(row, info));
            }
        }
    }
    Ok(result)
}

fn resources(docker: &Docker, kind: &str) -> Result<Vec<Value>> {
    let data = docker.execute(&[kind, "ls", "--format", "{{json .}}"], READ)?;
    let rows = rows(&data)?;
    Ok(rows.iter().map(|row| {
        let id = text(row,"ID");
        let driver = text(row,"Driver");
        let name = text(row,"Name");
        match kind {
            "image" => {
                let name = match text(row,"Repository") {
                    "<none>" | "—" => id,
                    repo => repo,
                };
                json!({"name":name,"tag":text(row,"Tag"),"size":text(row,"Size"),"detail":id})
            }
            "volume" => json!({"name":name,"tag":driver,"size":text(row,"Size"),"detail":text(row,"Scope")}),
            _ => json!({"name":name,"tag":driver,"size":id,"detail":text(row,"Scope")}),
        }
    }).collect())
}

pub fn read(docker: &Docker) -> Result<Value> {
    thread::scope(|s| {
        let images = s.spawn(|| resources(docker, "image"));
        let volumes = s.spawn(|| resources(docker, "volume"));
        let networks = s.spawn(|| resources(docker, "network"));
        let containers = containers(docker)?;
        let finish = |job: thread::ScopedJoinHandle<'_, Result<Vec<Value>>>| {
            job.join().map_err(|_| {
                crate::message(
                    "Ошибка обработки ресурсов Docker",
                    "Couldn’t process Docker resources",
                )
                .to_owned()
            })?
        };
        Ok(json!({
            "containers":containers,
            "images":finish(images)?,
            "volumes":finish(volumes)?,
            "networks":finish(networks)?,
        }))
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_forward_selected_fields() {
        let row = json!({"ID":"abc","Names":"dev","State":"exited","Image":"postgres:16"});
        let info = json!({"exit":1,"project":"stack","files":"/tmp/a.yml,/tmp/b.yml","Env":["PRIVATE=value"]});
        let result = container(&row, &info);
        assert_eq!(result["composePath"], "/tmp/a.yml");
        assert_eq!(result["exitCode"], 1);
        assert!(!result.to_string().contains("PRIVATE"));
        assert!(container(&row, &json!({"files":"relative.yml"}))["composePath"].is_null());
    }
}
