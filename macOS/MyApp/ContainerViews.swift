import SwiftUI

struct ContainerGrid<MenuContent: View>: View {
    let items: [DockerContainer]
    @Binding var selection: DockerContainer.ID?
    let open: (DockerContainer) -> Void
    @ViewBuilder let menu: (DockerContainer) -> MenuContent
    @AppStorage("iconSize") private var iconSize = 48.0
    @AppStorage("showIconStatus") private var showStatus = true
    @FocusState private var focused: Bool

    var body: some View {
        GeometryReader { bounds in
            let count = max(1, Int((bounds.size.width - 24) / max(114, iconSize + 66)))
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: count),
                              alignment: .center, spacing: 16) {
                        ForEach(items) { item in
                            icon(item)
                                .id(item.id)
                                .onTapGesture(count: 2) { open(item) }
                                .simultaneousGesture(TapGesture().onEnded {
                                    focused = true
                                    selection = item.id
                                })
                                .contextMenu { menu(item) }
                                .accessibilityElement(children: .combine)
                                .accessibilityAddTraits(selection == item.id ? .isSelected : [])
                                .accessibilityAction { open(item) }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 14)
                    .frame(minHeight: bounds.size.height, alignment: .top)
                    .background(Color.clear.contentShape(Rectangle()).onTapGesture {
                        focused = true
                        selection = nil
                    })
                }
                .focusable()
                .focusEffectDisabled()
                .focused($focused)
                .onKeyPress(.return) {
                    guard let item = items.first(where: { $0.id == selection }) else { return .ignored }
                    open(item)
                    return .handled
                }
                .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { key in
                    guard !items.isEmpty else { return .ignored }
                    let delta = switch key.key {
                    case .leftArrow: -1
                    case .rightArrow: 1
                    case .upArrow: -count
                    default: count
                    }
                    let current = items.firstIndex { $0.id == selection }
                    let next = current.map { min(items.count - 1, max(0, $0 + delta)) } ?? 0
                    selection = items[next].id
                    proxy.scrollTo(items[next].id)
                    return .handled
                }
                .onAppear { if let selection { proxy.scrollTo(selection) } }
                .onChange(of: selection) { if let selection { proxy.scrollTo(selection) } }
            }
        }
    }

    private func icon(_ item: DockerContainer) -> some View {
        let selected = item.id == selection
        let active = selected && focused
        return VStack(spacing: 2) {
            Image(systemName: "shippingbox.fill")
                .resizable().scaledToFit()
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(Color(nsColor: .controlAccentColor))
                .frame(width: iconSize, height: iconSize)
                .padding(8)
                .background(.primary.opacity(selected ? 0.09 : 0), in: RoundedRectangle(cornerRadius: 8))
                .accessibilityHidden(true)
            Text(item.name)
                .font(.system(size: 12, weight: selected ? .medium : .regular))
                .lineLimit(2).truncationMode(.middle).multilineTextAlignment(.center)
                .foregroundStyle(active ? Color(nsColor: .alternateSelectedControlTextColor) : .primary)
                .padding(.horizontal, 4).padding(.vertical, 1)
                .background(active ? Color(nsColor: .selectedContentBackgroundColor) :
                                Color.primary.opacity(selected ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 5))
            if showStatus {
                StatusLabel(title: item.state.title, tone: item.state.tone)
            }
        }
        .padding(.horizontal, 3)
        .contentShape(Rectangle())
        .help("\(item.name) · \(item.image) · \(item.state.title)")
    }
}

struct ContainerColumns<MenuContent: View>: View {
    let items: [DockerContainer]
    @Binding var selection: DockerContainer.ID?
    let open: (DockerContainer) -> Void
    @ViewBuilder let menu: (DockerContainer) -> MenuContent
    @State private var group: String?

    private func project(_ item: DockerContainer) -> String { item.project ?? L("Без проекта") }
    private var projects: [String] { Set(items.map(project)).sorted() }
    private var visible: [DockerContainer] { items.filter { project($0) == group } }

    var body: some View {
        HSplitView {
            List(projects, id: \.self, selection: Binding(get: { group }, set: { next in
                guard let next, next != group else { return }
                group = next
                selection = items.first { project($0) == next }?.id
            })) { name in
                HStack {
                    Label(name, systemImage: "folder.fill").lineLimit(1)
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
                }
                .listRowSeparator(.hidden)
            }
            .listStyle(.inset)
            .frame(minWidth: 132, idealWidth: 180, maxWidth: 224)
            List(visible, selection: $selection) { item in
                HStack {
                    Label(item.name, systemImage: "shippingbox").lineLimit(1)
                    Spacer()
                    Circle().fill(item.state.tone).frame(width: 7, height: 7)
                        .accessibilityLabel(item.state.title)
                }
                .listRowSeparator(.hidden)
                .help("\(item.name) · \(item.state.title)")
            }
            .listStyle(.inset)
            .frame(minWidth: 165, maxWidth: .infinity)
            .contextMenu(forSelectionType: DockerContainer.ID.self) { ids in
                if let item = visible.first(where: { ids.contains($0.id) }) { menu(item) }
            } primaryAction: { ids in
                if let item = visible.first(where: { ids.contains($0.id) }) { open(item) }
            }
        }
        .onChange(of: selection, initial: true) { syncGroup() }
        .onChange(of: projects) { syncGroup() }
    }

    private func syncGroup() {
        if let selected = items.first(where: { $0.id == selection }) {
            group = project(selected)
        } else if !projects.contains(where: { $0 == group }) {
            group = projects.first
        }
    }
}

struct ContainerLabelStyle: LabelStyle {
    @Environment(\.backgroundProminence) private var prominence

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon.symbolRenderingMode(.hierarchical)
                .foregroundStyle(prominence == .increased ? Color.primary : Color(nsColor: .controlAccentColor))
            configuration.title
        }
    }
}
