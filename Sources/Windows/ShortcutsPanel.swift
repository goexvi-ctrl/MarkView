import AppKit
import SwiftUI

// The list of keys (Help > Keyboard Shortcuts, or "?" in a document). It floats
// over the document, which keeps the keyboard: a key can be read and tried.
@MainActor
final class ShortcutsPanel: NSPanel {

    private static let shared = ShortcutsPanel()

    static var isShown: Bool { shared.isVisible }

    static func toggle() {
        if isShown { shared.close() } else { shared.show() }
    }

    static func hide() { shared.close() }

    private init() {
        super.init(contentRect: .zero, styleMask: [.titled, .closable, .utilityWindow, .nonactivatingPanel],
                   backing: .buffered, defer: true)
        title = "Keyboard Shortcuts"
        isReleasedWhenClosed = false
        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = true
        collectionBehavior.insert(.fullScreenAuxiliary)
        contentView = NSHostingView(rootView: ShortcutsView())
    }

    private func show() {
        setContentSize(contentView?.fittingSize ?? .zero)
        if let window = NSApp.keyWindow, let area = window.screen?.visibleFrame {
            // Over the middle of the window, but all of it on the screen.
            var frame = self.frame
            frame.origin.x = min(max(window.frame.midX - frame.width / 2, area.minX), area.maxX - frame.width)
            frame.origin.y = min(max(window.frame.midY - frame.height / 2, area.minY), area.maxY - frame.height)
            setFrameOrigin(frame.origin)
            orderFront(nil)
        } else {
            center()
            makeKeyAndOrderFront(nil)
        }
    }

    // These are for when it has the keyboard itself, with no document open.
    override func cancelOperation(_ sender: Any?) { close() }

    override func keyDown(with event: NSEvent) {
        if event.characters == "?" { close() } else { super.keyDown(with: event) }
    }
}

/// All keys MarkView has. A new one belongs here and in the README.
enum Shortcuts {
    struct Row {
        var action: String
        var keys: [String]  // any of them does it
    }
    struct Section {
        var title: String
        var rows: [Row]
    }

    static let left = [
        Section(title: "Documents", rows: [
            Row(action: "Open", keys: ["⌘O"]),
            Row(action: "Reload", keys: ["⌘R"]),
            Row(action: "Print", keys: ["⌘P"]),
            Row(action: "Close", keys: ["⌘W"]),
            Row(action: "Close all", keys: ["⌥⌘W"]),
            Row(action: "Settings", keys: ["⌘,"]),
        ]),
        Section(title: "Reading", rows: [
            Row(action: "Page down", keys: ["Space"]),
            Row(action: "Page up", keys: ["⇧Space"]),
            Row(action: "Go to the end", keys: ["⌘↓"]),
            Row(action: "Go to the start", keys: ["⌘↑"]),
            Row(action: "Show or hide the outline", keys: ["⌃⌘S"]),
            Row(action: "Typeset formulas on or off", keys: ["⇧⌘M"]),
            Row(action: "Copy the selection", keys: ["⌘C"]),
        ]),
        Section(title: "Help", rows: [
            Row(action: "This list", keys: ["?", "⌥⌘/"]),
            Row(action: "Markdown cheat sheet", keys: ["⌘/"]),
        ]),
    ]

    static let right = [
        Section(title: "Find", rows: [
            Row(action: "Find", keys: ["⌘F"]),
            Row(action: "Next match", keys: ["Return", "⌘G"]),
            Row(action: "Previous match", keys: ["⇧Return", "⇧⌘G"]),
            Row(action: "Close the find bar", keys: ["Esc"]),
        ]),
        Section(title: "Size", rows: [
            Row(action: "Larger text", keys: ["⌘="]),
            Row(action: "Smaller text", keys: ["⌘-"]),
            Row(action: "Normal text", keys: ["⌘0"]),
            Row(action: "Zoom in", keys: ["⇧⌘="]),
            Row(action: "Zoom out", keys: ["⇧⌘-"]),
            Row(action: "Actual size", keys: ["⇧⌘0"]),
        ]),
        Section(title: "Versions in git", rows: [
            Row(action: "Older", keys: ["←", ","]),
            Row(action: "Newer", keys: ["→", "."]),
            Row(action: "Older, in a new window", keys: ["⇧←", "<"]),
            Row(action: "Newer, in a new window", keys: ["⇧→", ">"]),
        ]),
        Section(title: "Comparison", rows: [
            Row(action: "Compare with a file", keys: ["⇧⌘D"]),
            Row(action: "Next change", keys: ["n", "⌃⌘↓"]),
            Row(action: "Previous change", keys: ["p", "⌃⌘↑"]),
            Row(action: "Scroll sides together or not", keys: ["s"]),
        ]),
    ]
}

private struct ShortcutsView: View {
    var body: some View {
        HStack(alignment: .top, spacing: 36) {
            column(Shortcuts.left)
            column(Shortcuts.right)
        }
        .padding(20)
        .fixedSize()
    }

    private func column(_ sections: [Shortcuts.Section]) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(sections, id: \.title) { section in
                VStack(alignment: .leading, spacing: 5) {
                    Text(section.title).font(.headline).accessibilityAddTraits(.isHeader)
                    ForEach(section.rows, id: \.action, content: line)
                }
            }
        }
        .frame(width: 290)
    }

    private func line(_ row: Shortcuts.Row) -> some View {
        HStack(spacing: 4) {
            Text(row.action)
            Spacer(minLength: 12)
            ForEach(Array(row.keys.enumerated()), id: \.offset) { i, key in
                if i > 0 { Text("or").foregroundStyle(.secondary).font(.caption) }
                Text(key)
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .frame(minWidth: 22)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
            }
        }
        .accessibilityElement(children: .combine)
    }
}
