import SwiftUI

enum ContainerLayout: String, CaseIterable, Identifiable {
    case icons, list, columns
    var id: Self { self }
    var title: String {
        switch self {
        case .icons: L("Значки")
        case .list: L("Список")
        case .columns: L("Колонки")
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

    // Keep the override in this app’s domain so system menus follow it too.
    @State private var language = (UserDefaults.standard.persistentDomain(
        forName: Bundle.main.bundleIdentifier ?? ""
    )?["AppleLanguages"] as? [String])?.first ?? ""

    var body: some View {
        TabView {
            Tab(L("Основные"), systemImage: "gearshape") {
                Form {
                    Picker(L("Язык"), selection: $language) {
                        Text(L("Как в macOS")).tag("")
                        Text("English").tag("en")
                        Text("Русский").tag("ru")
                    }
                    .onChange(of: language) { _, value in
                        if value.isEmpty {
                            UserDefaults.standard.removeObject(forKey: "AppleLanguages")
                        } else {
                            UserDefaults.standard.set([value], forKey: "AppleLanguages")
                        }
                    }
                    Text(L("Новый язык появится после перезапуска DockerUI."))
                        .font(.callout).foregroundStyle(.secondary)
                    Picker(L("Оформление"), selection: $appearance) {
                        ForEach(WorkspaceAppearance.allCases, id: \.self) { option in
                            Text(L(option.rawValue)).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    Picker(L("Искать по умолчанию"), selection: $scope) {
                        Text(L("В текущем разделе")).tag(SearchScope.section)
                        Text(L("На всём сервере")).tag(SearchScope.server)
                    }
                    Section(L("Панели")) {
                        Toggle(L("Показывать инспектор"), isOn: $inspector)
                        Toggle(L("Показывать нижнюю панель"), isOn: $output)
                    }
                    Text(L("Контексты Docker управляют локальными контейнерами. В «Демо» изменения действуют до выхода."))
                        .font(.callout).foregroundStyle(.secondary)
                }
                .formStyle(.grouped)
            }
            Tab(L("Контейнеры"), systemImage: "shippingbox") {
                Form {
                    Picker(L("Вид"), selection: $layout) {
                        ForEach(ContainerLayout.allCases) { mode in
                            Label(mode.title, systemImage: mode.icon).tag(mode)
                        }
                    }
                    Toggle(L("Группировать список по проектам"), isOn: $grouping)
                    Section(L("Значки")) {
                        Slider(value: $iconSize, in: 32...72, step: 4) {
                            Text(L("Размер"))
                        } minimumValueLabel: {
                            Image(systemName: "square.grid.2x2").imageScale(.small)
                        } maximumValueLabel: {
                            Image(systemName: "square.grid.2x2").imageScale(.large)
                        }
                        Toggle(L("Показывать статус под именем"), isOn: $showStatus)
                    }
                }
                .formStyle(.grouped)
            }
        }
        .frame(width: 500, height: 410)
    }
}
