import Foundation
import Observation

enum ContainerState: Equatable {
    case running, paused, restarting
    case stopped
    case exited(Int)

    var title: String {
        switch self {
        case .running: L("Работает")
        case .paused: L("На паузе")
        case .restarting: L("Перезапуск")
        case .stopped: L("Остановлен")
        case .exited(0): L("Завершён")
        case .exited(let code): L("Код %@", String(describing: code))
        }
    }

    var isActive: Bool { self == .running || self == .paused || self == .restarting }

    var isFailure: Bool {
        if case .exited(let code) = self { return code != 0 }
        return false
    }
}

struct DockerContainer: Identifiable {
    var id = UUID()
    var name: String
    var image: String
    var project: String? = nil
    var state: ContainerState = .running
    var ports = "—"
    var policy = L("Нет")
    var lastStart = L("Сегодня в 11:06:44")
    var logs: [LogEntry] = []
    var engineID: String?
    var composePath: String?
}

struct LogEntry: Identifiable {
    enum Level: String { case info = "INFO", warning = "WARN", error = "ERROR" }
    let id = UUID()
    var time: String
    var level: Level
    var message: String

    static func info(_ message: String) -> Self {
        Self(time: Date.now.formatted(.dateTime.hour().minute().second()), level: .info, message: message)
    }
}

struct DockerResource: Identifiable {
    var id: String { "\(name):\(tag)" }
    var name: String
    var tag: String
    var size: String
    var detail: String
}

struct DockerHost: Identifiable {
    let id = UUID()
    var name: String
    var address: String
    var user: String
    var context: String?
    var connected = false
    var containers: [DockerContainer] = []
    var images: [DockerResource] = []
    var operations: [OperationRecord] = []
    var appliedProjects: Set<ComposeProject> = []
}

struct OperationRecord: Identifiable {
    let id = UUID()
    var time: String
    var title: String
    var failure: String? = nil
}

enum ComposeProject: String, CaseIterable, Identifiable {
    case checkout, monitoring
    var id: String { rawValue }

    var services: [(name: String, change: String)] {
        switch self {
        case .checkout:
            [("api", L("Новый образ")), ("worker", L("Политика перезапуска")),
             ("db", L("Без изменений")), ("web", L("Без изменений"))]
        case .monitoring:
            [("grafana", L("Новый образ")), ("prometheus", L("Без изменений"))]
        }
    }

    var changes: [ComposeLine] {
        let lines: [(ComposeLine.Kind, String)] = switch self {
        case .checkout:
            [(.same, "services:"), (.same, "  api:"),
             (.removed, "    image: ghcr.io/acme/api:1.8"), (.added, "    image: ghcr.io/acme/api:1.9"),
             (.same, "    ports:"), (.same, "      - \"8080:8080\""), (.same, "  worker:"),
             (.same, "    image: ghcr.io/acme/worker:1.8"), (.removed, "    restart: \"no\""),
             (.added, "    restart: on-failure:3"), (.same, "  db:"),
             (.same, "    image: postgres:16-alpine"), (.same, "  web:"), (.same, "    image: nginx:1.27-alpine")]
        case .monitoring:
            [(.same, "services:"), (.same, "  grafana:"),
             (.removed, "    image: grafana/grafana:11.5"), (.added, "    image: grafana/grafana:11.6"),
             (.same, "  prometheus:"), (.same, "    image: prom/prometheus:v3.2")]
        }
        return lines.enumerated().map { ComposeLine(id: $0.offset + 1, kind: $0.element.0, text: $0.element.1) }
    }
}

struct ComposeLine: Identifiable {
    enum Kind { case same, added, removed }
    let id: Int
    var kind: Kind
    var text: String
}

enum WorkspaceSection: Hashable {
    case containers, images, volumes, networks, files, compose(String)

    var title: String {
        switch self {
        case .containers: L("Контейнеры")
        case .images: L("Образы")
        case .volumes: L("Тома")
        case .networks: L("Сети")
        case .files: L("Файлы Docker")
        case .compose(let project): project
        }
    }

    var icon: String {
        switch self {
        case .containers: "shippingbox"
        case .images: "square.stack.3d.up"
        case .volumes: "externaldrive"
        case .networks: "network"
        case .files: "doc.text"
        case .compose: "folder"
        }
    }
}

enum ContainerAction: String, Identifiable {
    case start = "Запустить"
    case restart = "Перезапустить"
    case stop = "Остановить"
    case remove = "Удалить"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .start: "play"
        case .restart: "arrow.clockwise"
        case .stop: "stop"
        case .remove: "trash"
        }
    }
}

