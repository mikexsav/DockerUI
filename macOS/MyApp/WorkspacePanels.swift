import SwiftUI

struct Inspector: View {
    let container: DockerContainer?
    let editFiles: () -> Void
    let action: (ContainerAction) -> Void

    var body: some View {
        ScrollView {
            if let container {
                VStack(alignment: .leading, spacing: 15) {
                    VStack(alignment: .leading, spacing: 9) {
                        Label(container.name, systemImage: "shippingbox")
                            .font(.headline)
                            .lineLimit(1)
                            .help(container.name)
                        StatusLabel(title: container.state.isFailure ? L("Завершился · %@", String(describing: container.state.title)) : container.state.title,
                                    tone: container.state.tone)
                    }
                    Divider()
                    InspectorProperty(L("Образ"), container.image, mono: true)
                    if let project = container.project {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(L("Проект")).font(.caption).foregroundStyle(.secondary)
                            Button(project, systemImage: "folder", action: editFiles)
                                .font(.callout).buttonStyle(.link)
                                .help(L("Открыть файлы проекта"))
                        }
                    }
                    InspectorProperty(L("Последний запуск"), container.lastStart)
                    InspectorProperty(L("Политика перезапуска"), container.policy)
                    if container.ports != "—" {
                        InspectorProperty(L("Порты"), container.ports, mono: true)
                    }
                }
                .textSelection(.enabled)
                .padding(15)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contextMenu {
                    let primary: ContainerAction = container.state.isActive ? .stop : .start
                    Button(L(primary.rawValue), systemImage: primary.symbol) { action(primary) }
                    Button(L("Перезапустить"), systemImage: "arrow.clockwise") { action(.restart) }
                }
            } else {
                Text(L("Выберите контейнер"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(25)
            }
        }
        .background(Color(nsColor: .controlBackgroundColor))
        .accessibilityLabel(L("Инспектор контейнера"))
    }
}

struct ResourceInspector: View {
    let resource: DockerResource?
    let section: WorkspaceSection
    let usage: (DockerResource) -> String
    let demo: Bool

    var body: some View {
        ScrollView {
            if let resource {
                VStack(alignment: .leading, spacing: 15) {
                    Label(resource.name, systemImage: section.icon)
                        .font(.headline)
                        .lineLimit(1)
                        .help(resource.name)
                    Divider()
                    InspectorProperty(section == .images ? L("Тег") : L("Драйвер"), resource.tag, mono: true)
                    InspectorProperty(section == .networks ? (demo ? L("Подсеть") : "ID") : L("Размер"), resource.size)
                    InspectorProperty(section == .images ? L("Использование") : (demo ? L("Назначение") : L("Область")),
                                      section == .images ? usage(resource) : resource.detail)
                }
                .textSelection(.enabled)
                .padding(15)
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text(L("Выберите объект"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(25)
            }
        }
        .background(Color(nsColor: .controlBackgroundColor))
    }
}

private struct InspectorProperty: View {
    let label: String
    let value: String
    let mono: Bool

    init(_ label: String, _ value: String, mono: Bool = false) {
        self.label = label
        self.value = value
        self.mono = mono
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.system(.callout, design: mono ? .monospaced : .default))
        }
    }
}

struct OutputPane: View {
    @Binding var tab: OutputTab
    @Binding var selectedOperation: OperationRecord.ID?
    let container: DockerContainer?
    let operations: [OperationRecord]
    let demo: Bool
    let close: () -> Void
    @State private var terminalInput = ""
    @State private var transcript: [String] = []

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Picker(L("Нижняя панель"), selection: $tab) {
                    ForEach(OutputTab.allCases.filter { demo || $0 != .terminal }) { tab in Text(L(tab.rawValue)).tag(tab) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 223)
                Spacer()
                if tab == .journal, let container, !container.logs.isEmpty {
                    Button(L("Скопировать журнал"), systemImage: "document.on.document") {
                        copyText(container.logs.map { "\($0.time) \($0.level.rawValue) \($0.message)" }.joined(separator: "\n"))
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help(L("Скопировать журнал"))
                }
                Button(L("Закрыть панель"), systemImage: "xmark", action: close)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help(L("Закрыть панель"))
            }
            .padding(.horizontal, 12)
            .frame(height: 37)
            .background(.bar)
            Divider()
            switch tab {
            case .journal: journal
            case .terminal: terminal
            case .operations: history
            }
        }
        .onChange(of: container?.id) {
            transcript = []
            terminalInput = ""
        }
    }

