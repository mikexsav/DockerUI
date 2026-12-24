import SwiftUI

@main
struct DockerUIApp: App {
    @NSApplicationDelegateAdaptor(EditorLifecycle.self) private var lifecycle

    @AppStorage("appearance") private var appearance = WorkspaceAppearance.system

    var body: some Scene {
        Window("DockerUI", id: "workspace") {
            ContentView(files: lifecycle.files)
                .frame(minWidth: 860, minHeight: 540)
                .preferredColorScheme(appearance.colorScheme)
        }
        .defaultSize(width: 1152, height: 690)
        .windowToolbarStyle(.unified(showsTitle: true))
        .commands { WorkspaceMenu(files: lifecycle.files) }
        Settings { WorkspaceSettings().preferredColorScheme(appearance.colorScheme) }
    }
}

struct WorkspaceCommands {
    let layout: Binding<ContainerLayout>?
    let search: () -> Void
    let edit: () -> Void
}

extension FocusedValues {
    @Entry var dockerFiles: DockerFiles?
    @Entry var workspaceCommands: WorkspaceCommands?
}

struct WorkspaceMenu: Commands {
    let files: DockerFiles
    @FocusedValue(\.dockerFiles) private var editor
    @FocusedValue(\.workspaceCommands) private var workspace

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button(L("Файлы Docker")) { workspace?.edit() }
                .disabled(workspace == nil)
                .keyboardShortcut("e", modifiers: [.command, .shift])
            Button(L("Открыть файл…")) {
                workspace?.edit()
                DispatchQueue.main.async { files.open() }
            }
            .disabled(workspace == nil)
            .keyboardShortcut("o")
            Button(L("Сохранить")) {
                if let file = editor?.active { files.save(file) }
            }
            .keyboardShortcut("s")
            .disabled(editor?.active?.isDirty != true)
            Button(L("Сохранить как…")) {
                if let file = editor?.active { files.save(file, asCopy: true) }
            }
            .keyboardShortcut("s", modifiers: [.command, .shift])
            .disabled(editor?.active == nil)
        }
        CommandGroup(after: .toolbar) {
            ForEach(ContainerLayout.allCases) { mode in
                Button(mode.title, systemImage: mode.icon) { workspace?.layout?.wrappedValue = mode }
                    .keyboardShortcut(mode.shortcut, modifiers: .command)
                    .disabled(workspace?.layout == nil)
            }
        }
        CommandGroup(after: .textEditing) {
            Button(L("Найти…")) {
                if let file = editor?.active { file.editor.find(replace: false) }
                else { workspace?.search() }
            }
                .keyboardShortcut("f", modifiers: .command)
                .disabled(workspace == nil && (editor?.active == nil || files.comparing))
            Button(L("Найти и заменить…")) { editor?.active?.editor.find(replace: true) }
                .keyboardShortcut("f", modifiers: [.command, .option])
                .disabled(editor?.active == nil || files.comparing)
            Button(L("Закомментировать строки")) { editor?.active?.editor.toggleComment() }
                .keyboardShortcut("/")
                .disabled(editor?.active == nil || files.comparing)
        }
    }
}

@MainActor
final class EditorLifecycle: NSObject, NSApplicationDelegate {
    let files = DockerFiles()

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard files.hasUnsavedChanges else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = L("Сохранить изменения в файлах Docker?")
        alert.informativeText = L("Несохранённые правки будут потеряны при выходе из DockerUI.")
        alert.addButton(withTitle: L("Сохранить все"))
        alert.addButton(withTitle: L("Отмена")).keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: L("Не сохранять"))
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            for file in files.files where file.isDirty {
                files.save(file)
                if file.isDirty { return .terminateCancel }
            }
            return .terminateNow
        case .alertThirdButtonReturn: return .terminateNow
        default: return .terminateCancel
        }
    }
}
