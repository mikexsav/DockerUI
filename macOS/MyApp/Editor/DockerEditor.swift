import SwiftUI

struct DockerEditor: View {
    @Bindable var files: DockerFiles
    @AppStorage("editorQuickHelp") private var showHelp = true
    @State private var closing: DockerFile?
    @Binding var resetting: Bool

    var body: some View {
        VStack(spacing: 0) {
            if let file = files.active {
                tabStrip
                Divider()
                jumpBar(file)
                Divider()
                HStack(spacing: 0) {
                    Group {
                        if files.comparing {
                            ChangePreview(before: file.saved, after: file.text)
                        } else {
                            SourceEditor(file: file)
                                .id(file.id)
                                .onAppear { DispatchQueue.main.async { file.editor.focus() } }
                        }
                    }
                    .frame(minWidth: 325, maxWidth: .infinity, maxHeight: .infinity)
                    .layoutPriority(1)
                    if showHelp {
                        Divider()
                        quickHelp(file)
                            .frame(width: 203)
                            .transition(.opacity)
                    }
                }
                Divider()
                status(file)
            } else {
                ContentUnavailableView {
                    Label(L("Файлы Docker"), systemImage: "doc.text")
                } actions: {
                    HStack {
                        Button(L("Открыть с Mac…"), action: files.open)
                            .buttonStyle(.borderedProminent)
                        Menu(L("Создать")) { NewFileMenu(files: files) }.fixedSize()
                    }
                }
            }
        }
        .alert(L("Сохранить изменения в «%@»?", closing?.name ?? ""), isPresented: Binding(
            get: { closing != nil }, set: { if !$0 { closing = nil } }
        ), presenting: closing) { file in
            Button(L("Сохранить")) {
                files.save(file)
                if !file.isDirty { files.close(file) }
            }
            Button(L("Не сохранять"), role: .destructive) {
                files.close(file, discardingChanges: true)
            }
            Button(L("Отмена"), role: .cancel) {}
        }
        .alert(L("Вернуть исходный пример?"), isPresented: $resetting) {
            Button(L("Вернуть")) {
                if let file = files.active {
                    files.comparing = false
                    file.editor.restore(file.original)
                }
            }
            Button(L("Отмена"), role: .cancel) {}
        } message: { Text(L("Чтобы записать исходную версию на диск, сохраните файл.")) }
        .alert(L("Файлы Docker"), isPresented: Binding(get: { files.error != nil }, set: { if !$0 { files.error = nil } })) {
            Button(L("ОК")) { files.error = nil }
        } message: { Text(files.error ?? "") }
    }

    private var dirtyMark: some View {
        Circle().fill(.secondary).frame(width: 7, height: 7).accessibilityLabel(L("Есть изменения"))
    }

