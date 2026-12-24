import SwiftUI

enum ContainerLayout: String, CaseIterable, Identifiable {
    case icons, list, columns
    var id: Self { self }
    var title: String {
        switch self {
        case .icons: "Значки"
        case .list: "Список"
        case .columns: "Колонки"
        }
    }
    var icon: String {
        switch self {
        case .icons: "square.grid.2x2"
        case .list: "list.bullet"
        case .columns: "rectangle.split.3x1"
        }
    }
    var shortcut: KeyEquivalent {
        switch self {
        case .icons: "1"
        case .list: "2"
        case .columns: "3"
        }
    }
}

enum SearchScope: String { case section, server }

enum WorkspaceAppearance: String, CaseIterable {
    case system = "Системное"
    case light = "Светлое"
    case dark = "Тёмное"

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

struct WorkspaceSettings: View {
    @AppStorage("appearance") private var appearance = WorkspaceAppearance.system
    @AppStorage("containerLayout") private var layout = ContainerLayout.list
    @AppStorage("groupByProject") private var grouping = false
    @AppStorage("iconSize") private var iconSize = 48.0
    @AppStorage("showIconStatus") private var showStatus = true
    @AppStorage("showsInspector") private var inspector = true
    @AppStorage("showsOutput") private var output = true
    @AppStorage("defaultSearchScope") private var scope = SearchScope.section

    var body: some View {
        TabView {
            Tab("Основные", systemImage: "gearshape") {
                Form {
                    Picker("Оформление", selection: $appearance) {
                        ForEach(WorkspaceAppearance.allCases, id: \.self) { option in
                            Text(option.rawValue).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    Picker("Искать по умолчанию", selection: $scope) {
                        Text("В текущем разделе").tag(SearchScope.section)
                        Text("На всём сервере").tag(SearchScope.server)
                    }
                    Section("Панели") {
                        Toggle("Показывать инспектор", isOn: $inspector)
                        Toggle("Показывать нижнюю панель", isOn: $output)
                    }
                    Text("Контексты Docker управляют локальными контейнерами. В «Демо» изменения действуют до выхода.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                .formStyle(.grouped)
            }
            Tab("Контейнеры", systemImage: "shippingbox") {
                Form {
                    Picker("Вид", selection: $layout) {
                        ForEach(ContainerLayout.allCases) { mode in
                            Label(mode.title, systemImage: mode.icon).tag(mode)
                        }
                    }
                    Toggle("Группировать список по проектам", isOn: $grouping)
                    Section("Значки") {
                        Slider(value: $iconSize, in: 32...72, step: 4) {
                            Text("Размер")
                        } minimumValueLabel: {
                            Image(systemName: "square.grid.2x2").imageScale(.small)
                        } maximumValueLabel: {
                            Image(systemName: "square.grid.2x2").imageScale(.large)
                        }
                        Toggle("Показывать статус под именем", isOn: $showStatus)
                    }
                }
                .formStyle(.grouped)
            }
        }
        .frame(width: 480, height: 323)
    }
}
