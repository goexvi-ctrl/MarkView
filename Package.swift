// swift-tools-version: 6.0
import PackageDescription

// This Package.swift drives the cmark-gfm dependency and test-only SPM targets.
// The main app target lives in MarkView.xcodeproj.
let package = Package(
    name: "MarkView",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(path: "Vendor/CmarkGFM"),
    ],
    targets: [
        .target(
            name: "MarkViewCore",
            dependencies: ["CmarkGFM"],
            path: "Sources",
            sources: [
                "Model/DocumentKey.swift",
                "Model/FileWatcher.swift",
                "Model/GitClient.swift",
                "Model/MarkdownDocument.swift",
                "Render/DiffAnnotator.swift",
                "Render/HeadingSlugger.swift",
                "Render/LinkClassifier.swift",
                "Render/HTMLSanitizer.swift",
                "Render/LocalImagePolicy.swift",
                "Render/LocalImageRewriter.swift",
                "Render/MarkdownRenderer.swift",
                "Render/MarkdownScanner.swift",
                "Render/Outline.swift",
                "Render/PageBridge.swift",
                "Settings/SettingsStore.swift",
                "iOS/MarkViewURLParser.swift",
            ]
        ),
        .testTarget(
            name: "MarkViewTests",
            dependencies: ["MarkViewCore"],
            path: "Tests"
        ),
    ]
)
