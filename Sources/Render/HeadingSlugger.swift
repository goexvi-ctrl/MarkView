import Foundation

// GitHub-compatible heading-to-anchor slug algorithm.
// Rules (mirrors GitHub):
//  1. Lowercase the text.
//  2. Remove any character that is not a letter, mark, digit, "_" (or other
//     connector), space, or hyphen.
//  3. Replace each space with a hyphen; "A & B" becomes "a--b".
//  4. De-duplicate by appending -1, -2, ... on collision.
//
// The same algorithm runs in shared.js on the live DOM; this Swift version
// is used for tests and for resolving incoming fragment links in Swift.
struct HeadingSlugger {

    /// Slug -> last number appended to it.
    private var used: [String: Int] = [:]

    mutating func slug(for heading: String) -> String {
        let base = Self.baseSlug(for: heading)
        var slug = base
        while used[slug] != nil {
            used[base, default: 0] += 1
            slug = "\(base)-\(used[base]!)"
        }
        used[slug] = 0
        return slug
    }

    // Stateless single-heading slug (no de-duplication)
    static func baseSlug(for heading: String) -> String {
        var out = String.UnicodeScalarView()
        for scalar in heading.lowercased().unicodeScalars {
            if scalar.properties.isWhitespace || scalar == "-" {
                out.append("-")
                continue
            }
            switch scalar.properties.generalCategory {
            case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
                 .nonspacingMark, .spacingMark, .enclosingMark,
                 .decimalNumber, .letterNumber, .otherNumber, .connectorPunctuation:
                out.append(scalar)
            default:
                break
            }
        }
        return String(out)
    }
}