    @ViewBuilder private var journal: some View {
        if let container, !container.logs.isEmpty {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(container.logs.enumerated()), id: \.element.id) { index, entry in
                        HStack(alignment: .top, spacing: 11) {
                            Text(entry.time).foregroundStyle(.secondary).frame(width: 116, alignment: .leading)
                            Text(entry.level.rawValue).foregroundStyle(logColor(entry.level))
                                .frame(width: 60, alignment: .leading)
                            Text(entry.message)
                                .foregroundStyle(entry.level == .error ? Color.red : Color.primary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .font(.system(.caption, design: .monospaced))
                        .padding(.horizontal, 13)
                        .padding(.vertical, 4)
                        .background(alternate(index))
                    }
                }
                .padding(.top, 3)
                .textSelection(.enabled)
            }
        } else {
            outputHint(container == nil ? L("Выберите контейнер, чтобы посмотреть журнал.") : L("В журнале пока нет записей."))
        }
    }

    @ViewBuilder private var terminal: some View {
        if let container {
            VStack(alignment: .leading, spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(L("Демо-терминал · %@", String(describing: container.name))).foregroundStyle(.secondary)
                        if container.state == .running {
                            Text(L("Введите help, чтобы увидеть команды демо-режима.")).foregroundStyle(.secondary)
                            ForEach(transcript.indices, id: \.self) { i in Text(transcript[i]) }
                        } else {
                            Text(L("Контейнер остановлен. Запустите его через контекстное меню."))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(11)
                    .textSelection(.enabled)
                }
                if container.state == .running {
                    Divider()
                    HStack {
                        Text("$").foregroundStyle(.secondary)
                        TextField(L("Демо-команда"), text: $terminalInput)
                            .textFieldStyle(.plain)
                            .onSubmit(runDemoCommand)
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 26)
                }
            }
            .font(.system(.caption, design: .monospaced))
        } else {
            outputHint(L("Выберите контейнер, чтобы открыть демо-терминал."))
        }
    }

    private var history: some View {
        VStack(spacing: 0) {
            Table(operations, selection: $selectedOperation) {
                TableColumn(L("Время"), value: \.time).width(min: 68, ideal: 90, max: 115)
                TableColumn(L("Операция"), value: \.title).width(min: 230, ideal: 560)
                TableColumn(L("Результат")) { item in
                    StatusLabel(title: item.failure == nil ? L("Готово") : L("Ошибка"),
                                tone: item.failure == nil ? .green : .red)
                }
                .width(min: 78, ideal: 96, max: 130)
            }
            .tableStyle(.bordered)
            .alternatingRowBackgrounds()
            if let detail = operations.first(where: { $0.id == selectedOperation })?.failure {
                Divider()
                Text(detail)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
            }
        }
    }

    private func outputHint(_ title: String) -> some View {
        Text(title)
            .font(.callout)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func runDemoCommand() {
        let input = terminalInput.trimmingCharacters(in: .whitespacesAndNewlines)
        terminalInput = ""
        guard !input.isEmpty else { return }
        if input == "clear" {
            transcript = []
            return
        }
        transcript.append("$ \(input)")
        switch input {
        case "help": transcript.append(L("Команды демо-режима: help, pwd, ls, clear"))
        case "pwd": transcript.append("/app")
        case "ls": transcript.append("config   logs")
        default: transcript.append(L("Эта команда недоступна в демо-режиме."))
        }
    }

    private func logColor(_ level: LogEntry.Level) -> Color {
        switch level {
        case .info: .secondary
        case .warning: .orange
        case .error: .red
        }
    }
}

private func alternate(_ index: Int) -> Color {
    index.isMultiple(of: 2) ? .clear : Color(nsColor: .alternatingContentBackgroundColors[1])
}

