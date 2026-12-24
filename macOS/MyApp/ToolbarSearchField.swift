import AppKit
import SwiftUI

struct ToolbarSearchField: View {
    @Binding var text: String
    @Binding var expanded: Bool
    let focusRequest: Int
    let open: () -> Void
    let close: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var editing = false

    var body: some View {
        ZStack(alignment: .leading) {
            Button(L("Поиск"), systemImage: "magnifyingglass", action: open)
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 36, height: 36)
                .contentShape(Circle())
                .allowsHitTesting(!expanded)
                .opacity(expanded ? 0 : 1)
                .accessibilityHidden(expanded)
                .help(L("Поиск (⌘F)"))
            if expanded {
                SearchEditor(editing: $editing, text: $text, focusRequest: focusRequest, close: close)
                    .padding(.horizontal, 3)
                    .frame(width: 238)
                    .transition(.opacity)
            }
        }
        .frame(height: 36)
        .modifier(SearchWidth(width: expanded ? 238 : 36))
        .glassEffect(.regular.interactive(), in: Capsule())
        .overlay {
            Capsule().strokeBorder(Color(nsColor: .keyboardFocusIndicatorColor),
                                    lineWidth: editing && expanded ? 3 : 0)
                .allowsHitTesting(false)
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.29), value: expanded)
        .onChange(of: expanded) { if !expanded { editing = false } }
    }
}

// Drive the toolbar's intrinsic width on each animation frame, including during collapse.
private struct SearchWidth: AnimatableModifier {
    var width: CGFloat
    var animatableData: CGFloat {
        get { width }
        set { width = newValue }
    }

    func body(content: Content) -> some View {
        content.frame(width: width, alignment: .leading)
            .clipShape(Capsule())
    }
}

private struct SearchEditor: NSViewRepresentable {
    @Binding var editing: Bool
    @Binding var text: String
    let focusRequest: Int
    let close: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(owner: self) }

    func makeNSView(context: Context) -> SearchField {
        let field = SearchField()
        field.placeholderString = L("Поиск")
        field.setAccessibilityLabel(L("Поиск"))
        field.controlSize = .large
        field.focusRingType = .none
        field.sendsSearchStringImmediately = true
        field.delegate = context.coordinator
        field.target = context.coordinator
        field.action = #selector(Coordinator.updateText(_:))
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: SearchField, context: Context) {
        let coordinator = context.coordinator
        coordinator.owner = self
        if field.stringValue != text { field.stringValue = text }
        if coordinator.lastFocusRequest != focusRequest {
            coordinator.lastFocusRequest = focusRequest
            field.requestFocus()
        }
    }

    final class SearchField: NSSearchField {
        private var pendingFocus = false

        func requestFocus() {
            pendingFocus = true
            focusAfterLayout()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            focusAfterLayout()
        }

        private func focusAfterLayout() {
            guard pendingFocus, window != nil else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.pendingFocus, let window = self.window else { return }
                self.pendingFocus = false
                if window.makeFirstResponder(self) {
                    self.selectText(nil)
                    (self.delegate as? Coordinator)?.owner.editing = true
                }
            }
        }
    }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var owner: SearchEditor
        var lastFocusRequest: Int?

        init(owner: SearchEditor) { self.owner = owner }

        @objc func updateText(_ field: NSSearchField) {
            if owner.text != field.stringValue { owner.text = field.stringValue }
        }

        func controlTextDidBeginEditing(_ notification: Notification) {
            owner.editing = true
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            owner.editing = false
        }

        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSSearchField { updateText(field) }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                owner.close()
                return true
            }
            return false
        }
    }
}
