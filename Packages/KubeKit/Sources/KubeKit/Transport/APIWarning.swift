import Foundation

/// A warning the API server attached to a successful response, such as Pod Security Admission in `warn` mode
/// ("would violate PodSecurity …"), a deprecated API version, or an admission webhook's warning.
/// Kubernetes sends them as `Warning: 299 - "text"` headers (RFC 7234 section 5.5).
public struct APIWarning: Sendable, Hashable {
    public let code: Int
    public let agent: String
    public let text: String

    public init(code: Int, agent: String, text: String) {
        self.code = code
        self.agent = agent
        self.text = text
    }

    /// Parses a `Warning` header value holding one or more comma-separated warnings. URLSession joins repeated
    /// headers with ", ", and the quoted text itself contains commas and backslash-escaped quotes, so the value
    /// cannot be split on commas. Parsing stops at the first malformed warning and keeps those before it.
    public static func parse(_ header: String) -> [APIWarning] {
        var scanner = WarningScanner(header)
        var warnings: [APIWarning] = []
        while true {
            scanner.skip { $0 == " " || $0 == "\t" || $0 == "," }
            guard !scanner.atEnd, let warning = scanner.warning() else { break }
            if !warnings.contains(warning) { warnings.append(warning) }
        }
        return warnings
    }
}

extension HTTPURLResponse {
    /// Warnings from every `Warning` header of this response, in order, without duplicates.
    public var apiWarnings: [APIWarning] {
        value(forHTTPHeaderField: "Warning").map { APIWarning.parse(Self.utf8Repaired($0)) } ?? []
    }

    /// Warning text is UTF-8 (an admission webhook may write any language), but header bytes can reach us decoded
    /// as ISO-8859-1, one character per byte. Re-reading those bytes as UTF-8 restores the text; a value that is
    /// already proper Unicode, or not valid UTF-8 as bytes, is kept as it is.
    static func utf8Repaired(_ value: String) -> String {
        value.data(using: .isoLatin1).flatMap { String(data: $0, encoding: .utf8) } ?? value
    }
}

/// Reads `code SP agent SP quoted-text [SP quoted-date]` items from a `Warning` header value.
private struct WarningScanner {
    private let characters: [Character]
    private var index = 0

    init(_ text: String) { characters = Array(text) }

    var atEnd: Bool { index >= characters.count }

    mutating func skip(while predicate: (Character) -> Bool) {
        while !atEnd, predicate(characters[index]) { index += 1 }
    }

    mutating func warning() -> APIWarning? {
        guard let code = Int(token()), (100...999).contains(code) else { return nil }
        skip { $0 == " " }
        let agent = token()
        guard !agent.isEmpty else { return nil }
        skip { $0 == " " }
        guard let text = quoted() else { return nil }
        // An optional warn-date follows as a second quoted string; it carries nothing worth showing.
        skip { $0 == " " }
        if !atEnd, characters[index] == "\"" { _ = quoted() }
        return APIWarning(code: code, agent: agent, text: text)
    }

    private mutating func token() -> String {
        let start = index
        skip { $0 != " " && $0 != "," && $0 != "\"" }
        return String(characters[start..<index])
    }

    private mutating func quoted() -> String? {
        guard !atEnd, characters[index] == "\"" else { return nil }
        index += 1
        var text = ""
        while !atEnd {
            let character = characters[index]
            index += 1
            switch character {
            case "\"": return text
            case "\\" where !atEnd:
                text.append(characters[index])
                index += 1
            default: text.append(character)
            }
        }
        return nil // unterminated
    }
}
