import Foundation

// A complete citation carries a code scope as well as search text.
struct NativeSearchCitation: Equatable {
    let query: String
    let codePrefix: String?

    static func tableNumber(in value: String) -> String? {
        let parts = value.lowercased().split(whereSeparator: \.isWhitespace)
        guard parts.count == 2, parts[0] == "table", parts[1].first?.isNumber == true else { return nil }
        return String(parts[1]).trimmingCharacters(in: CharacterSet(charactersIn: "."))
    }

    init(_ value: String) {
        let raw = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = #"^(?:(?:section|table)\s+)?(AC|BC|EBC|ECC|EC|FC|FGC|MC|PC|ZR|HMC|T24|T25|T26|T28)\s*(?:(?:section|table)\s+|§+\s*)?([A-Z]?\d+(?:[-.]\d+[A-Z]?)*(?:\([\dA-Z]+\))*)\.?$"#
        if let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
           let match = regex.firstMatch(in: raw, range: NSRange(raw.startIndex..., in: raw)),
           let prefix = Range(match.range(at: 1), in: raw),
           let number = Range(match.range(at: 2), in: raw) {
            query = String(raw[number])
            codePrefix = String(raw[prefix]).uppercased()
        } else {
            query = raw
            codePrefix = nil
        }
    }

    func permits(codeName: String) -> Bool {
        guard let codePrefix else { return true }
        let name = codeName.uppercased()
        let families = [("EBC", "EXISTING BUILDING"), ("FGC", "FUEL GAS"),
                        ("HMC", "HOUSING MAINTENANCE"), ("ECC", "ENERGY"),
                        ("EC", "ELECTRICAL"), ("BC", "BUILDING CODE"),
                        ("MC", "MECHANICAL"), ("PC", "PLUMBING"),
                        ("FC", "FIRE CODE"), ("ZR", "ZONING"), ("AC", "ADMINISTRATIVE")]
        if codePrefix.hasPrefix("T") { return name.contains("TITLE \(codePrefix.dropFirst())") }
        return families.first(where: { name.contains($0.1) })?.0 == codePrefix
    }
}

struct NativeFireCodeSubsection: Codable, Hashable, Sendable {
    let number: String
    let heading: String
    let chapterNumber: String

    static func chapter(forParentTitle title: String) -> (parent: String, chapter: String)? {
        guard let range = title.range(of: #"^(?:Section )?FC [0-9]{3,4}(?=:|\s|$)"#,
                                      options: [.regularExpression, .caseInsensitive]),
              let parent = title[range].split(separator: " ").last else { return nil }
        return (String(parent), String(parent.dropLast(2)))
    }

