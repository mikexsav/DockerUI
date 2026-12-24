"""Run 'cargo build' then 'python3 tests/docker_cli.py' with the Docker CLI installed.

Exercise DockerUICore + the real Docker CLI against an isolated HTTP fixture.
No daemon, registry access or changes to the user's Docker configuration needed.
"""

import json
import os
import re
import secrets
import socketserver
import struct
import subprocess
import tempfile
import threading
from http.server import BaseHTTPRequestHandler
from pathlib import Path
from urllib.parse import parse_qs, urlsplit

CORE = Path(__file__).resolve().parents[1] / "target/debug/DockerUICore"
CONTAINER = secrets.token_hex(32)
CREATED = secrets.token_hex(32)
UNLABELED = secrets.token_hex(32)
IMAGE = "dockerui.invalid/test/fixture:v1"
IMAGE_ID = "sha256:" + secrets.token_hex(32)
NETWORK = secrets.token_hex(32)
LABELS = {
    "com.docker.compose.project": "demo",
    "com.docker.compose.project.config_files": "/tmp/compose.yaml,/tmp/override.yaml",
}
START = "2026-01-02T03:04:05.123456789Z"


def log_frame(stream, second, message):
    # Docker multiplexes stdout and stderr when the container has no TTY.
    line = f"2026-01-02T03:04:{second:02d}.100000000Z {message}\n".encode()
    return struct.pack(">BxxxI", stream, len(line)) + line