@Observable
final class WorkspaceModel {
    private let engine = DockerEngine()
    private(set) var hosts: [DockerHost]
    private(set) var hostID: DockerHost.ID
    private(set) var refreshing = false
    private(set) var working: String?
    private(set) var issue: String?
    var operationError: String?
    private var localVolumes = [DockerResource]()
    private var localNetworks = [DockerResource]()
    private var revision = 0
    private var discovered = false
    private var pendingSelection: String?
    private(set) var createdContainer: UUID?

    init() {
        let name = UserDefaults.standard.string(forKey: "dockerContext") ?? "default"
        let local = Self.localHost(name)
        hosts = [local, Self.staging, DockerHost(name: "dev-02", address: "dev.example.net", user: "deploy")]
        hostID = local.id
    }

    private static func localHost(_ name: String) -> DockerHost {
        DockerHost(name: name, address: "Docker · " + name, user: "", context: name)
    }

    var host: DockerHost { hosts.first { $0.id == hostID } ?? hosts[0] }
    private var hostIndex: Int { hosts.firstIndex { $0.id == hostID } ?? 0 }
    var isDemo: Bool { host.context == nil }
    var projects: [String] {
        Set(host.containers.compactMap(\.project)).sorted()
    }

    func composePath(_ project: String) -> String? {
        host.containers.first { $0.project == project && $0.composePath != nil }?.composePath
    }