    static func match(query: String, parentTitle: String, text: String) -> Self? {
        guard let identity = chapter(forParentTitle: parentTitle), query.hasPrefix(identity.parent + "."),
              query.range(of: #"^[0-9]+(?:\.[0-9]+)+$"#, options: .regularExpression) != nil,
              let heading = text.split(whereSeparator: \.isNewline).lazy
                  .map({ $0.trimmingCharacters(in: .whitespaces) })
                  .first(where: { headingNumber(in: $0) == query })
        else { return nil }
        return Self(number: query, heading: heading, chapterNumber: identity.chapter)
    }

    func body(in text: String) -> String? {
        let lines = text.components(separatedBy: .newlines)
        guard let start = lines.firstIndex(where: { Self.headingNumber(in: $0) == number }) else { return nil }
        let body = lines.dropFirst(start + 1).prefix { line in
            guard let next = Self.headingNumber(in: line) else { return true }
            return next.hasPrefix(number + ".")
        }
        return body.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func headingNumber(in value: String) -> String? {
        let line = value.trimmingCharacters(in: .whitespaces)
        guard let number = line.split(whereSeparator: \.isWhitespace).first,
              number.range(of: #"^[0-9]+(?:\.[0-9]+)+\.?$"#, options: .regularExpression) != nil,
              line.dropFirst(number.count).first(where: { !$0.isWhitespace })?.isUppercase == true
        else { return nil }
        return number.trimmingCharacters(in: CharacterSet(charactersIn: "."))
    }
}

struct NativeSearchResultPresentation: Equatable {
    let context: String
    let heading: String
    let excerpt: String

    init(sectionNumber: String, title: String, isParagraph: Bool, parentLabel: String? = nil,
         snippet: String, matchedSubsection: NativeFireCodeSubsection? = nil) {
        let number = Self.normalized(sectionNumber)
        let cleanTitle = Self.normalized(title)
        let titleWithoutNumber = number.isEmpty ? cleanTitle : Self.removingPrefix(number, from: cleanTitle, isSectionNumber: true)
        context = Self.needsParentContext(sectionNumber: number, isParagraph: isParagraph, title: title)
            ? parentLabel.map(Self.normalized) ?? "" : ""
        if isParagraph, cleanTitle.lowercased().hasPrefix("section "), !titleWithoutNumber.isEmpty,
           titleWithoutNumber != cleanTitle {
            heading = "§ \(number)  \(titleWithoutNumber)"
        } else if isParagraph {
            heading = number.isEmpty ? "Passage" : "Passage \(number)"
        } else {
            heading = [number, titleWithoutNumber].filter { !$0.isEmpty }.joined(separator: " ")
        }
        var text = Self.normalized(snippet.isEmpty && isParagraph ? title : snippet)
        if !number.isEmpty {
            text = Self.removingPrefix(number, from: text, isSectionNumber: true)
        }
        if !isParagraph, !titleWithoutNumber.isEmpty {
            text = Self.removingPrefix(titleWithoutNumber, from: text)
        }
        if let matchedSubsection {
            let numberPattern = NSRegularExpression.escapedPattern(for: matchedSubsection.number)
            if String(text.prefix(237)).range(of: "(^|[^\\w.])" + numberPattern + "(?![\\w(]|[.-]\\d)",
                                               options: .regularExpression) == nil {
                text = [Self.normalized(matchedSubsection.heading), text].filter { !$0.isEmpty }.joined(separator: " ")
            }
        }
        if text.count > 240 {
            let prefix = String(text.prefix(237))
            let cut = prefix.lastIndex(of: " ") ?? prefix.endIndex
            text = String(prefix[..<cut]) + "…"
        }
        excerpt = text
    }

    // The construction catalog also indexes restarted list items as titles.
    // Their trailing punctuation distinguishes them from sections like 306.1.
    static func itemNumber(_ number: String) -> String? {
        guard number.hasSuffix("."), number.range(of: #"^[0-9]{1,2}(?:\.[0-9]+)+\.$"#,
                                                   options: .regularExpression) != nil else { return nil }
        return String(number.dropLast())
    }

    static func needsParentContext(sectionNumber: String, isParagraph: Bool, title: String = "") -> Bool {
        if itemNumber(sectionNumber) != nil { return true }
        if !isParagraph {
            let label = title.trimmingCharacters(in: .whitespacesAndNewlines)
            let bare = !sectionNumber.isEmpty && label.hasPrefix(sectionNumber)
                ? String(label.dropFirst(sectionNumber.count)) : label
            return ["general", "scope", "applicability", "requirements", "exceptions"].contains(
                bare.trimmingCharacters(in: CharacterSet(charactersIn: ". ")).lowercased())
        }
        return sectionNumber.range(of: #"^(?:[A-Z]+\s+)?(?:\d+-)?[A-Z]?\d{3,}"#,
                                   options: [.regularExpression, .caseInsensitive]) == nil
    }

    private static func removingPrefix(_ prefix: String, from text: String, isSectionNumber: Bool = false) -> String {
        let escaped = NSRegularExpression.escapedPattern(for: prefix)
        let label = isSectionNumber ? #"(?:Section\s+|§+\s*)?"# : ""
        let pattern = #"^(?:(…|\.\.\.)\s*)?"# + label + escaped
            + #"(?![\w(]|[.-]\d)(?:\s*[:;—–-]\s*|\.?(?=\s|$)\s*)"#
        guard let match = text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) else { return text }
        let leading = text.hasPrefix("…") ? "… " : text.hasPrefix("...") ? "... " : ""
        return (leading + text[match.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func normalized(_ value: String) -> String {
        value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