    private var tabStrip: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 3) {
                    ForEach(files.tabs) { file in
                        let active = files.active?.id == file.id
                        HStack(spacing: 6) {
                            Button {
                                if file.isDirty { closing = file } else { files.close(file) }
                            } label: {
                                Image(systemName: "xmark").font(.system(size: 9, weight: .medium))
                                    .frame(width: 16, height: 20).contentShape(Rectangle())
                            }
                            .help(L("Закрыть вкладку"))
                            Button {
                                files.select(file)
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: file.format.symbol)
                                        .foregroundStyle(file.format == .docker ? Color.orange : .accentColor)
                                    Text(file.name).lineLimit(1).truncationMode(.middle)
                                    if file.project != nil || files.tabs.filter({ $0.name == file.name }).count > 1 {
                                        Text(file.project == nil ? file.folder : L("%@ · Демо", String(describing: file.folder)))
                                            .foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    if file.isDirty { dirtyMark }
                                }
                                .frame(maxWidth: 240, alignment: .leading)
                                .fixedSize(horizontal: true, vertical: false)
                                .frame(height: 25).contentShape(Rectangle())
                            }
                            .accessibilityAddTraits(active ? .isSelected : [])
                        }
                        .font(.callout)
                        .foregroundStyle(active ? .primary : .secondary)
                        .buttonStyle(.plain)
                        .padding(.leading, 4).padding(.trailing, 12)
                        .background(active ? Color(nsColor: .textBackgroundColor) : .clear, in: RoundedRectangle(cornerRadius: 7))
                        .id(file.id)
                    }
                }.padding(.horizontal, 6)
            }
            .scrollIndicators(.hidden)
            .frame(height: 33)
            .background(Color.primary.opacity(0.065))
            .onChange(of: files.active?.id, initial: true) {
                if let id = files.active?.id { proxy.scrollTo(id) }
            }
        }
    }

    private func jumpBar(_ file: DockerFile) -> some View {
        HStack(spacing: 7) {
            Image(systemName: "folder.fill").foregroundStyle(Color.accentColor)
            Text(file.folder)
            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
            Text(file.name).lineLimit(1).truncationMode(.middle)
            if file.format == .compose || file.format == .docker {
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                Menu(file.format == .compose ? L("Сервисы") : L("Инструкции")) {
                    ForEach(symbols(file), id: \.offset) { entry in
                        Button(entry.title) { file.editor.jump(to: entry.offset) }
                    }
                }
                .menuStyle(.borderlessButton).fixedSize()
                .disabled(files.comparing)
            }
            Spacer()
            if file.isDirty { Text(L("Изменено")).foregroundStyle(.secondary) }
        }
        .font(.callout).lineLimit(1).padding(.horizontal, 12).frame(height: 29)
    }

    private struct Symbol {
        let title: String
        let offset: Int
    }

    private func symbols(_ file: DockerFile) -> [Symbol] {
        var items: [Symbol] = []
        var position = 0
        for (i, line) in file.text.components(separatedBy: "\n").enumerated() {
            defer { position += line.utf16.count + 1 }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            if file.format == .compose && (!trimmed.hasSuffix(":") || line.hasPrefix("   ")) { continue }
            items.append(Symbol(title: "\(i + 1)   \(trimmed.prefix(65))", offset: position))
            if items.count == 100 { break }
        }
        return items
    }

    private func status(_ file: DockerFile) -> some View {
        HStack(spacing: 14) {
            Text(file.project == nil ? (file.url == nil ? L("Новый файл") : L("На Mac")) : L("Демо"))
            Spacer()
            Text("UTF-8")
            Text(L("Строка %@   Столбец %@", String(describing: file.line), String(describing: file.column))).monospacedDigit()
        }
        .font(.caption).foregroundStyle(.secondary)
        .padding(.horizontal, 13).frame(height: 26).background(.bar)
    }

    private func quickHelp(_ file: DockerFile) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Label(L("Быстрая справка"), systemImage: "questionmark.circle").font(.headline)
                Text(file.format.purpose).foregroundStyle(.secondary)
                if let (title, message) = file.format.hint(for: file.currentLine) {
                    Divider()
                    Text(title).font(.system(.body, design: .monospaced).weight(.semibold))
                    Text(message)
                }
            }
            .font(.callout)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .textSelection(.enabled)
        }
        .background(Color(nsColor: .controlBackgroundColor))
    }

}

struct DockerTools: ToolbarContent {
    let files: DockerFiles
    @Binding var resetting: Bool
    @AppStorage("editorQuickHelp") private var showHelp = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button(L("Открыть…"), systemImage: "folder", action: files.open).help(L("Открыть с Mac (⌘O)"))
            Button(L("Сохранить"), systemImage: "square.and.arrow.down") {
                if let file = files.active { files.save(file) }
            }
            .disabled(files.active?.isDirty != true)
            .help(L("Сохранить (⌘S)"))
            Button(L("Изменения"), systemImage: files.comparing ? "chevron.left.forwardslash.chevron.right" : "arrow.left.arrow.right.square") {
                files.comparing.toggle()
            }
            .disabled(files.active == nil)
            .help(files.comparing ? L("Вернуться в редактор") : L("Сравнить с сохранённой версией"))
            .accessibilityLabel(files.comparing ? L("Вернуться в редактор") : L("Изменения"))
            Menu(L("Действия"), systemImage: "ellipsis.circle") {
                if let file = files.active {
                    Button(L("Сохранить как…"), systemImage: "doc.on.doc") { files.save(file, asCopy: true) }
                    Button(L("Найти и заменить…"), systemImage: "magnifyingglass") { file.editor.find(replace: true) }
                        .disabled(files.comparing)
                    Button(L("Закомментировать строки"), systemImage: "text.bubble") { file.editor.toggleComment() }
                        .disabled(files.comparing)
                    if file.project != nil {
                        Divider()
                        Button(L("Вернуть исходный пример…"), systemImage: "arrow.uturn.backward") { resetting = true }
                            .disabled(file.text == file.original)
                    }
                }
            }
            .disabled(files.active == nil)
            Button(L("Быстрая справка"), systemImage: "sidebar.right") {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) { showHelp.toggle() }
            }
            .disabled(files.active == nil)
            .keyboardShortcut("i", modifiers: [.command, .option])
            .help(L("Быстрая справка по текущей строке"))
        }
    }
}

private struct NewFileMenu: View {
    let files: DockerFiles

    var body: some View {
        ForEach(DockerFormat.allCases.filter { $0 != .text }) { format in
            Button(L(format.rawValue), systemImage: format.symbol) { files.create(format) }
        }
    }
}

struct DockerNavigator: View {
    @Bindable var files: DockerFiles
    let back: () -> Void
    @State private var collapsed: Set<String> = []