    func discover(silently: Bool = false) async {
        guard !refreshing, working == nil, !isDemo else { return }
        let token = revision
        if !silently { issue = nil }
        refreshing = true
        do {
            let names = try await engine.contexts()
            guard token == revision else { return }
            guard !names.isEmpty else {
                throw NSError(domain: "DockerUI", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: L("Создайте локальный контекст Docker с Unix-сокетом.")])
            }
            let locals = names.map { name in
                hosts.first { $0.context == name } ?? Self.localHost(name)
            }
            let preferred = UserDefaults.standard.string(forKey: "dockerContext")
            let selected = locals.first { $0.context == preferred } ?? locals[0]
            if discovered && !locals.contains(where: { $0.id == hostID }) {
                // Keep the selected target explicit if Docker removes a context.
                hosts = [host] + locals + hosts.filter { $0.context == nil }
                hosts[0].connected = false
                issue = L("Контекст больше недоступен. Выберите другой контекст в боковом меню.")
                refreshing = false
                return
            }
            hosts = locals + hosts.filter { $0.context == nil }
            if !discovered { hostID = selected.id }
            discovered = true
            refreshing = false
            await refresh()
        } catch {
            guard token == revision else { return }
            refreshing = false
            issue = error.localizedDescription
            hosts[hostIndex].connected = false
        }
    }

    func refresh() async {
        guard let context = host.context, !refreshing, working == nil else { return }
        if !discovered { await discover(); return }
        refreshing = true
        let token = revision
        defer { if revision == token { refreshing = false } }
        do {
            let snapshot = try await engine.snapshot(context: context)
            guard token == revision else { return }
            let previous = Dictionary(host.containers.map { ($0.id, $0.logs) }, uniquingKeysWith: { first, _ in first })
            let index = hostIndex
            hosts[index].containers = snapshot.containers.map {
                var item = $0
                item.logs = previous[item.id] ?? []
                return item
            }
            if let pendingSelection {
                createdContainer = snapshot.containers.first { $0.engineID == pendingSelection }?.id
                self.pendingSelection = nil
            }
            hosts[index].images = snapshot.images
            localVolumes = snapshot.volumes
            localNetworks = snapshot.networks
            hosts[index].connected = true
            issue = nil
        } catch {
            guard token == revision, !Task.isCancelled else { return }
            issue = error.localizedDescription
            hosts[hostIndex].connected = false
        }
    }

    func updateLog(id: UUID) async {
        guard let context = host.context, host.connected,
              let engineID = host.containers.first(where: { $0.id == id })?.engineID else { return }
        let token = revision
        let log: [LogEntry]
        do {
            log = try await engine.logs(context: context, id: engineID)
        } catch {
            log = [LogEntry(time: "—", level: .error, message: error.localizedDescription)]
        }
        guard !Task.isCancelled, token == revision,
              let index = host.containers.firstIndex(where: { $0.id == id }) else { return }
        hosts[hostIndex].containers[index].logs = log
    }

    private func operate(_ title: String, action: @escaping (String) async throws -> Void) {
        guard let context = host.context, host.connected, working == nil else { return }
        revision += 1
        refreshing = false
        working = title
        Task {
            do {
                try await action(context)
                record(title)
            } catch {
                operationError = error.localizedDescription
                record(title, failure: error.localizedDescription)
            }
            working = nil
            await refresh()
        }
    }

    func run(_ container: DockerContainer, port: String?, network: String, restart: String) {
        operate(L("Запуск ") + container.name) { context in
            self.pendingSelection = try await self.engine.run(
                name: container.name, image: container.image, port: port,
                network: network, restart: restart, context: context
            )
        }
    }

    var volumes: [DockerResource] {
        if !isDemo { return localVolumes }
        guard host.name == "staging-01" else { return [] }
        return [
            DockerResource(name: "checkout_pgdata", tag: "local", size: L("320 МБ"), detail: "checkout-db"),
            DockerResource(name: "monitoring_grafana", tag: "local", size: L("42 МБ"), detail: "grafana")
        ]
    }

    var networks: [DockerResource] {
        if !isDemo { return localNetworks }
        var items = [DockerResource(name: "bridge", tag: "bridge", size: "172.17.0.0/16", detail: L("По умолчанию"))]
        for project in projects {
            items.append(DockerResource(name: "\(project)_default", tag: "bridge",
                                        size: project == "checkout" ? "172.18.0.0/16" : "172.19.0.0/16",
                                        detail: project))
        }
        return items
    }

    func connect(to id: DockerHost.ID) {
        guard working == nil, let index = hosts.firstIndex(where: { $0.id == id }) else { return }
        revision += 1
        refreshing = false
        hostID = id
        pendingSelection = nil
        issue = nil
        if let name = host.context {
            UserDefaults.standard.set(name, forKey: "dockerContext")
            hosts[index].connected = false
            Task { await refresh() }
            return
        }
        if !hosts[index].connected {
            hosts[index].connected = true
            record(L("Демо-подключение к %@", String(describing: hosts[index].name)))
        }
    }

    func addHost(name: String, address: String, user: String) -> DockerHost.ID {
        let server = DockerHost(name: name, address: address, user: user)
        hosts.append(server)
        return server.id
    }

    @discardableResult
    func create(_ container: DockerContainer) -> DockerContainer.ID {
        var container = container
        let (repository, tag) = Self.imageParts(container.image)
        container.image = "\(repository):\(tag)"
        hosts[hostIndex].containers.append(container)
        pullImage(container.image)
        record(L("Запуск %@", String(describing: container.name)))
        return container.id
    }

    func pullImage(_ reference: String) {
        if !isDemo {
            operate(L("Загрузка ") + reference) { context in try await self.engine.pull(reference, context: context) }
            return
        }
        let (name, tag) = Self.imageParts(reference)
        guard !host.images.contains(where: { $0.name == name && $0.tag == tag }) else { return }
        hosts[hostIndex].images.append(DockerResource(name: name, tag: tag, size: "—", detail: L("Не используется")))
        record(L("Загрузка %@:%@", String(describing: name), String(describing: tag)))
    }

    func perform(_ action: ContainerAction, id: DockerContainer.ID) {
        let server = hostIndex
        guard let index = hosts[server].containers.firstIndex(where: { $0.id == id }) else { return }
        let name = hosts[server].containers[index].name
        if !isDemo {
            guard let engineID = hosts[server].containers[index].engineID else { return }
            operate(L(action.rawValue) + " · " + name) { context in
                try await self.engine.perform(action, context: context, id: engineID)
            }
            return
        }
        switch action {
        case .remove:
            hosts[server].containers.remove(at: index)
        case .stop:
            hosts[server].containers[index].state = .stopped
            hosts[server].containers[index].logs.append(.info("Container stopped"))
        case .start, .restart:
            hosts[server].containers[index].state = .running
            hosts[server].containers[index].lastStart = Date.now.formatted(date: .omitted, time: .standard)
            hosts[server].containers[index].logs.append(.info(action == .start ? "Container started" : "Container restarted"))
        }
        record("\(L(action.rawValue)) \(name)")
    }

    func apply(_ project: ComposeProject) {
        guard isDemo, !host.appliedProjects.contains(project) else { return }
        let server = hostIndex
        let service = project == .checkout ? "checkout-api" : "grafana"
        let ref = project == .checkout ? "ghcr.io/acme/api:1.9" : "grafana/grafana:11.6"
        if !host.images.contains(where: { "\($0.name):\($0.tag)" == ref }) { pullImage(ref) }
        if let index = hosts[server].containers.firstIndex(where: { $0.name == service }) {
            hosts[server].containers[index].image = ref
            hosts[server].containers[index].logs.append(.info("Container recreated by Compose"))
        }
        if project == .checkout,
           let worker = hosts[server].containers.firstIndex(where: { $0.name == "checkout-worker" }) {
            hosts[server].containers[worker].state = .exited(1)
            hosts[server].containers[worker].policy = L("При ошибке, до 3 попыток")
            hosts[server].containers[worker].logs.append(LogEntry(
                time: Date.now.formatted(date: .omitted, time: .standard),
                level: .error, message: "Missing required environment variable: QUEUE_URL"
            ))
            record(L("Применение checkout · API пересоздан, воркер завершился"),
                   failure: "Missing required environment variable: QUEUE_URL")
        } else {
            record(L("Применение %@", String(describing: project.rawValue)))
        }
        hosts[server].appliedProjects.insert(project)
    }

    func imageUsage(_ image: DockerResource) -> String {
        let count = host.containers.filter { $0.image == "\(image.name):\(image.tag)" }.count
        return count == 0 ? L("Не используется") : L("Контейнеров: %@", String(describing: count))
    }

    private static func imageParts(_ reference: String) -> (String, String) {
        let lastSlash = reference.lastIndex(of: "/")
        let colon = reference.lastIndex(of: ":")
        let name: String
        let tag: String
        if let colon, lastSlash.map({ colon > $0 }) ?? true {
            name = String(reference[..<colon])
            tag = String(reference[reference.index(after: colon)...])
        } else {
            name = reference
            tag = "latest"
        }
        return (name, tag)
    }

    private func record(_ title: String, failure: String? = nil) {
        let time = Date.now.formatted(.dateTime.hour().minute().second())
        hosts[hostIndex].operations.insert(OperationRecord(time: time, title: title, failure: failure), at: 0)
    }

    private static let staging: DockerHost = {
        let logs = [
            LogEntry(time: "11:06:44.217", level: .info, message: "boot: checkout-worker 1.8.0"),
            LogEntry(time: "11:06:44.235", level: .info, message: "config: reading environment"),
            LogEntry(time: "11:06:44.241", level: .error, message: "Missing required environment variable: QUEUE_URL"),
            LogEntry(time: "11:06:44.247", level: .error, message: "startup failed, exiting with code 1")
        ]
        let containers = [
            DockerContainer(name: "checkout-api", image: "ghcr.io/acme/api:1.8", project: "checkout", ports: "8080 → 8080"),
            DockerContainer(name: "checkout-web", image: "nginx:1.27-alpine", project: "checkout", ports: "443 → 443"),
            DockerContainer(name: "checkout-db", image: "postgres:16-alpine", project: "checkout", ports: "5432/tcp"),
            DockerContainer(name: "checkout-worker", image: "ghcr.io/acme/worker:1.8", project: "checkout",
                            state: .exited(1), policy: L("При ошибке, до 3 попыток"), logs: logs),
            DockerContainer(name: "grafana", image: "grafana/grafana:11.5", project: "monitoring", ports: "3000 → 3000"),
            DockerContainer(name: "prometheus", image: "prom/prometheus:v3.2", project: "monitoring", ports: "9090/tcp"),
            DockerContainer(name: "redis-cache", image: "redis:7.4-alpine", ports: "6379/tcp"),
            DockerContainer(name: "backup-nightly", image: "alpine:3.20", state: .exited(0))
        ]
        let images = [
            ("ghcr.io/acme/api", "1.8", L("164 МБ")), ("ghcr.io/acme/worker", "1.8", L("141 МБ")),
            ("nginx", "1.27-alpine", L("48 МБ")), ("postgres", "16-alpine", L("273 МБ")),
            ("grafana/grafana", "11.5", L("412 МБ")), ("prom/prometheus", "v3.2", L("295 МБ")),
            ("redis", "7.4-alpine", L("49 МБ")), ("alpine", "3.20", L("8 МБ"))
        ].map { DockerResource(name: $0.0, tag: $0.1, size: $0.2, detail: "linux/amd64") }
        return DockerHost(name: "staging-01", address: "staging.example.net", user: "deploy", connected: true,
                        containers: containers, images: images, operations: [
            OperationRecord(time: "11:06", title: L("Запуск checkout-worker"), failure: L("Переменная QUEUE_URL отсутствует")),
            OperationRecord(time: "10:58", title: L("Загрузка nginx:1.27-alpine")),
            OperationRecord(time: "10:42", title: L("Перезапуск checkout-api"))
        ])
    }()
}
