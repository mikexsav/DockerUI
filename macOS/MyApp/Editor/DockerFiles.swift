import AppKit
import Observation

enum DockerFormat: String, CaseIterable, Identifiable {
    case compose = "compose.yaml"
    case docker = "Dockerfile"
    case environment = ".env"
    case ignore = ".dockerignore"
    case text = "Текст"

    var id: Self { self }
    var symbol: String {
        switch self {
        case .compose: "square.stack.3d.up"
        case .docker: "shippingbox"
        case .environment: "equal.square"
        case .ignore: "eye.slash"
        case .text: "doc.plaintext"
        }
    }

    static func detect(_ name: String) -> Self {
        let file = name.lowercased()
        if file.contains("dockerfile") || file.contains("containerfile") { return .docker }
        if file.hasSuffix(".yaml") || file.hasSuffix(".yml") { return .compose }
        if file.hasPrefix(".env") || file.hasSuffix(".env") { return .environment }
        if file.hasSuffix(".dockerignore") { return .ignore }
        return .text
    }

    var purpose: String {
        switch self {
        case .compose: L("Описывает сервисы проекта и их связи, порты и тома.")
        case .docker: L("Задаёт шаги сборки образа и команду запуска контейнера.")
        case .environment: L("Значения переменных для подстановки в Compose. Не публикуйте секреты в Git.")
        case .ignore: L("Исключает файлы и папки из контекста сборки образа.")
        case .text: L("Локальный текстовый файл в кодировке UTF-8.")
        }
    }

    func hint(for line: String) -> (String, String)? {
        let part = line.trimmingCharacters(in: .whitespaces)
        guard !part.isEmpty, !part.hasPrefix("#") else { return nil }
        let key = String(part.prefix { !$0.isWhitespace && $0 != ":" && $0 != "=" })
        switch self {
        case .compose: return Self.yamlHelp[key].map { (key, $0) }
        case .docker: return Self.dockerHelp[key.uppercased()].map { (key.uppercased(), $0) }
        default: return nil
        }
    }

    static let dockerHelp = [
        "FROM": L("Базовый образ для этого этапа сборки."),
        "WORKDIR": L("Рабочая папка для следующих команд и запуска приложения."),
        "COPY": L("Копирует файлы в образ из контекста сборки или другого этапа."),
        "RUN": L("Выполняет команду во время сборки образа."),
        "EXPOSE": L("Документирует порт приложения. Для доступа с Mac укажите проброс в ports."),
        "CMD": L("Команда или аргументы по умолчанию при запуске контейнера."),
        "USER": L("Пользователь, от имени которого выполняются следующие команды."),
        "ENV": L("Переменная окружения, которая сохраняется в образе."),
        "ENTRYPOINT": L("Программа, запускаемая при старте контейнера."),
        "ARG": L("Переменная, передаваемая во время сборки.")
    ]
    static let yamlHelp = [
        "services": L("Каждый вложенный ключ описывает отдельный сервис проекта."),
        "image": L("Образ сервиса. После двоеточия обычно указывают его тег."),
        "build": L("Путь к контексту сборки или параметры сборки образа."),
        "ports": L("В короткой записи слева указан порт хоста, справа — порт контейнера."),
        "restart": L("Когда Docker должен повторно запускать завершившийся контейнер."),
        "environment": L("Переменные, которые получает процесс внутри контейнера."),
        "env_file": L("Файл с переменными окружения, передаваемыми в контейнер."),
        "volumes": L("Монтирование данных в контейнер или описание именованных томов проекта."),
        "depends_on": L("Задаёт зависимости и порядок запуска сервисов.")
    ]
}

enum EditorError: LocalizedError {
    case unsupported, conflict, alreadyOpen
    var errorDescription: String? {
        switch self {
        case .unsupported: L("Выберите текстовый файл UTF-8 размером до 1 МБ.")
        case .conflict: L("Файл на диске изменён. Сохраните правки под другим именем, чтобы сохранить обе версии.")
        case .alreadyOpen: L("Этот файл уже открыт в другой вкладке. Выберите другое имя.")
        }
    }
}

@MainActor @Observable
final class DockerFile: Identifiable {
    private static let sizeLimit = 1_048_576
    let id = UUID()
    let project: String?
    let original: String
    private(set) var url: URL?
    private(set) var name: String
    private(set) var saved: String
    private var diskData: Data?
    private var hasBOM = false
    private var crlf = false
    var text: String
    var line = 1
    var column = 1
    var currentLine = ""
    @ObservationIgnored lazy var editor = SourcePane(file: self)

