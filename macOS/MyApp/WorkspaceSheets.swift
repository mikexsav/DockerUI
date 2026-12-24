import SwiftUI

struct ContainerSheet: View {
    @Environment(\.dismiss) private var dismiss
    let hostName: String
    let existingNames: Set<String>
    let create: (DockerContainer, String?, String, String) -> Void
    @State private var image = "nginx:1.27-alpine"
    @State private var name = "preview-web"
    @State private var network = "bridge"
    @State private var restart = "on-failure"
    @State private var localPort = "8081"
    @State private var remotePort = "80"
    @State private var showCommand = false

    private var normalizedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var normalizedImage: String { image.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var duplicate: Bool { existingNames.contains(normalizedName) }
    private var mappedPort: String? {
        guard network == "bridge", let local = Int(localPort), let remote = Int(remotePort),
              (1...65535).contains(local), (1...65535).contains(remote) else { return nil }
        return "127.0.0.1:\(local):\(remote)"
    }
    private var valid: Bool {
        !duplicate && !normalizedName.isEmpty && !normalizedImage.isEmpty &&
        (normalizedName.first?.isLetter == true || normalizedName.first?.isNumber == true) && !normalizedImage.hasPrefix("-") &&
        normalizedName.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_.".contains($0)) } &&
        normalizedImage.allSatisfy { !$0.isWhitespace && ($0.isASCII && ($0.isLetter || $0.isNumber || "-_./:@".contains($0))) } &&
        (network != "bridge" || mappedPort != nil || (localPort.isEmpty && remotePort.isEmpty))
    }
    private var command: String {
        var arguments = ["docker", "run", "-d", "--name", normalizedName, "--network", network, "--restart", restart]
        if let mappedPort { arguments += ["-p", mappedPort] }
        arguments.append(normalizedImage)
        return arguments.joined(separator: " ")
    }

    var body: some View {
        SheetLayout(title: L("Создать контейнер"), subtitle: L("Контекст · %@", String(describing: hostName))) {
            Form {
                TextField(L("Образ"), text: $image)
                TextField(L("Имя"), text: $name)
                Picker(L("Сеть"), selection: $network) {
                    Text("bridge").tag("bridge")
                    Text("none").tag("none")
                    Text("host").tag("host")
                }
                Picker(L("Перезапуск"), selection: $restart) {
                    Text(L("Нет")).tag("no")
                    Text(L("При ошибке")).tag("on-failure")
                    Text(L("Всегда")).tag("always")
                    Text(L("Если не остановлен вручную")).tag("unless-stopped")
                }
                if network == "bridge" {
                    TextField(L("Порт на сервере"), text: $localPort, prompt: Text(L("Необязательно")))
                    TextField(L("Порт контейнера"), text: $remotePort, prompt: Text(L("Необязательно")))
                }
            }
            .formStyle(.grouped)
            .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 9) {
                Text(duplicate ? L("Контейнер с таким именем уже существует.") :
                        network == "bridge" ? L("Проброс порта привязан к 127.0.0.1 на сервере.") :
                        L("Проброс портов доступен для сети bridge."))
                    .foregroundStyle(duplicate ? Color.red : Color.secondary)
                    .font(.callout)
                DisclosureGroup(L("Показать команду Docker"), isExpanded: $showCommand) {
                    Text(command).font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(7)
                }
                .font(.callout)
            }
            .padding(.horizontal, 19)
        } actions: {
            Button(L("Отмена"), role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
            Button(L("Запустить")) {
                let ports = mappedPort == nil ? "—" : "\(localPort) → \(remotePort)"
                let policy = ["no": L("Нет"), "on-failure": L("При ошибке"), "always": L("Всегда"),
                              "unless-stopped": L("Если не остановлен вручную")][restart] ?? restart
                create(DockerContainer(name: normalizedName, image: normalizedImage, ports: ports,
                                       policy: policy, lastStart: Date.now.formatted(date: .omitted, time: .standard),
                                       logs: [.info("Demo container started")]), mappedPort, network, restart)
                dismiss()
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(!valid)
        }
    }
}

struct ServerSheet: View {
    @Environment(\.dismiss) private var dismiss
    let connect: (String, String, String) -> Void
    @State private var name = ""
    @State private var address = ""
    @State private var port = "22"
    @State private var user = ""
    @State private var identity = "~/.ssh/id_ed25519"
    @State private var checked = false

    private var provided: [String] { [name, address, user].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } }
    private var valid: Bool {
        provided.allSatisfy { !$0.isEmpty } && (1...65535).contains(Int(port) ?? 0)
    }

    var body: some View {
        SheetLayout(title: L("Добавить сервер"), subtitle: L("Подключение к Linux по SSH · демо-режим")) {
            Form {
                TextField(L("Имя в списке"), text: $name, prompt: Text("worker-01"))
                TextField(L("Хост"), text: $address, prompt: Text("worker.example.net"))
                TextField(L("Порт"), text: $port)
                TextField(L("Пользователь"), text: $user, prompt: Text("deploy"))
                LabeledContent(L("Аутентификация"), value: L("Ключ SSH"))
                TextField(L("Закрытый ключ"), text: $identity)
            }
            .formStyle(.grouped)
            .fixedSize(horizontal: false, vertical: true)
            if checked {
                StatusLabel(title: L("Параметры заполнены · проверка смоделирована"), tone: .green)
                    .padding(.horizontal, 19)
            }
        } actions: {
            Button(L("Проверить")) { checked = true }.disabled(!valid)
            Spacer()
            Button(L("Отмена"), role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
            Button(L("Подключить")) {
                let endpoint = port == "22" ? provided[1] : "\(provided[1]):\(port)"
                connect(provided[0], endpoint, provided[2])
                dismiss()
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(!valid)
        }
        .onChange(of: name) { checked = false }
        .onChange(of: address) { checked = false }
        .onChange(of: port) { checked = false }
        .onChange(of: user) { checked = false }
        .onChange(of: identity) { checked = false }
    }
}

struct ImageSheet: View {
    @Environment(\.dismiss) private var dismiss
    let hostName: String
    let pull: (String) -> Void
    @State private var reference = "nginx:1.28-alpine"

    var body: some View {
        let value = reference.trimmingCharacters(in: .whitespacesAndNewlines)
        SheetLayout(title: L("Загрузить образ"), subtitle: L("Контекст · %@", String(describing: hostName))) {
            Form {
                TextField(L("Образ"), text: $reference, prompt: Text("nginx:latest"))
            }
            .formStyle(.grouped)
            .fixedSize(horizontal: false, vertical: true)
        } actions: {
            Button(L("Отмена"), role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
            Button(L("Загрузить")) {
                pull(value)
                dismiss()
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(value.isEmpty || value.hasPrefix("-") || value.contains(where: \.isWhitespace))
        }
    }
}

private struct SheetLayout<Content: View, Actions: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder var content: () -> Content
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.title3.weight(.semibold))
                Text(subtitle).font(.callout).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 19)
            .padding(.top, 17)
            content()
            Divider()
            HStack {
                Spacer(minLength: 0)
                actions()
            }
            .padding(.horizontal, 19)
            .padding(.bottom, 14)
        }
        .frame(width: 475)
    }
}
