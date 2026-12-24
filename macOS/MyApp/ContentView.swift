import AppKit
import SwiftUI

enum OutputTab: String, CaseIterable, Identifiable {
    case journal = "Журнал"
    case terminal = "Терминал"
    case operations = "Операции"
    var id: String { rawValue }
}

private enum WorkspaceSheet: String, Identifiable {
    case server, container, image
    var id: String { rawValue }
}

private struct WorkspaceLocation: Equatable {
    let host: DockerHost.ID
    let destination: SidebarDestination
}

private struct WorkspaceSearchHit: Identifiable {
    enum Target: Hashable {
        case container(DockerContainer.ID)
        case resource(WorkspaceSection, DockerResource.ID)
        case project(String)
    }

    let target: Target
    let title: String
    let section: WorkspaceSection
    var id: Target { target }
}

struct ContentView: View {
    let files: DockerFiles

    private func editFiles(_ project: String? = nil) {
        if let project {
            if model.isDemo {
                files.openProject(project)
            } else {
                let panel = NSOpenPanel()
                panel.prompt = L("Открыть")
                panel.message = L("Выберите файл Compose для проекта «%@».", String(describing: project))
                if let path = model.composePath(project) {
                    let url = URL(fileURLWithPath: path)
                    panel.message = L("Проверьте путь из метаданных проекта и выберите файл.\n") + path
                    if url.isFileURL && path.hasPrefix(NSHomeDirectory() + "/") {
                        panel.directoryURL = url.deletingLastPathComponent()
                    }
                }
                guard panel.runModal() == .OK, let url = panel.url else { return }
                files.openFile(at: url)
            }
        }
        navigate(to: .section(.files))
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var model = WorkspaceModel()
    @Environment(\.scenePhase) private var scenePhase
    @State private var destination: SidebarDestination = .section(.containers)
    @State private var backHistory: [WorkspaceLocation] = []
    @State private var forwardHistory: [WorkspaceLocation] = []
    @State private var selectedContainer: DockerContainer.ID?
    @State private var selectedResource: DockerResource.ID?
    @State private var selectedOperation: OperationRecord.ID?
    @State private var outputTab: OutputTab = .journal
    @AppStorage("showsOutput") private var showsOutput = true
    @AppStorage("showsInspector") private var showsInspector = true
    @AppStorage("containerLayout") private var layout = ContainerLayout.list
    @AppStorage("iconSize") private var iconSize = 48.0
    @AppStorage("groupByProject") private var grouping = false
    @AppStorage("defaultSearchScope") private var defaultScope = SearchScope.section
    @State private var sortOrder = [KeyPathComparator(\DockerContainer.name)]
    @State private var search = ""
    @State private var showsSearch = false
    @State private var showConnectionDetails = false
    @State private var searchFocusRequest = 0
    @State private var searchScope: SearchScope = .section
    @State private var chosenHit: WorkspaceSearchHit.ID?
    @State private var sheet: WorkspaceSheet?
    @State private var confirmRemoval: DockerContainer?
    @State private var confirmCompose: ComposeProject?
    @State private var resettingExample = false
    private var page: WorkspaceSection { destination.section }
    private var outputIsVisible: Bool { page != .files && model.host.connected && showsOutput && (page == .containers || liveProject || outputTab == .operations) }
    private var location: WorkspaceLocation { WorkspaceLocation(host: model.hostID, destination: destination) }

    private var windowTitle: String {
        if page == .files { return files.active?.name ?? page.title }
        return page.title
    }

    private var editorSubtitle: String {
        guard page == .files else { return model.isDemo ? L("Демо · ") + model.host.name : model.host.name }
        guard let file = files.active else { return "" }
        return file.project == nil ? file.folder : L("%@ · Демо", String(describing: file.folder))
    }

    private var searchingServer: Bool { searchScope == .server && hasQuery }

    private var hasQuery: Bool { !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var serverResults: [WorkspaceSearchHit] {
        let containerHits = model.host.containers
            .filter { matches($0.name, $0.image, $0.project ?? "", $0.state.title, $0.ports) }
            .map { WorkspaceSearchHit(target: .container($0.id), title: $0.name, section: .containers) }
        let resourceHits = [
            (WorkspaceSection.images, model.host.images), (.volumes, model.volumes), (.networks, model.networks)
        ].flatMap { section, items in
            items.filter { matches($0.name, $0.tag, $0.detail) }.map {
                WorkspaceSearchHit(target: .resource(section, $0.id), title: $0.name, section: section)
            }
        }
        let projectHits = model.projects.filter { matches($0) }.map {
            WorkspaceSearchHit(target: .project($0), title: $0, section: .compose($0))
        }
        return containerHits + resourceHits + projectHits
    }
    private var chosenContainer: DockerContainer? { containers.first { $0.id == selectedContainer } }
    private var resources: [DockerResource] {
        switch page {
        case .images: model.host.images
        case .volumes: model.volumes
        case .networks: model.networks
        default: []
        }
    }
    private var filteredResources: [DockerResource] {
        resources.filter { matches($0.name, $0.tag, $0.detail) }
    }
    private var containers: [DockerContainer] {
        model.host.containers.filter { inCurrentProject($0) && matches($0.name, $0.image, $0.project ?? "", $0.state.title, $0.ports) }
            .sorted(using: sortOrder)
    }
    private func inCurrentProject(_ item: DockerContainer) -> Bool {
        if case .compose(let project) = page { return item.project == project }
        return true
    }

    private var liveProject: Bool { ifCompose && !model.isDemo }

    private var groups: [String?] {
        let projects = model.projects.map { Optional($0) }
        return (projects + [nil]).filter { group in containers.contains { $0.project == group } }
    }

    private var windowLayout: some View {
        GeometryReader { window in
            NavigationSplitView {
                Group {
                    if page == .files {
                        DockerNavigator(files: files, back: goBack)
                    } else {
                        WorkspaceSidebar(model: model, selection: destination, navigate: navigate) { sheet = .server }
                    }
                }
                .navigationSplitViewColumnWidth(min: 186, ideal: 229, max: 285)
            } detail: {
                GeometryReader { detail in
                    workspace(width: detail.size.width)
                        .frame(width: detail.size.width, height: detail.size.height)
                        .simultaneousGesture(TapGesture().onEnded {
                            if showsSearch && !hasQuery { closeSearch() }
                        })
                }
                .navigationTitle(windowTitle)
                .navigationSubtitle(editorSubtitle)
                .toolbar { controls }
            }
            .navigationSplitViewStyle(.balanced)
            .frame(width: window.size.width, height: window.size.height)
        }
        .focusedSceneValue(\.dockerFiles, page == .files ? files : nil)
        .focusedSceneValue(\.workspaceCommands, WorkspaceCommands(
            layout: page == .containers && !searchingServer ? $layout : nil,
            search: openSearch, edit: { editFiles() }
        ))
        .onExitCommand { if showsSearch { closeSearch() } }
        .onAppear {
            selectFirstContainer(preferFailure: true)
            searchScope = defaultScope
        }
    }

    private var liveWorkspace: some View {
        windowLayout
        .task { await model.discover() }
        .task(id: scenePhase) {
            while scenePhase == .active && !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(8)) } catch { break }
                if page != .files && !model.isDemo {
                    if model.host.connected { await model.refresh() }
                    else { await model.discover(silently: true) }
                }
            }
        }
        .task(id: logTarget) {
            guard let id = logTarget else { return }
            while !Task.isCancelled {
                await model.updateLog(id: id)
                do { try await Task.sleep(for: .seconds(3)) } catch { break }
            }
        }
        .onChange(of: model.host.containers.map(\.id)) {
            if !model.host.containers.contains(where: { $0.id == selectedContainer }) { selectFirstContainer() }
        }
        .onChange(of: model.createdContainer) {
            guard let id = model.createdContainer, page == .containers else { return }
            selectedContainer = id
            revealOutput(.journal)
        }
        .onChange(of: model.hosts.map(\.id)) {
            let known = Set(model.hosts.map(\.id))
            backHistory.removeAll { !known.contains($0.host) }
            forwardHistory.removeAll { !known.contains($0.host) }
            if case .server(let id) = destination, !known.contains(id) { destination = .section(.containers) }
        }
        .onChange(of: model.isDemo) {
            if model.isDemo { files.loadExamples() }
            else if outputTab == .terminal { outputTab = .journal }
        }
    }

    var body: some View {
        liveWorkspace
        .alert(L("Ошибка Docker"), isPresented: Binding(
            get: { model.operationError != nil }, set: { if !$0 { model.operationError = nil } }
        )) {
            Button("OK") { model.operationError = nil }
        } message: { Text(model.operationError ?? "") }
        .onChange(of: showsSearch) {
            if showsSearch && !hasQuery { searchScope = defaultScope }
        }
        .onChange(of: search) {
            chosenHit = nil
            if !hasQuery { searchScope = defaultScope }
        }
        .onChange(of: defaultScope) { if !hasQuery { searchScope = defaultScope } }
        .sheet(item: $sheet, content: sheetContent)
        .alert(L("Удалить контейнер?"), isPresented: Binding(
            get: { confirmRemoval != nil }, set: { if !$0 { confirmRemoval = nil } }
        ), presenting: confirmRemoval) { item in
            Button(L("Отмена"), role: .cancel) {}
            Button(L("Удалить"), role: .destructive) {
                model.perform(.remove, id: item.id)
                selectFirstContainer()
            }
        } message: { item in
            Text(L("Контейнер «%@» будет удалён из «%@». Данные внутри контейнера будут потеряны.", String(describing: item.name), String(describing: model.host.name)))
        }
        .alert(L("Применить изменения Compose?"), isPresented: Binding(
            get: { confirmCompose != nil }, set: { if !$0 { confirmCompose = nil } }
        ), presenting: confirmCompose) { project in
            Button(L("Отмена"), role: .cancel) {}
            Button(L("Применить")) {
                model.apply(project)
                revealOutput(.operations)
            }
        } message: { project in
            Text(L("Будет смоделировано обновление «%@» по показанному плану. Локальные файлы из редактора не используются.", String(describing: project.rawValue)))
        }
    }

    private var logTarget: UUID? {
        guard scenePhase == .active, outputIsVisible, !hasQuery, outputTab == .journal,
              !model.isDemo, model.working == nil else { return nil }
        return chosenContainer?.id
    }

    private func workspace(width: CGFloat) -> some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                searchScopes
                Divider()
            }
            .frame(height: hasQuery ? 33 : 0, alignment: .bottom)
            .opacity(hasQuery ? 1 : 0)
            .clipped()
            .accessibilityHidden(!hasQuery)
            .allowsHitTesting(hasQuery)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.21), value: hasQuery)
            VSplitView {
                Group {
                    if page != .files && !model.host.connected {
                        connectionStatus
                    } else if searchingServer {
                        serverSearchResults
                    } else {
                        browser
                    }
                }
                    .frame(width: width)
                    .frame(minHeight: 230, idealHeight: 345, maxHeight: .infinity)
                    .layoutPriority(1)
                if outputIsVisible && !hasQuery {
                    OutputPane(
                        tab: $outputTab, selectedOperation: $selectedOperation,
                        container: chosenContainer, operations: model.host.operations, demo: model.isDemo,
                        close: { animate { showsOutput = false } }
                    )
                    .frame(width: width)
                    .frame(minHeight: 164, idealHeight: 230, maxHeight: .infinity)
                    .transition(.opacity)
                }
            }
            if page != .files && (!ifCompose || liveProject || searchingServer) {
                Divider()
                HStack {
                    if let operation = model.working {
                        ProgressView().controlSize(.small)
                        Text(operation)
                    } else if model.host.connected {
                        Text(summary)
                    } else {
                        Text(model.refreshing ? L("Подключение…") : L("Нет подключения"))
                    }
                    Spacer()
                    if page == .containers && layout == .icons && !searchingServer {
                        Slider(value: $iconSize, in: 32...72, step: 4)
                            .controlSize(.small)
                            .frame(width: 108)
                            .accessibilityLabel(L("Размер значков"))
                            .help(L("Размер значков"))
                    }
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 13)
                .frame(height: 27)
                .background(.bar)
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
    }

    @ViewBuilder private var connectionStatus: some View {
        if model.issue == nil {
            ProgressView(L("Подключение к Docker…")).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ContentUnavailableView {
                Label(L("Docker недоступен"), systemImage: "desktopcomputer.trianglebadge.exclamationmark")
            } description: {
                Text(L("Запустите Docker Desktop или Colima и выберите локальный контекст в боковом меню."))
                if let issue = model.issue {
                    DisclosureGroup(L("Подробности"), isExpanded: $showConnectionDetails) {
                        ScrollView {
                            Text(issue).font(.system(.caption, design: .monospaced))
                                .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: 75)
                    }
                    .frame(maxWidth: 420)
                }
            } actions: {
                Button(model.refreshing ? L("Подключение…") : L("Подключиться снова")) { Task { await model.discover() } }
                    .disabled(model.refreshing)
                    .buttonStyle(.borderedProminent)
                Button(L("Файлы Docker")) { editFiles() }
                if let demo = model.hosts.first(where: { $0.context == nil }) {
                    Button(L("Открыть демо")) { navigate(to: .server(demo.id)) }
                }
            }
        }
    }

    @ViewBuilder private var browser: some View {
        switch page {
        case .containers:
            HSplitView {
                containerBrowser.frame(minWidth: 350, maxWidth: .infinity)
                    .layoutPriority(1)
                if showsInspector {
                    Inspector(container: chosenContainer, editFiles: { editFiles(chosenContainer?.project) }, action: { action in
                        if let chosenContainer { perform(action, on: chosenContainer) }
                    })
                    .frame(minWidth: 190, idealWidth: 254, maxWidth: 320)
                    .transition(.opacity)
                }
            }
        case .images, .volumes, .networks:
            HSplitView {
                resourceTable.frame(minWidth: 370, maxWidth: .infinity)
                    .layoutPriority(1)
                if showsInspector {
                    ResourceInspector(resource: filteredResources.first { $0.id == selectedResource },
                                      section: page, usage: model.imageUsage, demo: model.isDemo)
                        .frame(minWidth: 190, idealWidth: 254, maxWidth: 320)
                        .transition(.opacity)
                }
            }
        case .files:
            DockerEditor(files: files, resetting: $resettingExample)
        case .compose(let name):
            if model.isDemo, let project = ComposeProject(rawValue: name) {
                ComposeView(project: project, document: files.composeFile(name),
                            applied: model.host.appliedProjects.contains(project), search: search,
                            editFiles: { editFiles(name) }) {
                    confirmCompose = project
                }
                .id(project)
            } else {
                VStack(spacing: 0) {
                    HStack {
                        Label(name, systemImage: "folder").lineLimit(1)
                        Spacer()
                        Button(L("Открыть Compose…"), systemImage: "doc.text") { editFiles(name) }
                    }
                    .padding(.horizontal, 12).frame(height: 40)
                    Divider()
                    containerBrowser
                }
            }
        }
    }

    private var containerBrowser: some View {
        Group {
            switch layout {
            case .icons:
                ContainerGrid(items: containers, selection: $selectedContainer,
                              open: { show(.journal, on: $0) }, menu: containerMenu)
            case .list:
                containersTable
            case .columns:
                ContainerColumns(items: containers, selection: $selectedContainer,
                                 open: { show(.journal, on: $0) }, menu: containerMenu)
            }
        }
        .overlay {
            if containers.isEmpty {
                ContentUnavailableView(hasQuery ? L("Контейнеры не найдены") : L("Контейнеров пока нет"),
                                       systemImage: "shippingbox")
                    .allowsHitTesting(false)
            }
        }
    }

    private var containersTable: some View {
        Table(of: DockerContainer.self, selection: $selectedContainer, sortOrder: $sortOrder) {
            TableColumn(L("Имя"), value: \.name) { item in
                Label(item.name, systemImage: "shippingbox.fill")
                    .labelStyle(ContainerLabelStyle())
                    .lineLimit(1)
                    .help(item.name)
            }
            .width(min: 141, ideal: 185)
            TableColumn(L("Образ"), value: \.image) { item in
                Text(item.image).foregroundStyle(.secondary).lineLimit(1)
                    .truncationMode(.middle).help(item.image)
            }
            .width(min: 95, ideal: 186)
            TableColumn(L("Статус"), value: \.state.title) { item in
                HStack(spacing: 5) {
                    Circle().fill(item.state.tone).frame(width: 6, height: 6)
                    Text(item.state.title).foregroundStyle(.secondary).lineLimit(1)
                }
                .help(item.state.title)
            }
            .width(min: 76, ideal: 100)
            TableColumn(L("Порты"), value: \.ports) { item in
                Text(item.ports).foregroundStyle(.secondary).lineLimit(1).help(item.ports)
            }
            .width(min: 70, ideal: 102)
        } rows: {
            if grouping {
                ForEach(groups, id: \.self) { group in
                    Section(group ?? L("Без проекта")) {
                        ForEach(containers.filter { $0.project == group }) { TableRow($0) }
                    }
                }
            } else {
                ForEach(containers) { TableRow($0) }
            }
        }
        .font(.system(size: 12))
        .tableStyle(.inset)
        .alternatingRowBackgrounds()
        .contextMenu(forSelectionType: DockerContainer.ID.self) { ids in
            if let item = containers.first(where: { ids.contains($0.id) }) { containerMenu(item) }
        } primaryAction: { ids in
            if let item = containers.first(where: { ids.contains($0.id) }) { show(.journal, on: item) }
        }
    }

    @ViewBuilder private func containerMenu(_ item: DockerContainer) -> some View {
        actionButton(item.state.isActive ? .stop : .start, item: item)
        actionButton(.restart, item: item)
        Divider()
        Button(L("Показать журнал"), systemImage: "text.alignleft") { show(.journal, on: item) }
        if model.isDemo { Button(L("Открыть терминал"), systemImage: "terminal") { show(.terminal, on: item) } }
        if let project = item.project {
            Button(L("Открыть файлы проекта"), systemImage: "doc.text") { editFiles(project) }
        }
        Button(L("Скопировать идентификатор"), systemImage: "document.on.document") {
            copyText(item.engineID ?? item.id.uuidString.lowercased())
        }
        Divider()
        actionButton(.remove, item: item)
    }

    private var resourceTable: some View {
        Table(filteredResources, selection: $selectedResource) {
            TableColumn(page == .images ? L("Репозиторий") : L("Имя")) { item in
                Label(item.name, systemImage: page.icon)
                    .lineLimit(1)
                    .help(item.name)
            }
            .width(min: 140, ideal: 224)
            TableColumn(page == .images ? L("Тег") : L("Драйвер"), value: \.tag)
                .width(min: 70, ideal: 100)
            TableColumn(page == .networks ? (model.isDemo ? L("Подсеть") : "ID") : L("Размер"), value: \.size)
                .width(min: 67, ideal: 105)
            TableColumn(page == .images ? L("Использование") : (model.isDemo ? L("Назначение") : L("Область"))) { item in
                Text(page == .images ? model.imageUsage(item) : item.detail)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .width(min: 102, ideal: 132)
        }
        .tableStyle(.inset)
        .alternatingRowBackgrounds()
        .overlay {
            if filteredResources.isEmpty {
                ContentUnavailableView(search.isEmpty ? L("Здесь пока пусто") : L("Ничего не найдено"), systemImage: page.icon)
                    .allowsHitTesting(false)
            }
        }
    }

    @ToolbarContentBuilder private var controls: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button(L("Назад"), systemImage: "chevron.left") { goBack() }
                .keyboardShortcut("[", modifiers: .command)
                .disabled(backHistory.isEmpty)
                .help(L("Назад"))
            Button(L("Вперёд"), systemImage: "chevron.right") { goForward() }
                .keyboardShortcut("]", modifiers: .command)
                .disabled(forwardHistory.isEmpty)
                .help(L("Вперёд"))
        }
        if page == .files {
            DockerTools(files: files, resetting: $resettingExample)
        } else {
            browserControls
        }
    }

    @ToolbarContentBuilder private var browserControls: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            if page == .containers && !searchingServer {
                Menu {
                    Picker(L("Вид"), selection: $layout) {
                        ForEach(ContainerLayout.allCases) { mode in
                            Label(mode.title, systemImage: mode.icon)
                                .tag(mode)
                        }
                    }
                    .pickerStyle(.inline)
                    Divider()
                    Toggle(L("Группировать по проектам"), isOn: $grouping)
                        .disabled(layout != .list)
                } label: {
                    Label(layout.title, systemImage: layout.icon)
                }
                .help(L("Вид контейнеров"))
            }
            if !model.isDemo {
                Button(L("Обновить"), systemImage: "arrow.clockwise") { Task { await model.discover() } }
                    .keyboardShortcut("r")
                    .help(L("Обновить контексты и ресурсы (⌘R)"))
                    .disabled(model.refreshing || model.working != nil)
            }
            Menu(L("Добавить"), systemImage: "plus") {
                Button(L("Создать контейнер…"), systemImage: "shippingbox") { sheet = .container }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                    .disabled(!model.host.connected || model.working != nil)
                Button(L("Загрузить образ…"), systemImage: "arrow.down.to.line") { sheet = .image }
                    .disabled(!model.host.connected || model.working != nil)
                Divider()
                Button(L("Добавить демо-сервер…"), systemImage: "server.rack") { sheet = .server }
            }
            .help(L("Добавить"))
            Menu(L("Действия"), systemImage: "ellipsis.circle") {
                Button(outputIsVisible && !hasQuery ? L("Скрыть нижнюю панель") : L("Показать нижнюю панель"),
                       systemImage: "rectangle.bottomthird.inset.filled", action: toggleOutput)
                .keyboardShortcut("j", modifiers: .command)
                Button(showsInspector ? L("Скрыть инспектор") : L("Показать инспектор"), systemImage: "sidebar.right") {
                    animate { showsInspector.toggle() }
                }
                .disabled(ifCompose || searchingServer)
                .keyboardShortcut("i", modifiers: [.command, .option])
                Divider()
                SettingsLink { Label(L("Настройки…"), systemImage: "gearshape") }
            }
            .help(L("Действия"))
        }
        ToolbarItem(placement: .primaryAction) {
            ToolbarSearchField(text: $search, expanded: $showsSearch,
                               focusRequest: searchFocusRequest, open: openSearch, close: closeSearch)
        }
        .sharedBackgroundVisibility(.hidden)
    }

    private var searchScopes: some View {
        HStack(spacing: 10) {
            Text(L("Поиск:")).fontWeight(.medium).foregroundStyle(.secondary)
            scopeButton("«\(page.title)»", scope: .section)
            scopeButton(L("Весь сервер"), scope: .server)
            Spacer()
        }
        .font(.callout)
        .padding(.horizontal, 10)
        .frame(height: 32)
        .background(.bar)
    }

    private func scopeButton(_ title: String, scope: SearchScope) -> some View {
        Button {
            searchScope = scope
            chosenHit = nil
        } label: {
            Text(title)
                .fontWeight(searchScope == scope ? .semibold : .regular)
                .foregroundStyle(searchScope == scope ? Color.primary : Color.secondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(searchScope == scope ? Color.primary.opacity(0.085) : .clear,
                            in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(searchScope == scope ? .isSelected : [])
    }

    private var serverSearchResults: some View {
        Table(serverResults, selection: $chosenHit) {
            TableColumn(L("Имя")) { item in
                Label(item.title, systemImage: item.section.icon)
            }
            .width(min: 140, ideal: 320)
            TableColumn(L("Раздел")) { item in
                if case .project = item.target {
                    Text(L("Проекты Compose"))
                } else {
                    Text(item.section.title)
                }
            }
            .width(min: 115, ideal: 170)
        }
        .tableStyle(.inset)
        .alternatingRowBackgrounds()
        .contextMenu(forSelectionType: WorkspaceSearchHit.ID.self) { hits in
            if let hit = serverResults.first(where: { hits.contains($0.id) }) {
                Button(L("Открыть"), systemImage: "arrow.right") { openHit(hit) }
            }
        } primaryAction: { hits in
            if let hit = serverResults.first(where: { hits.contains($0.id) }) { openHit(hit) }
        }
        .overlay {
            if serverResults.isEmpty {
                ContentUnavailableView(L("Ничего не найдено"), systemImage: "magnifyingglass")
                    .allowsHitTesting(false)
            }
        }
    }

    private func openHit(_ hit: WorkspaceSearchHit) {
        navigate(to: .section(hit.section))
        closeSearch()
        switch hit.target {
        case .container(let id): selectedContainer = id
        case .resource(_, let id): selectedResource = id
        case .project: break
        }
    }

    private func openSearch() {
        searchFocusRequest += 1
        showsSearch = true
    }

    private func closeSearch() {
        showsSearch = false
        search = ""
        searchScope = defaultScope
        chosenHit = nil
    }

    private var ifCompose: Bool {
        if case .compose = page { return true }
        return false
    }

    private var summary: String {
        if searchingServer { return L("Найдено: %@", String(describing: serverResults.count)) }
        let count = page == .containers ? containers.count : filteredResources.count
        let hasSelection = page == .containers ? chosenContainer != nil : filteredResources.contains { $0.id == selectedResource }
        return hasSelection ? L("Выбран 1 из %@", String(describing: count)) : L("Объектов: %@", String(describing: count))
    }

    private func navigate(to next: SidebarDestination) {
        let nextHost: DockerHost.ID
        if case .server(let id) = next {
            nextHost = id
        } else {
            nextHost = model.hostID
        }
        guard nextHost == model.hostID || model.working == nil else { return }
        let target = WorkspaceLocation(host: nextHost, destination: next)
        guard target != location else {
            if showsSearch { closeSearch() }
            return
        }
        backHistory.append(location)
        forwardHistory.removeAll()
        restore(target)
    }

    private func goBack() {
        guard let previous = backHistory.last, previous.host == model.hostID || model.working == nil else { return }
        backHistory.removeLast()
        forwardHistory.append(location)
        restore(previous)
    }

    private func goForward() {
        guard let next = forwardHistory.last, next.host == model.hostID || model.working == nil else { return }
        forwardHistory.removeLast()
        backHistory.append(location)
        restore(next)
    }

    private func restore(_ target: WorkspaceLocation) {
        let changedHost = target.host != model.hostID
        if changedHost {
            guard model.working == nil, model.hosts.contains(where: { $0.id == target.host }) else { return }
            model.connect(to: target.host)
        }
        destination = target.destination
        closeSearch()
        selectedResource = nil
        if changedHost {
            showConnectionDetails = false
            selectedOperation = nil
            selectFirstContainer(preferFailure: true)
        }
    }

    private var contextTitle: String {
        model.isDemo ? L("Демо · ") + model.host.name : model.host.name
    }

    @ViewBuilder private func sheetContent(_ item: WorkspaceSheet) -> some View {
        switch item {
        case .server:
            ServerSheet { name, host, user in
                let id = model.addHost(name: name, address: host, user: user)
                navigate(to: .server(id))
            }
        case .container:
            ContainerSheet(hostName: contextTitle, existingNames: Set(model.host.containers.map(\.name))) { container, port, network, restart in
                if !model.isDemo {
                    model.run(container, port: port, network: network, restart: restart)
                    navigate(to: .section(.containers))
                    revealOutput(.operations)
                    return
                }
                let id = model.create(container)
                navigate(to: .section(.containers))
                search = ""
                selectedContainer = id
                revealOutput(.journal)
            }
        case .image:
            ImageSheet(hostName: contextTitle) { reference in
                model.pullImage(reference)
                revealOutput(.operations)
            }
        }
    }

    private func actionButton(_ action: ContainerAction, item: DockerContainer) -> some View {
        Button(action == .remove ? L("Удалить…") : L(action.rawValue), systemImage: action.symbol,
               role: action == .remove ? .destructive : nil) {
            perform(action, on: item)
        }
        .disabled(model.working != nil || (!model.isDemo && action == .remove && item.state.isActive))
    }

    private func perform(_ action: ContainerAction, on item: DockerContainer) {
        if action == .remove {
            confirmRemoval = item
        } else {
            model.perform(action, id: item.id)
            show(.journal, on: item)
        }
    }

    private func show(_ tab: OutputTab, on item: DockerContainer) {
        selectedContainer = item.id
        revealOutput(tab)
    }

    private func toggleOutput() {
        if outputIsVisible && !hasQuery {
            animate { showsOutput = false }
        } else {
            revealOutput(page == .containers || liveProject ? outputTab : .operations)
        }
    }

    private func revealOutput(_ tab: OutputTab) {
        if showsSearch { closeSearch() }
        if tab == .operations { selectedOperation = model.host.operations.first?.id }
        animate {
            outputTab = tab
            showsOutput = true
        }
    }

    private func selectFirstContainer(preferFailure: Bool = false) {
        let failed = preferFailure ? model.host.containers.first(where: { $0.state.isFailure }) : nil
        selectedContainer = (failed ?? model.host.containers.first)?.id
    }

    private func matches(_ values: String...) -> Bool {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty || values.contains { $0.localizedStandardContains(query) }
    }

    private func animate(_ update: () -> Void) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18), update)
    }
}

extension ContainerState {
    var tone: Color {
        switch self {
        case .running: .green
        case .paused, .restarting: .orange
        case .stopped, .exited(0): .secondary
        case .exited: .red
        }
    }
}

struct StatusLabel: View {
    let title: String
    let tone: Color

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(tone).frame(width: 6, height: 6).accessibilityHidden(true)
            Text(title)
        }
        .font(.caption)
        .foregroundStyle(tone == .red ? Color.red : Color.secondary)
    }
}

func copyText(_ value: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(value, forType: .string)
}

#Preview {
    ContentView(files: DockerFiles())
        .frame(width: 1152, height: 690)
}
