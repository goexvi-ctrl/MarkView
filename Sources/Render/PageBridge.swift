import Foundation

// Pieces shared by the Swift side of the page bridge (macOS and iPad).

enum PageBridge {

    /// Encodes any string as a JavaScript string literal, quotes included.
    /// Text from a document must go through this before it is placed in a
    /// script for evaluateJavaScript, which the page's Content-Security-Policy
    /// does not restrict. JSON string syntax is a subset of JavaScript's.
    static func jsString(_ s: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [s]) else { return "\"\"" }
        return String(decoding: data.dropFirst().dropLast(), as: UTF8.self)  // drop "[" and "]"
    }
}

/// Which page a web view is showing, and which render of it is the newest.
struct PageLoad {
    /// Bridge messages must echo this. It is written into the page's HTML, so
    /// it may change only when the whole page is replaced: a page updated in
    /// place goes on sending the nonce it was loaded with.
    private(set) var nonce = Self.newNonce()
    /// Counts renders, so that a slow one can tell it has been overtaken.
    private(set) var generation = 0

    mutating func begin(updatingInPlace: Bool) {
        generation += 1
        if !updatingInPlace { nonce = Self.newNonce() }
    }

    /// For a page that was made before, with this nonce in it.
    mutating func begin(nonce: String) {
        generation += 1
        self.nonce = nonce
    }

    static func newNonce() -> String {
        UUID().uuidString.replacingOccurrences(of: "-", with: "")
    }
}

/// The page of a comparison, and the nonce in it.
struct ComparisonPage {
    let html: String
    let nonce: String
}