class DockerAPI(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def respond(self, status, payload=None, mime="application/json"):
        data = b"" if payload is None else payload
        if not isinstance(data, bytes):
            data = json.dumps(payload).encode()
        self.send_response(status)
        self.send_header("API-Version", "1.48")
        self.send_header("OSType", "linux")
        self.send_header("Content-Type", mime)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(data)

    def handle_request(self):
        url = urlsplit(self.path)
        path = re.sub(r"^/v[0-9.]+/", "/", url.path)
        query = parse_qs(url.query)
        body = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        self.server.requests.append((self.command, path, query, body))
        if path == "/_ping":
            self.respond(200, b"OK", "text/plain")
        elif path == "/containers/json":
            self.respond(200, [{
                "Id": CONTAINER, "Names": ["/demo-api"], "Image": IMAGE, "ImageID": IMAGE_ID,
                "Labels": LABELS, "State": "exited", "Status": "Exited (3)", "Created": 1700000000,
                "Ports": [{"IP": "127.0.0.1", "PublicPort": 8080, "PrivatePort": 80, "Type": "tcp"}],
                "NetworkSettings": {"Networks": {}}, "HostConfig": {"NetworkMode": "bridge"},
            }, {
                "Id": UNLABELED, "Names": ["/standalone"], "Image": IMAGE, "ImageID": IMAGE_ID,
                "Labels": None, "State": "running", "Status": "Up 2 seconds", "Created": 1700000000,
                "NetworkSettings": {"Networks": {}}, "HostConfig": {"NetworkMode": "bridge"},
            }])
        elif path == f"/containers/{UNLABELED}/json":
            self.respond(200, {
                "Id": UNLABELED, "Name": "/standalone", "Image": IMAGE_ID,
                "Config": {"Labels": None}, "State": {"StartedAt": START, "ExitCode": 0},
                "HostConfig": {"RestartPolicy": {"Name": "no"}},
            })
        elif path == f"/containers/{CONTAINER}/json":
            self.respond(200, {
                "Id": CONTAINER, "Name": "/demo-api", "Image": IMAGE_ID,
                "Config": {"Labels": LABELS, "Tty": False, "Env": ["HIDDEN=redaction-canary"]},
                "State": {"StartedAt": START, "ExitCode": 3, "Status": "exited"},
                "HostConfig": {"RestartPolicy": {"Name": "on-failure"}},
            })
        elif path == "/images/json":
            self.respond(200, [{"Id": IMAGE_ID, "RepoTags": [IMAGE], "Size": 8000000, "Created": 1700000000}])
        elif path == "/networks":
            self.respond(200, [{"Id": NETWORK, "Name": "test-net", "Driver": "bridge", "Scope": "local"}])
        elif path == "/volumes":
            self.respond(200, {"Volumes": [{"Name": "test-vol", "Driver": "local", "Scope": "local"}]})
        elif path == f"/containers/{CONTAINER}/logs":
            frames = log_frame(1, 1, "first") + log_frame(2, 2, "error") + log_frame(1, 3, "last")
            self.respond(200, frames, "application/vnd.docker.raw-stream")
        elif path == "/images/create":
            self.respond(200, b'{"status":"downloaded"}\n')
        elif path == "/containers/create":
            self.respond(201, {"Id": CREATED, "Warnings": []})
        elif path in (f"/containers/{CONTAINER}/{op}" for op in ("start", "stop", "restart")):
            self.respond(204)
        elif path == f"/containers/{CREATED}/start" or path == f"/containers/{CONTAINER}":
            self.respond(204)
        else:
            self.respond(404, {"message": f"Unexpected request {self.command} {path}"})

    do_HEAD = do_GET = do_POST = do_DELETE = handle_request


def exercise(root, server):
    config = root / "config"
    config.mkdir()
    name = "test-" + secrets.token_hex(12)
    env = {"DOCKER_CONFIG": str(config), "HOME": str(root), "PATH": os.environ["PATH"]}
    endpoint = "unix://" + server.server_address

    def command(*args):
        return subprocess.check_output(args, env=env, text=True, timeout=20).strip()

    command("docker", "context", "create", name, "--docker", "host=" + endpoint)
    (config / "config.json").write_text(json.dumps({"currentContext": name}))
    description, = json.loads(command("docker", "context", "inspect", name))
    actual = description["Endpoints"]["docker"]["Host"]
    # Fail closed, including under python -O. Never pass the default context to the core.
    if actual != endpoint or json.loads(command(CORE, "contexts"))[0] != name:
        raise RuntimeError("Docker CLI did not select the temporary socket")

    def invoke(operation, *args):
        server.requests.clear()
        result = command(CORE, operation, name, *args)
        return result, [r for r in server.requests if r[1] != "/_ping"]

    data, requests = invoke("snapshot")
    if not any(r[1] == "/containers/json" for r in requests) or CONTAINER not in data:
        raise RuntimeError("Snapshot did not reach the temporary Docker API")
    snapshot = json.loads(data)
    assert "redaction-canary" not in data
    item, other = sorted(snapshot["containers"], key=lambda container: container["name"])
    assert other["name"] == "standalone" and other["project"] is None and other["composePath"] is None
    assert (item["name"], item["image"], item["project"]) == ("demo-api", IMAGE, "demo")
    assert (item["state"], item["exitCode"], item["policy"]) == ("exited", 3, "on-failure")
    assert item["composePath"] == "/tmp/compose.yaml" and item["lastStart"] == START
    assert "8080" in item["ports"]
    assert snapshot["images"][0]["name"] == IMAGE.split(":")[0]
    assert snapshot["volumes"][0]["name"] == "test-vol"
    assert snapshot["networks"][0]["name"] == "test-net"

    logs, requests = invoke("logs", CONTAINER)
    assert [line.split(" ", 1)[1] for line in logs.splitlines()] == ["first", "error", "last"]
    assert requests[-1][2]["tail"] == ["300"]

    # CLI errors must propagate to Swift, including after a container disappeared.
    failed = subprocess.run(
        [CORE, "logs", name, secrets.token_hex(32)], env=env,
        capture_output=True, text=True, timeout=20,
    )
    assert failed.returncode != 0 and "Unexpected request" in failed.stderr

    for op in ("start", "stop", "restart"):
        _, requests = invoke(op, CONTAINER)
        assert requests[-1][:2] == ("POST", f"/containers/{CONTAINER}/{op}")
    _, requests = invoke("remove", CONTAINER)
    assert requests[-1][:2] == ("DELETE", f"/containers/{CONTAINER}")
    assert requests[-1][2].get("force", ["0"])[0] not in {"1", "true"}
    _, requests = invoke("pull", IMAGE)
    assert requests[-1][:2] == ("POST", "/images/create")
    assert requests[-1][2]["fromImage"] == [IMAGE.split(":")[0]]
    result, requests = invoke("run", name, IMAGE, "bridge", "on-failure", "127.0.0.1:8080:80")
    assert result == CREATED
    create = next(r for r in requests if r[1] == "/containers/create")
    payload = json.loads(create[3])
    assert payload["Image"] == IMAGE
    settings = payload["HostConfig"]
    assert create[2]["name"] == [name]
    assert settings["RestartPolicy"]["Name"] == "on-failure"
    assert settings["NetworkMode"] == "bridge"
    assert settings["PortBindings"]["80/tcp"] == [{"HostIp": "127.0.0.1", "HostPort": "8080"}]
    assert requests[-1][:2] == ("POST", f"/containers/{CREATED}/start")
    print("PASS: contexts, snapshot, logs, start, stop, restart, remove, pull, run")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="dui-", dir="/tmp") as directory:
        root = Path(directory)
        with socketserver.ThreadingUnixStreamServer(str(root / "engine.sock"), DockerAPI) as server:
            server.requests = []
            thread = threading.Thread(target=server.serve_forever, daemon=True)
            thread.start()
            try:
                exercise(root, server)
            finally:
                server.shutdown()
                thread.join()
