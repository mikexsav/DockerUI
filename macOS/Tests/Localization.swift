// swift macOS/Tests/Localization.swift path/to/DockerUI.app
import Foundation

let app = Bundle(path: CommandLine.arguments[1])!
func dictionary(_ language: String) throws -> [String: String] {
    let url = app.resourceURL!.appending(path: "\(language).lproj/Localizable.strings")
    return try PropertyListDecoder().decode([String: String].self, from: Data(contentsOf: url))
}

let ru = try dictionary("ru")
let en = try dictionary("en")
precondition(Set(ru.keys) == Set(en.keys) && !ru.isEmpty)
for (key, value) in en {
    precondition(!value.isEmpty && ru[key] == key)
    precondition(value.range(of: "[А-Яа-яёЁ]", options: .regularExpression) == nil, key)
    precondition(value.components(separatedBy: "%@").count == key.components(separatedBy: "%@").count, key)
}
for (language, title, error) in [("en", "Containers", "Provide a command and context."),
                                 ("ru", "Контейнеры", "Укажите команду и контекст.")] {
    let bundle = Bundle(url: app.resourceURL!.appending(path: "\(language).lproj"))!
    precondition(bundle.localizedString(forKey: "Контейнеры", value: nil, table: nil) == title)
    let core = Process()
    core.executableURL = app.resourceURL!.appending(path: "DockerUICore")
    core.environment = ["DOCKERUI_LANGUAGE": language]
    let pipe = Pipe()
    core.standardError = pipe
    try core.run()
    core.waitUntilExit()
    let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    precondition(core.terminationStatus != 0 && output.contains(error), output)
    print(language, title, en.count, "strings and core error OK")
}