    var body: some View {
        VStack(spacing: 0) {
            Button(action: back) {
                Label(L("К обзору"), systemImage: "chevron.backward")
                    .font(.callout.weight(.medium))
                    .padding(.horizontal, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 10)
            .help(L("Вернуться в предыдущий раздел (⌘[)"))
            List(selection: Binding(get: { files.active?.id }, set: { id in
                if let file = files.files.first(where: { $0.id == id }) { files.select(file) }
            })) {
                ForEach(["checkout", "monitoring", L("На Mac")], id: \.self) { folder in
                    let members = files.files.filter { file in
                        (file.project ?? L("На Mac")) == folder &&
                        (files.filter.isEmpty || file.name.localizedStandardContains(files.filter))
                    }
                    if !members.isEmpty {
                        Section(isExpanded: Binding(
                            get: { !collapsed.contains(folder) || !files.filter.isEmpty },
                            set: { expanded in
                                if expanded { collapsed.remove(folder) }
                                else { collapsed.insert(folder) }
                            }
                        )) {
                            ForEach(members) { file in
                                HStack(spacing: 7) {
                                    Image(systemName: file.format.symbol)
                                        .frame(width: 16)
                                        .foregroundStyle(file.format == .docker ? Color.orange : .accentColor)
                                    Text(file.name).lineLimit(1).truncationMode(.middle)
                                    Spacer(minLength: 0)
                                    if file.isDirty { dirtyMark }
                                }
                                .tag(file.id)
                                .help(file.project == nil ? file.url?.path ?? file.name : file.name)
                            }
                        } header: {
                            if folder == L("На Mac") {
                                Label(folder, systemImage: "desktopcomputer")
                            } else {
                                Label(L("%@ · Демо", String(describing: folder)), systemImage: "folder.fill")
                            }
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .overlay {
                if !files.filter.isEmpty && !files.files.contains(where: { $0.name.localizedStandardContains(files.filter) }) {
                    Text(L("Нет совпадений")).foregroundStyle(.secondary)
                }
            }
            .onChange(of: files.active?.id, initial: true) {
                if let file = files.active { collapsed.remove(file.project ?? L("На Mac")) }
            }
            HStack(spacing: 8) {
                Menu {
                    NewFileMenu(files: files)
                } label: {
                    Image(systemName: "plus")
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help(L("Создать файл из примера"))
                TextField(L("Фильтр"), text: $files.filter).textFieldStyle(.roundedBorder)
            }
            .padding(10)
        }
    }

    private var dirtyMark: some View {
        Circle().fill(.secondary).frame(width: 7, height: 7).accessibilityLabel(L("Есть изменения"))
    }
}

struct ChangePreview: View {
    let before: String
    let after: String
    var search = ""

    private struct Line {
        let sign: String
        let text: String
        let color: Color
    }

    private var changes: [Line] {
        guard before.utf8.count + after.utf8.count <= 300_000 else { return [] }
        let old = before.components(separatedBy: "\n")
        let new = after.components(separatedBy: "\n")
        guard old.count + new.count < 4000 else { return [] }
        let diff = new.difference(from: old)
        var removed = Set<Int>(), added = Set<Int>()
        for change in diff {
            switch change {
            case .remove(let i, _, _): removed.insert(i)
            case .insert(let i, _, _): added.insert(i)
            }
        }
        var lines: [Line] = []
        var i = 0, j = 0
        while i < old.count || j < new.count {
            if removed.contains(i) {
                lines.append(Line(sign: "−", text: old[i], color: .red))
                i += 1
            } else if added.contains(j) {
                lines.append(Line(sign: "+", text: new[j], color: .green))
                j += 1
            } else {
                lines.append(Line(sign: " ", text: new[j], color: .primary))
                i += 1
                j += 1
            }
        }
        return lines
    }

    var body: some View {
        let unchanged = before.utf8.elementsEqual(after.utf8)
        let rows = unchanged ? [] : changes
        if unchanged {
            ContentUnavailableView(L("Изменений нет"), systemImage: "checkmark.circle")
        } else if rows.isEmpty {
            ContentUnavailableView(L("Файл слишком велик для сравнения"), systemImage: "doc.text")
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, line in
                        HStack(alignment: .top, spacing: 10) {
                            Text(line.sign).foregroundStyle(line.color)
                            Text(line.text)
                                .background {
                                    if !search.isEmpty && line.text.localizedStandardContains(search) {
                                        Color.yellow.opacity(0.35)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .font(.system(size: 13, design: .monospaced))
                        .padding(.vertical, 2).padding(.horizontal, 12)
                        .background(line.color.opacity(line.sign == " " ? 0 : 0.1))
                    }
                }.padding(.vertical, 8).textSelection(.enabled)
            }
        }
    }
}
