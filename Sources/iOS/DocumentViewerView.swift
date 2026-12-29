import SwiftUI

// Events surfaced by PadWebCoordinator that need view-level handling.
enum PadWebEvent {
    case openMarkdown(URL)   // internal link to another markdown file
    case banner(String)      // transient message for the user
}

// A linked document loaded for presentation in a sheet. iOS has no
// programmatic way to open a new DocumentGroup scene, so internal .md
// links are shown in a nested viewer instead.
private struct LinkedDocument: Identifiable {
    let url: URL
    let text: String
    let usedLossyEncoding: Bool
    var id: String { url.path }
}

// Viewer surface for one open document: web view + toolbar + banners.
struct DocumentViewerView: View {

    let text: String
    let fileURL: URL?
    let usedLossyEncoding: Bool
    let fileTypeOverride: MarkdownDocument.FileType?
    // Tab-context hooks: scroll position survives tab switches via scrollY;
    // internal .md links open as tabs when onOpenMarkdownFile is provided
    // (fallback is a nested viewer sheet).
    let scrollY: Binding<Double>?
    let onOpenMarkdownFile: ((URL) -> Void)?

    @ObservedObject private var settings = SettingsStore.shared
    @StateObject private var proxy = WebViewProxy()
    // Whether dollar signs can mean math; remembered per file.
    @State private var typesetsMath: Bool
    @State private var bannerText: String?
    @State private var showSettings = false
    @State private var showOutline = false
    @State private var linkedDocument: LinkedDocument?
    @Environment(\.horizontalSizeClass) private var sizeClass

    init(
        text: String,
        fileURL: URL?,
        usedLossyEncoding: Bool,
        fileTypeOverride: MarkdownDocument.FileType? = nil,
        scrollY: Binding<Double>? = nil,
        onOpenMarkdownFile: ((URL) -> Void)? = nil
    ) {
        self.text = text
        self.fileURL = fileURL
        self.usedLossyEncoding = usedLossyEncoding
        self.fileTypeOverride = fileTypeOverride
        self.scrollY = scrollY
        self.onOpenMarkdownFile = onOpenMarkdownFile
        _typesetsMath = State(initialValue: fileURL.flatMap { Remembered.math[DocumentKey(url: $0)] } ?? true)
    }

    private var fileType: MarkdownDocument.FileType {
        fileTypeOverride
            ?? (fileURL?.pathExtension.lowercased() == "txt" ? .plainText : .markdown)
    }