    var isDirty: Bool { text.utf8.elementsEqual(saved.utf8) == false || (project == nil && url == nil) }
    var format: DockerFormat { .detect(name) }
    var folder: String { project ?? url?.deletingLastPathComponent().lastPathComponent ?? L("Новый файл") }

    init(name: String, project: String? = nil, template: String, url: URL? = nil) {
        self.name = name
        self.project = project
        self.original = template
        self.text = template
        self.saved = template
        self.url = url
        currentLine = String(template.prefix { !$0.isNewline })
    }

    func read() throws {
        guard let url else { return }
        guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw EditorError.unsupported
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: Self.sizeLimit + 1) ?? Data()
        let bom = data.starts(with: [0xef, 0xbb, 0xbf])
        guard data.count <= Self.sizeLimit, !data.contains(0),
              let value = String(data: data.dropFirst(bom ? 3 : 0), encoding: .utf8)
        else { throw EditorError.unsupported }
        diskData = data
        hasBOM = bom
        crlf = value.contains("\r\n")
        saved = value.replacingOccurrences(of: "\r\n", with: "\n")
        text = saved
        currentLine = String(saved.prefix { !$0.isNewline })
    }

    func represents(_ target: URL) -> Bool {
        guard let url else { return false }
        if target == url { return true }
        // Also recognize alternate casing and hard links on the same volume.
        guard let sourceID = try? url.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier,
              let targetID = try? target.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
        else { return false }
        return sourceID.isEqual(targetID)
    }

    func write(to target: URL) throws {
        guard target.isFileURL else { throw EditorError.unsupported }
        if target != url, represents(target) { throw EditorError.alreadyOpen }
        if target == url {
            if let diskData {
                guard (try? target.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                      target.resolvingSymlinksInPath() == target else { throw EditorError.conflict }
                guard let handle = try? FileHandle(forReadingFrom: target) else { throw EditorError.conflict }
                defer { try? handle.close() }
                let current = try handle.read(upToCount: diskData.count + 1) ?? Data()
                guard current == diskData else { throw EditorError.conflict }
            } else if FileManager.default.fileExists(atPath: target.path) {
                throw EditorError.conflict
            }
        }
        var bytes = hasBOM ? Data([0xef, 0xbb, 0xbf]) : Data()
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        let output = crlf ? normalized.replacingOccurrences(of: "\n", with: "\r\n") : normalized
        bytes.append(contentsOf: output.utf8)
        guard bytes.count <= Self.sizeLimit, !bytes.contains(0) else { throw EditorError.unsupported }
        try bytes.write(to: target, options: .atomic)
        if project == nil || target == url {
            diskData = bytes
            saved = text
            url = target
            name = target.lastPathComponent
        }
    }
}

@MainActor @Observable
final class DockerFiles {
    var files: [DockerFile] = []
    var tabs: [DockerFile] = []
    var active: DockerFile?
    var comparing = false
    var error: String?
    var filter = ""
    var hasUnsavedChanges: Bool { files.contains(where: \.isDirty) }

    init(includeExamples: Bool = false) {
        if includeExamples { loadExamples() }
    }

