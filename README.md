<p align="center">
  <img src="macOS/MyApp/Assets.xcassets/AppIcon.appiconset/icon_128@2x.png" width="120" alt="DockerUI icon">
</p>

# DockerUI

English · [Русский](README.ru.md)

DockerUI is a native macOS app for working with local Docker containers. Browse a Compose project, open the logs for a failing service, and edit its configuration in the same window. DockerUI follows your macOS language by default. To choose English or Russian, open **Settings → General → Language** (⌘,), then quit and reopen the app.

[Download for Apple silicon](https://github.com/mikexsav/DockerUI/releases/latest) · [MIT license](LICENSE)

## Getting started

1. Use a Mac with Apple silicon and macOS 26 or newer. Install Docker CLI and start a local engine such as Docker Desktop or Colima.
2. Open the release disk image and drag DockerUI into Applications. The current build is ad hoc signed and lacks Apple notarization. macOS may block the downloaded app. You can also build from source with Xcode.
3. Choose a context under **Contexts**. DockerUI lists local Unix socket contexts and remembers your selection without switching the global Docker CLI context.
4. Select a container to see its recent logs. Control-click the row to start, stop, restart or remove it. Use **+** to pull an image or run a container. Published ports bind to 127.0.0.1.

When the engine is offline, **Docker Files** opens the local editor and **Open Demo** opens a sample workspace. Entries marked **Demo** use simulated containers. The SSH dialog, sample terminal and Compose deployment preview are available only in that workspace.

## Working with projects

- Switch between icons, a list and columns. Search within a section or across the selected context.
- Inspect images, volumes and networks. The active window refreshes resources every eight seconds and the selected log every three seconds, showing up to 300 entries.
- Select a Compose project to filter containers by project label. Use **Open Compose…** to choose the local configuration. Saving edits writes to disk. Deploy live projects separately with your preferred Compose workflow.
- Edit Dockerfiles, Compose YAML, `.env` and `.dockerignore` files in tabs. Compare edits with the saved version, search and replace, and review syntax hints. The editor accepts UTF-8 text up to 1 MiB.

| Shortcut | Action |
| --- | --- |
| ⌘1 / ⌘2 / ⌘3 | Icons, list or columns |
| ⌘R | Refresh local contexts and resources |
| ⇧⌘E | Open the file editor |
| ⌘O / ⌘S | Open or save a file |
| ⌘F / ⌥⌘F | Find or replace |
| ⌘[ / ⌘] | Back or forward |
| ⌘, | Appearance and workspace settings |

## Build

Use Xcode 27.3 and a stable Rust toolchain with Cargo and the `aarch64-apple-darwin` target. Open `macOS/DockerUI.xcodeproj`, choose the **DockerUI** scheme and run it on My Mac. The Xcode build phase compiles the Rust helper using the locked dependencies and signs it inside the app.

```sh
xcodebuild -project macOS/DockerUI.xcodeproj -scheme DockerUI \
  -configuration Release -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath build build
```

The app is at `build/Build/Products/Release/DockerUI.app`. SwiftUI and AppKit provide the workspace and editor. The bundled Rust executable locates Docker, validates arguments, runs the CLI directly and returns JSON or log lines. It uses the current user's Docker access. The app runs outside App Sandbox to talk to the local CLI and sockets.

## Tests

```sh
swift macOS/Tests/Localization.swift build/Build/Products/Release/DockerUI.app
cd macOS/core
cargo test --locked
cargo build --locked
python3 tests/docker_cli.py
```

The integration test uses the installed Docker CLI with an isolated configuration and a temporary Unix socket serving Docker API fixtures. It exercises discovery, snapshots, logs and container actions.

DockerUI is an independent project by Mike Savchenko. See [third-party notices](THIRD_PARTY_NOTICES.txt) for the Rust libraries included in the app.