struct ComposeView: View {
    let project: ComposeProject
    let document: DockerFile?
    let applied: Bool
    let search: String
    let editFiles: () -> Void
    let apply: () -> Void
    @State private var showsChanges = true
    @SceneStorage("compose.servicesWidth") private var servicesWidth = 194.0

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                services
                    .frame(width: clampedWidth(servicesWidth))
                    .background(Color(nsColor: .controlBackgroundColor))
                servicesDivider
                filePreview
                    .frame(maxWidth: .infinity)
            }
            Divider()
            actions
        }
    }

    private func clampedWidth(_ value: CGFloat) -> CGFloat {
        min(244, max(182, value.rounded()))
    }

    private var servicesDivider: some View {
        Divider()
            .overlay {
                ComposeResizeHandle(width: servicesWidth) { servicesWidth = clampedWidth($0) }
                    .frame(width: 10)
            }
            .zIndex(1)
            .accessibilityElement()
            .accessibilityLabel(L("Ширина списка служб"))
            .accessibilityValue("\(Int(servicesWidth))")
            .accessibilityAdjustableAction { direction in
                servicesWidth = clampedWidth(servicesWidth + (direction == .increment ? 10 : -10))
            }
    }

    private var services: some View {
        VStack(spacing: 0) {
            Text(hasLocalEdits ? L("Исходные службы") : L("Службы"))
                .font(.headline)
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: 37)
                .background(.bar)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(project.services, id: \.name) { item in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: "shippingbox")
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.name).fontWeight(.medium)
                                if !hasLocalEdits {
                                    Text(applied ? L("Применено в демо") : item.change)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .font(.callout)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var hasLocalEdits: Bool {
        guard let document else { return false }
        return !document.text.utf8.elementsEqual(document.original.utf8)
    }

    private var filePreview: some View {
        let lines = project.changes
        return VStack(spacing: 0) {
            HStack {
                Button("compose.yaml", systemImage: "square.and.pencil", action: editFiles)
                    .buttonStyle(.link)
                    .fixedSize()
                    .help(hasLocalEdits ? L("Открыть локальный пример") : L("Открыть в редакторе — /srv/%@/compose.yaml", String(describing: project.rawValue)))
                ViewThatFits(in: .horizontal) {
                    Text(hasLocalEdits ? L("Локально") : "/srv/\(project.rawValue)").font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Color.clear.frame(width: 0, height: 0)
                }
                Spacer(minLength: 8)
                Picker(L("Представление файла"), selection: $showsChanges) {
                    Text(L("Файл")).tag(false)
                    Text(L("Изменения")).tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 145)
            }
            .font(.callout)
            .padding(.horizontal, 14)
            .frame(height: 37)
            .background(.bar)
            Divider()
            if showsChanges && hasLocalEdits, let document {
                ChangePreview(before: document.original, after: document.text, search: search)
            } else {
                sourceLines(lines)
            }
        }
    }

    private func sourceLines(_ lines: [ComposeLine]) -> some View {
        ScrollView([.vertical, .horizontal]) {
            LazyVStack(alignment: .leading, spacing: 0) {
                let shown = displayedLines(lines)
                ForEach(Array(shown.enumerated()), id: \.element.id) { index, line in
                    HStack(spacing: 9) {
                        Text("\(index + 1)").foregroundStyle(.secondary)
                            .frame(width: 25, alignment: .trailing)
                        Text(showsChanges ? sign(line.kind) : "")
                            .foregroundStyle(color(line.kind))
                            .frame(width: 14)
                        Text(line.text)
                            .background {
                                if !search.isEmpty && line.text.localizedStandardContains(search) {
                                    Color.yellow.opacity(0.35)
                                }
                            }
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: true, vertical: false)
                        Spacer(minLength: 0)
                    }
                    .font(.system(.callout, design: .monospaced))
                    .padding(.horizontal, 8)
                    .frame(height: 23)
                    .background(showsChanges && line.kind != .same ? color(line.kind).opacity(0.10) : alternate(index))
                }
            }
            .containerRelativeFrame(.horizontal, alignment: .leading)
            .textSelection(.enabled)
        }
        .defaultScrollAnchor(.topLeading, for: .alignment)
    }

    private func displayedLines(_ lines: [ComposeLine]) -> [ComposeLine] {
        if showsChanges { return lines }
        guard let document else { return lines.filter { $0.kind != .removed } }
        return document.text.components(separatedBy: "\n").enumerated().map {
            ComposeLine(id: $0.offset, kind: .same, text: $0.element)
        }
    }

    private var actions: some View {
        let changedCount = project.services.filter { $0.change != L("Без изменений") }.count
        return HStack {
            if hasLocalEdits {
                Text(document?.isDirty == true ? L("Есть несохранённые правки") : L("Локальная версия"))
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                ViewThatFits(in: .horizontal) {
                    Text(applied ? L("Демо-операция завершена · результат в журнале операций") :
                         L("Будут пересозданы контейнеры: %@", String(describing: changedCount)))
                    Text(applied ? L("Применено в демо") : L("К пересозданию: %@", String(describing: changedCount)))
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            }
            Spacer()
            Button(L("Открыть в редакторе"), action: editFiles)
            Button(L("Применить…"), action: apply)
                .buttonStyle(.borderedProminent)
                .disabled(applied || hasLocalEdits)
                .help(hasLocalEdits ? L("В демо можно применить только исходный план") : L("Применить план в демо"))
        }
        .padding(.horizontal, 13)
        .frame(height: 41)
        .background(.bar)
    }

    private func color(_ kind: ComposeLine.Kind) -> Color {
        switch kind {
        case .same: .primary
        case .added: .green
        case .removed: .red
        }
    }

    private func sign(_ kind: ComposeLine.Kind) -> String {
        switch kind {
        case .same: " "
        case .added: "+"
        case .removed: "−"
        }
    }
}

private struct ComposeResizeHandle: NSViewRepresentable {
    let width: CGFloat
    let resize: (CGFloat) -> Void

    func makeNSView(context: Context) -> Handle { Handle() }

    func updateNSView(_ view: Handle, context: Context) {
        view.width = width
        view.resize = resize
    }

    final class Handle: NSView {
        var width: CGFloat = 0
        var resize: ((CGFloat) -> Void)?
        private var origin: CGFloat = 0

        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .resizeLeftRight)
        }

        override func mouseDown(with event: NSEvent) {
            origin = event.locationInWindow.x - width
        }

        override func mouseDragged(with event: NSEvent) {
            resize?(event.locationInWindow.x - origin)
        }
    }
}
