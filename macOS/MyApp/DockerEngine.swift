import CryptoKit
import Darwin
import Foundation
import os

struct DockerSnapshot {
    let containers: [DockerContainer]
    let images: [DockerResource]
    let volumes: [DockerResource]
    let networks: [DockerResource]
}

/// The bundled Rust core owns Docker discovery, validation and operations.
struct DockerEngine {
    private let executable: URL?

    init(executable: URL? = nil) {
        self.executable = executable ?? Bundle.main.url(forResource: "DockerUICore", withExtension: nil)
    }

    func contexts() async throws -> [String] {
        try await command(["contexts"]).decode([String].self)
    }

    func snapshot(context: String) async throws -> DockerSnapshot {
        let response = try await command(["snapshot", context]).decode(SnapshotResponse.self)
        return DockerSnapshot(
            containers: response.containers.map { $0.model },
            images: resources(response.images),
            volumes: resources(response.volumes),
            networks: resources(response.networks)
        )
    }

    private func resources(_ rows: [ResourceResponse]) -> [DockerResource] {
        var seen = Set<String>()
        return rows.compactMap { row in
            let item = DockerResource(name: row.name, tag: row.tag, size: row.size, detail: row.detail)
            return seen.insert(item.id).inserted ? item : nil
        }
    }

    func logs(context: String, id: String) async throws -> [LogEntry] {
        let output = try await command(["logs", context, id]).output()
        let log = String(decoding: output, as: UTF8.self)
        return log.split(whereSeparator: \.isNewline).suffix(300).map { line in
            let parts = line.split(separator: " ", maxSplits: 1)
            var time = "—"
            var message = String(line)
            if parts.count == 2, let timestamp = parseTimestamp(String(parts[0])) {
                time = timestamp.formatted(.dateTime.hour().minute().second().secondFraction(.fractional(3)))
                message = String(parts[1])
            }
            let level: LogEntry.Level
            if message.localizedCaseInsensitiveContains("error") || message.localizedCaseInsensitiveContains("fatal") {
                level = .error
            } else if message.localizedCaseInsensitiveContains("warn") {
                level = .warning
            } else {
                level = .info
            }
            return LogEntry(time: time, level: level, message: message)
        }
    }

    func perform(_ action: ContainerAction, context: String, id: String) async throws {
        let operation = switch action {
        case .start: "start"
        case .stop: "stop"
        case .restart: "restart"
        case .remove: "remove"
        }
        _ = try await command([operation, context, id], timeout: 90).output()
    }

    func pull(_ image: String, context: String) async throws {
        _ = try await command(["pull", context, image], timeout: 660).output()
    }

    func run(name: String, image: String, port: String?, network: String, restart: String,
             context: String) async throws -> String {
        var arguments = ["run", context, name, image, network, restart]
        if let port { arguments.append(port) }
        let data = try await command(arguments, timeout: 660).output()
        let id = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { throw CoreError(L("Docker не вернул идентификатор контейнера.")) }
        return id
    }

    private func command(_ arguments: [String], timeout: Int = 60) throws -> CoreCommand {
        guard let executable else { throw CoreError(L("В приложении отсутствует исполняемый файл DockerUICore.")) }
        return CoreCommand(executable: executable, arguments: arguments, timeout: timeout)
    }
}

private func parseTimestamp(_ string: String) -> Date? {
    guard string.contains("T") else { return nil }
    return try? Date.ISO8601FormatStyle(includingFractionalSeconds: string.contains(".")).parse(string)
}

private nonisolated struct SnapshotResponse: Decodable, Sendable {
    let containers: [ContainerResponse]
    let images, volumes, networks: [ResourceResponse]
}

private nonisolated struct ResourceResponse: Decodable, Sendable {
    let name, tag, size, detail: String
}