    var body: some View {
        PadWebView(
            text: text,
            fileType: fileType,
            fileURL: fileURL,
            allowUnsafeHTML: settings.allowUnsafeHTML,
            math: typesetsMath,
            proxy: proxy,
            scrollY: scrollY,
            onEvent: handle(event:)
        )
        .ignoresSafeArea(edges: .bottom)
        // Beside the page, when an iPhone is on its side.
        .background(Color(PadWebView.pageColor), ignoresSafeAreaEdges: [.horizontal, .bottom])
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbarContent }
        .overlay(alignment: .top) { bannerOverlay }
        .sheet(isPresented: $showSettings) { PadSettingsView() }
        .sheet(item: $linkedDocument) { linked in
            NavigationStack {
                DocumentViewerView(
                    text: linked.text,
                    fileURL: linked.url,
                    usedLossyEncoding: linked.usedLossyEncoding
                )
                .navigationTitle(linked.url.lastPathComponent)
            }
        }
        .onAppear {
            if usedLossyEncoding {
                showBanner("This file contains invalid UTF-8 and was decoded with a lossy fallback.")
            }
        }
        .onChange(of: settings.defaultFontSize) { proxy.applySettings() }
        .onChange(of: settings.defaultCodeMode) { proxy.applySettings() }
        .onChange(of: typesetsMath) {
            if let fileURL { Remembered.math[DocumentKey(url: fileURL)] = typesetsMath ? nil : false }
        }
        .preferredColorScheme(preferredScheme)
    }

    private var preferredScheme: ColorScheme? {
        switch settings.appTheme {
        case .system: nil
        case .light:  .light
        case .dark:   .dark
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            if !proxy.headings.isEmpty { outlineButton }
            findButton
            if sizeClass == .compact {
                // An iPhone, or a narrow iPad window: leaves room for the title.
                Menu {
                    mathToggle
                    Section { fontSizeButtons }
                    printButton
                    settingsButton
                } label: {
                    Label("More", systemImage: "ellipsis")
                }
            } else {
                mathToggle
                Menu {
                    fontSizeButtons
                } label: {
                    Label("Font Size", systemImage: "textformat.size")
                }
                printButton
                settingsButton
            }
        }
    }

    private var outlineButton: some View {
        Button {
            showOutline = true
        } label: {
            Label("Outline", systemImage: "list.bullet.indent")
        }
        .popover(isPresented: $showOutline) {
            OutlineList(
                headings: proxy.headings, current: proxy.currentHeading, isSheet: sizeClass == .compact
            ) { index in
                showOutline = false
                proxy.scrollToHeading(index)
            }
        }
    }

    private var findButton: some View {
        Button {
            proxy.presentFind()
        } label: {
            Label("Find", systemImage: "magnifyingglass")
        }
        .keyboardShortcut("f", modifiers: .command)
        // The shortcut would otherwise open find behind the settings sheet.
        .disabled(showSettings)
    }

    // With math off nobody looks for formulas, so the way back stays.
    @ViewBuilder
    private var mathToggle: some View {
        if proxy.pageHasMath || !typesetsMath {
            Toggle(isOn: $typesetsMath) {
                Label("Typeset Formulas", systemImage: "function")
            }
        }
    }

    @ViewBuilder
    private var fontSizeButtons: some View {
        Button("Increase Font Size") { proxy.zoomIn() }
        Button("Decrease Font Size") { proxy.zoomOut() }
        Button("Actual Font Size") { proxy.zoomReset() }
    }

    private var printButton: some View {
        Button {
            proxy.printPage(title: fileURL?.deletingPathExtension().lastPathComponent ?? "Document")
        } label: {
            Label("Print", systemImage: "printer")
        }
        .keyboardShortcut("p", modifiers: .command)
        .disabled(showSettings)
    }

    private var settingsButton: some View {
        Button {
            showSettings = true
        } label: {
            Label("Settings", systemImage: "gearshape")
        }
    }

    @ViewBuilder
    private var bannerOverlay: some View {
        if let bannerText {
            Text(bannerText)
                .font(.callout)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.thinMaterial, in: Capsule())
                .padding(.top, 8)
                .transition(.move(edge: .top).combined(with: .opacity))
                .task(id: bannerText) {
                    try? await Task.sleep(for: .seconds(4))
                    withAnimation { self.bannerText = nil }
                }
        }
    }

    private func handle(event: PadWebEvent) {
        switch event {
        case .banner(let message):
            showBanner(message)
        case .openMarkdown(let url):
            if let onOpenMarkdownFile {
                onOpenMarkdownFile(url)
            } else {
                openLinkedMarkdown(url)
            }
        }
    }

    // Reads a linked markdown file and presents it in a nested viewer sheet.
    // The read can fail when the link target is outside our sandbox access
    // (open-in-place grants access to the opened file only).
    private func openLinkedMarkdown(_ url: URL) {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            showBanner("Cannot open \(url.lastPathComponent): no access to that file from here.")
            return
        }
        if let clean = String(data: data, encoding: .utf8) {
            linkedDocument = LinkedDocument(url: url, text: clean, usedLossyEncoding: false)
        } else {
            let fallback = String(data: data, encoding: .isoLatin1)
                ?? String(decoding: data, as: UTF8.self)
            linkedDocument = LinkedDocument(url: url, text: fallback, usedLossyEncoding: true)
        }
    }

    private func showBanner(_ message: String) {
        withAnimation { bannerText = message }
    }
}

/// The headings of a document, to jump to one. In a popover, or where there is
/// no room for that a sheet. (A popover is itself of compact size, so the list
/// cannot tell.)
private struct OutlineList: View {
    let headings: [OutlineHeading]
    let current: Int?
    let isSheet: Bool
    let onSelect: (Int) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if isSheet {
            // On an iPhone on its side it fills the screen: only the button closes it.
            NavigationStack {
                list
                    .navigationTitle("Outline")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { dismiss() }
                        }
                    }
            }
            .presentationDetents([.medium, .large])
        } else {
            list.frame(minWidth: 340, minHeight: 480)
        }
    }

    private var list: some View {
        let depths = OutlineHeading.depths(headings)
        return ScrollViewReader { list in
            List(headings.indices, id: \.self) { index in
                Button {
                    onSelect(index)
                } label: {
                    Text(headings[index].title)
                        .lineLimit(2)
                        .fontWeight(index == current ? .semibold : .regular)
                        .foregroundStyle(index == current ? Color.accentColor : Color.primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, CGFloat(depths[index]) * 16)
                }
                .accessibilityAddTraits(index == current ? .isSelected : [])
            }
            .listStyle(.plain)
            .onAppear { if let current { list.scrollTo(current, anchor: .center) } }
        }
    }
}