    func loadExamples() {
        guard !files.contains(where: { $0.project != nil }) else { return }
        let root = URL.applicationSupportDirectory.appending(path: "DockerUI/Examples")
        for project in ComposeProject.allCases {
            let directory = root.appending(path: project.rawValue)
            do { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
            catch { self.error = error.localizedDescription }
            for (kind, source) in project.examples {
                let url = directory.appending(path: kind.rawValue)
                let file = DockerFile(name: kind.rawValue, project: project.rawValue, template: source, url: url)
                if FileManager.default.fileExists(atPath: url.path) {
                    do { try file.read() } catch { self.error = error.localizedDescription }
                }
                files.append(file)
            }
        }
        if tabs.isEmpty {
            tabs = Array(files.prefix(2))
            active = tabs.first
        }
    }

    func select(_ file: DockerFile) {
        if !tabs.contains(where: { $0.id == file.id }) { tabs.append(file) }
        active = file
        comparing = false
    }

    func composeFile(_ project: String) -> DockerFile? {
        files.first { $0.project == project && $0.format == .compose }
    }

    func openProject(_ project: String) {
        filter = ""
        if let file = composeFile(project) {
            select(file)
        }
    }

    func close(_ file: DockerFile, discardingChanges: Bool = false) {
        guard let i = tabs.firstIndex(where: { $0.id == file.id }) else { return }
        if file.isDirty {
            guard discardingChanges else { return }
            if file.project != nil { file.editor.restore(file.saved) }
        }
        tabs.remove(at: i)
        if active?.id == file.id {
            comparing = false
            active = tabs.isEmpty ? nil : tabs[min(i, tabs.count - 1)]
        }
        if file.project == nil { files.removeAll { $0.id == file.id } }
    }

    func create(_ format: DockerFormat) {
        let template = switch format {
        case .compose: "services:\n  web:\n    image: nginx:alpine\n    ports:\n      - \"127.0.0.1:8080:80\"\n"
        case .docker: "FROM alpine:latest\nWORKDIR /app\nCMD [\"sh\"]\n"
        case .environment: "PORT=8080\n"
        case .ignore: ".git\n.env*\n.DS_Store\n"
        case .text: ""
        }
        let file = DockerFile(name: L(format.rawValue), template: template)
        files.append(file)
        filter = ""
        select(file)
    }

    func open() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.showsHiddenFiles = true
        panel.canChooseDirectories = false
        panel.title = L("Открыть файлы Docker")
        guard panel.runModal() == .OK else { return }
        var failures: [String] = []
        for url in panel.urls {
            if !openFile(at: url), let error { failures.append(error) }
        }
        if !failures.isEmpty { error = failures.joined(separator: "\n") }
    }

    @discardableResult
    func openFile(at requestedURL: URL) -> Bool {
        error = nil
        do {
            guard requestedURL.isFileURL, requestedURL.host().map({ $0.isEmpty || $0 == "localhost" }) ?? true
            else { throw EditorError.unsupported }
            let url = requestedURL.resolvingSymlinksInPath()
            filter = ""
            if let existing = files.first(where: { $0.represents(url) }) {
                select(existing)
                return true
            }
            let file = DockerFile(name: url.lastPathComponent, template: "", url: url)
            try file.read()
            files.append(file)
            select(file)
            return true
        } catch {
            self.error = "\(requestedURL.lastPathComponent) — \(error.localizedDescription)"
            return false
        }
    }

    func save(_ file: DockerFile, asCopy: Bool = false) {
        error = nil
        var target = file.url
        if asCopy || target == nil {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = file.name
            panel.showsHiddenFiles = true
            panel.title = L("Сохранить как")
            guard panel.runModal() == .OK else { return }
            target = panel.url?.resolvingSymlinksInPath()
        }
        guard let target else { return }
        do {
            if files.contains(where: { $0.id != file.id && $0.represents(target) }) { throw EditorError.alreadyOpen }
            try file.write(to: target)
            if asCopy && file.project != nil && target != file.url {
                let copy = DockerFile(name: target.lastPathComponent, template: "", url: target)
                try copy.read()
                files.append(copy)
                select(copy)
            }
            comparing = false
        } catch { self.error = error.localizedDescription }
    }
}

extension ComposeProject {
    var examples: [(DockerFormat, String)] {
        let yaml = changes.filter { $0.kind != .removed }.map(\.text).joined(separator: "\n") + "\n"
        let docker = """
        # Сборка приложения
        FROM node:22-alpine AS build
        WORKDIR /app

        COPY package*.json ./
        RUN npm ci
        COPY . .
        RUN npm run build

        # Запуск сервиса
        FROM node:22-alpine
        WORKDIR /app
        COPY --from=build /app/dist ./dist
        COPY package*.json ./
        RUN npm ci --omit=dev

        ENV NODE_ENV=production
        USER node
        EXPOSE 8080
        CMD ["node", "dist/index.js"]

        """
        switch self {
        case .checkout:
            return [(.compose, yaml), (.docker, docker),
                    (.environment, "NODE_ENV=development\nPORT=8080\nQUEUE_URL=redis://redis-cache:6379\n"),
                    (.ignore, ".git\n.env*\nnode_modules\ndist\n*.log\n")]
        case .monitoring:
            return [(.compose, yaml), (.environment, "GRAFANA_PORT=3000\nPROMETHEUS_PORT=9090\n")]
        }
    }
}