private nonisolated struct ContainerResponse: Decodable, Sendable {
    let id, name, image, state: String
    let project, composePath, ports, policy, lastStart: String?
    let exitCode: Int?

    @MainActor var model: DockerContainer {
        let status: ContainerState = switch state {
        case "running": .running
        case "paused": .paused
        case "restarting": .restarting
        case "exited", "dead": .exited(exitCode ?? 0)
        default: .stopped
        }
        let started = lastStart.flatMap(parseTimestamp)?.formatted(date: .abbreviated, time: .standard)
        // Preserve the selection across refreshes. Commands always use the full engine ID.
        let stableID = SHA256.hash(data: Data(id.utf8)).withUnsafeBytes {
            UUID(uuid: $0.loadUnaligned(as: uuid_t.self))
        }
        return DockerContainer(
            id: stableID, name: name, image: image, project: project, state: status,
            ports: ports ?? "—", policy: policy ?? "—", lastStart: started ?? lastStart ?? "—",
            engineID: id, composePath: composePath
        )
    }
}

private nonisolated struct CoreError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

private nonisolated struct CoreCommand: Sendable {
    let executable: URL
    let arguments: [String]
    let timeout: Int

    func decode<T: Decodable & Sendable>(_ type: T.Type) async throws -> T {
        let data = try await output()
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw CoreError(L("Не удалось прочитать ответ DockerUICore."))
        }
    }

    func output() async throws -> Data {
        try Task.checkCancellation()
        let cancelled = OSAllocatedUnfairLock(initialState: false)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(with: Result { try execute(cancelled: cancelled) })
                }
            }
        } onCancel: {
            cancelled.withLock { $0 = true }
        }
    }

    private func execute(cancelled: OSAllocatedUnfairLock<Bool>) throws -> Data {
        if cancelled.withLock({ $0 }) { throw CancellationError() }
        let process = Process()
        let output = Pipe()
        let errors = Pipe()
        process.executableURL = executable
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = errors
        var environment = ProcessInfo.processInfo.environment
        environment["DOCKERUI_LANGUAGE"] = Bundle.main.preferredLocalizations.first ?? "en"
        process.environment = environment
        try process.run()
        defer {
            if process.isRunning {
                kill(process.processIdentifier, SIGKILL)
                process.waitUntilExit()
            }
        }

        // Drain both pipes on a worker queue even if one fills before the other.
        var pipes = [output, errors].map {
            pollfd(fd: $0.fileHandleForReading.fileDescriptor, events: Int16(POLLIN), revents: 0)
        }
        var bytes = [Data(), Data()]
        var block = [UInt8](repeating: 0, count: 32_768)
        let deadline = ContinuousClock.now + .seconds(timeout)
        while process.isRunning || pipes.contains(where: { $0.fd >= 0 }) {
            if cancelled.withLock({ $0 }) { throw CancellationError() }
            guard ContinuousClock.now < deadline else { throw CoreError(L("Превышено время ожидания DockerUICore.")) }
            if poll(&pipes, 2, 100) < 0 {
                if errno == EINTR { continue }
                throw CoreError(L("Ошибка связи с DockerUICore."))
            }
            for index in pipes.indices where pipes[index].revents != 0 {
                let count = read(pipes[index].fd, &block, block.count)
                if count == 0 {
                    pipes[index].fd = -1
                } else if count < 0 {
                    if errno == EINTR { continue }
                    throw CoreError(L("Не удалось получить данные DockerUICore."))
                } else {
                    guard bytes[index].count + count <= 16 * 1_024 * 1_024 else {
                        throw CoreError(L("Ответ DockerUICore превышает 16 МБ."))
                    }
                    bytes[index].append(contentsOf: block.prefix(count))
                }
            }
        }
        guard process.terminationStatus == 0 else {
            let message = String(decoding: bytes[1].suffix(2048), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            throw CoreError(message.isEmpty ? L("DockerUICore завершился с кодом %@.", String(describing: process.terminationStatus)) : message)
        }
        return bytes[0]
    }
}
