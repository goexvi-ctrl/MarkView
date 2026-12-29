import SwiftUI
import UIKit

/// The license texts the app must carry: MarkView's own, and those of the
/// libraries in it. They are the files of the same names at the top of the
/// source tree, copied into the bundle.
struct LicensesView: View {
    var body: some View {
        LicenseText()
            .ignoresSafeArea(edges: .bottom)
            .navigationTitle("Licenses")
            .navigationBarTitleDisplayMode(.inline)
    }
}

// A UITextView, because a SwiftUI Text lays out all 2,800 lines at once.
private struct LicenseText: UIViewRepresentable {
    private static let files = ["LICENSE", "THIRD_PARTY_LICENSES"]

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        // Small enough for the texts' 80 columns to fit the sheet unwrapped at
        // the standard text size.
        view.font = UIFontMetrics(forTextStyle: .footnote)
            .scaledFont(for: .monospacedSystemFont(ofSize: 10.5, weight: .regular))
        view.adjustsFontForContentSizeCategory = true
        view.textColor = .label
        view.backgroundColor = .systemBackground
        view.alwaysBounceVertical = true
        view.textContainerInset = UIEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        view.text = Self.files.map(Self.contents).joined(separator: "\n\n")
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {}

    private static func contents(of name: String) -> String {
        guard let url = Bundle.main.url(forResource: name, withExtension: nil),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return "\(name) is missing from this build of MarkView."
        }
        return text
    }
}
