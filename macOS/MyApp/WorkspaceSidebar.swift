import SwiftUI

enum SidebarDestination: Hashable {
    case section(WorkspaceSection)
    case server(DockerHost.ID)

    var section: WorkspaceSection {
        if case .section(let section) = self { return section }
        return .containers
    }
}

struct WorkspaceSidebar: View {
    let model: WorkspaceModel
    let selection: SidebarDestination
    let navigate: (SidebarDestination) -> Void
    let addServer: () -> Void
    @State private var serversExpanded = true
    @State private var dockerExpanded = true
    @State private var composeExpanded = true
    @FocusState private var focused: Bool

    private let sections: [WorkspaceSection] = [.containers, .images, .volumes, .networks, .files]

    private var visibleRows: [SidebarDestination] {
        var items: [SidebarDestination] = []
        if serversExpanded { items += model.hosts.map { .server($0.id) } }
        if dockerExpanded { items += sections.map { .section($0) } }
        if composeExpanded { items += model.projects.map { .section(.compose($0)) } }
        return items
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    SidebarHeader(L("Контексты"), expanded: $serversExpanded)
                    if serversExpanded {
                        ForEach(model.hosts) { host in
                            row(host.context == nil ? L("Демо · ") + host.name : host.name,
                                host.context == nil ? "play.rectangle" : "desktopcomputer", .server(host.id))
                                .disabled(model.working != nil)
                                .help(host.address)
                        }
                    }
                    SidebarHeader("Docker", expanded: $dockerExpanded).padding(.top, 15)
                    if dockerExpanded {
                        ForEach(sections, id: \.self) { item in
                            row(item.title, item.icon, .section(item))
                                .help(item == .files ? L("Файлы Docker (⇧⌘E)") : item.title)
                        }
                    }
                    if !model.projects.isEmpty {
                        SidebarHeader(L("Проекты Compose"), expanded: $composeExpanded).padding(.top, 15)
                        if composeExpanded {
                            ForEach(model.projects, id: \.self) { project in
                                row(project, "folder", .section(.compose(project)))
                            }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 16)
            }
            .focusable()
            .focusEffectDisabled()
            .focused($focused)
            .onKeyPress(keys: [.upArrow, .downArrow]) { key in
                let rows = visibleRows
                guard !rows.isEmpty else { return .ignored }
                let step = key.key == .upArrow ? -1 : 1
                let current = rows.firstIndex(of: selection) ?? (step > 0 ? -1 : rows.count)
                let next = rows[min(rows.count - 1, max(0, current + step))]
                navigate(next)
                proxy.scrollTo(next)
                return .handled
            }
            .onChange(of: selection) { proxy.scrollTo(selection) }
            .contextMenu { addServerButton }
        }
    }

    private func row(_ title: String, _ icon: String, _ item: SidebarDestination) -> some View {
        let selected = selection == item
        return Button {
            focused = true
            navigate(item)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 15))
                    .frame(width: 18)
                Text(title).lineLimit(1)
                Spacer(minLength: 2)
                if item == .server(model.hostID) {
                    Image(systemName: "checkmark").font(.caption.weight(.medium))
                        .accessibilityLabel(L("Текущий сервер"))
                }
            }
            .font(.system(size: 13, weight: selected ? .medium : .regular))
            .foregroundStyle(selected ? Color(nsColor: .controlAccentColor) : .primary)
            .padding(.horizontal, 10)
            .frame(height: 32)
            .contentShape(Rectangle())
        }
        .buttonStyle(SidebarRowStyle(selected: selected))
        .id(item)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .contextMenu {
            Button(L("Открыть"), systemImage: "arrow.right") { navigate(item) }
            switch item {
            case .server(let id):
                if let host = model.hosts.first(where: { $0.id == id }) {
                    Button(host.context == nil ? L("Скопировать адрес") : L("Скопировать имя контекста"),
                           systemImage: "document.on.document") { copyText(host.context ?? host.address) }
                }
            case .section(.compose(let project)):
                if let path = model.composePath(project) {
                    Button(L("Скопировать путь"), systemImage: "document.on.document") { copyText(path) }
                }
            case .section: EmptyView()
            }
            Divider()
            addServerButton
        }
    }

    private var addServerButton: some View {
        Button(L("Добавить демо-сервер…"), systemImage: "plus", action: addServer)
    }
}

private struct SidebarRowStyle: ButtonStyle {
    let selected: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Color.primary.opacity(selected ? 0.075 : configuration.isPressed ? 0.045 : 0),
                        in: RoundedRectangle(cornerRadius: 8))
            .transaction { $0.animation = nil }
    }
}

private struct SidebarHeader: View {
    let title: String
    @Binding var expanded: Bool
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(_ title: String, expanded: Binding<Bool>) {
        self.title = title
        _expanded = expanded
    }

    var body: some View {
        Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) { expanded.toggle() }
        } label: {
            HStack {
                Text(title).lineLimit(1)
                Spacer()
                Image(systemName: "chevron.right")
                    .rotationEffect(.degrees(expanded ? 90 : 0))
                    .opacity(hovered || !expanded ? 1 : 0)
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 7)
            .frame(height: 23)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityValue(expanded ? L("Развёрнуто") : L("Свёрнуто"))
    }
}
