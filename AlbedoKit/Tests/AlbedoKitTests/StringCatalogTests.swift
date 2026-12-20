import Foundation
import Testing

/// The app's String Catalog (`Albedo/Resources/Localizable.xcstrings`) and
/// its Swift sources, read from the repository so the checks run on Linux
/// and macOS alike.
enum AppSources {
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()

    // Read once and never changed.
    nonisolated(unsafe) static let catalog: [String: Any] = {
        let url = root.appendingPathComponent("Albedo/Resources/Localizable.xcstrings")
        let data = (try? Data(contentsOf: url)) ?? Data()
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        return object?["strings"] as? [String: Any] ?? [:]
    }()

    /// Every Swift file of the app except the Debug-only fixtures.
    static let swiftFiles: [(name: String, text: String)] = {
        let base = root.appendingPathComponent("Albedo")
        let paths = FileManager.default.enumerator(atPath: base.path)?.compactMap { $0 as? String } ?? []
        return paths.filter { $0.hasSuffix(".swift") && !$0.hasSuffix("Fixtures.swift") }.sorted().compactMap { path in
            (try? String(contentsOf: base.appendingPathComponent(path), encoding: .utf8)).map { (path, $0) }
        }
    }()

    /// The strings of one language for a key: one value, or each plural form.
    static func values(_ key: String, _ language: String) -> [String: String]? {
        guard let entry = catalog[key] as? [String: Any],
              let localizations = entry["localizations"] as? [String: Any],
              let localization = localizations[language] as? [String: Any]
        else { return nil }
        if let unit = localization["stringUnit"] as? [String: Any] {
            guard unit["state"] as? String == "translated", let value = unit["value"] as? String else { return nil }
            return ["": value]
        }
        let plural = (localization["variations"] as? [String: Any])?["plural"] as? [String: Any] ?? [:]
        var forms: [String: String] = [:]
        for (form, item) in plural {
            let unit = (item as? [String: Any])?["stringUnit"] as? [String: Any]
            guard unit?["state"] as? String == "translated", let value = unit?["value"] as? String else { return nil }
            forms[form] = value
        }
        return forms.isEmpty ? nil : forms
    }
}

/// Format specifiers of a catalog string as (position, type), positions
/// counted in order for specifiers without one; `%%` is a literal percent.
func placeholders(_ text: String) -> [String] {
    let scalars = Array(text)
    var result: [String] = []
    var index = 0
    var next = 1
    while index < scalars.count {
        guard scalars[index] == "%" else { index += 1; continue }
        var cursor = index + 1
        if cursor < scalars.count, scalars[cursor] == "%" { index = cursor + 1; continue }
        var digits = ""
        while cursor < scalars.count, scalars[cursor].isNumber { digits.append(scalars[cursor]); cursor += 1 }
        var position = next
        if cursor < scalars.count, scalars[cursor] == "$", let number = Int(digits) {
            position = number
            cursor += 1
        } else {
            cursor = index + 1
            next += 1
        }
        var type = ""
        while cursor < scalars.count, "lhqzjt".contains(scalars[cursor]) { type.append(scalars[cursor]); cursor += 1 }
        if cursor < scalars.count { type.append(scalars[cursor]) }
        result.append("\(position):\(type)")
        index = cursor + 1
    }
    return result.sorted()
}

/// A key with every specifier replaced by `{}`, to compare with source literals.
func keyShape(_ key: String) -> String {
    var shape = key.replacingOccurrences(
        of: #"%(\d+\$)?(lld|ld|d|@|f|lf|u|llu)"#, with: "{}", options: .regularExpression
    )
    shape = shape.replacingOccurrences(of: "%%", with: "%")
    return shape
}

struct StringCatalogTests {
    @Test func everyKeyIsTranslatedInBothLanguages() {
        #expect(AppSources.catalog.count > 500)
        var missing: [String] = []
        for key in AppSources.catalog.keys.sorted() {
            for language in ["en", "si"] {
                let values = AppSources.values(key, language) ?? [:]
                if values.isEmpty || values.values.contains(where: \.isEmpty) { missing.append("\(language): \(key)") }
            }
        }
        #expect(missing.isEmpty, "Missing or untranslated: \(missing)")
    }

    @Test func placeholdersMatchTheKeyInBothLanguages() {
        var mismatched: [String] = []
        for key in AppSources.catalog.keys.sorted() {
            let expected = placeholders(key)
            for language in ["en", "si"] {
                for (form, value) in AppSources.values(key, language) ?? [:] where placeholders(value) != expected {
                    mismatched.append("\(language)\(form.isEmpty ? "" : "/\(form)"): \(key) -> \(value)")
                }
            }
        }
        #expect(mismatched.isEmpty, "Placeholders differ: \(mismatched)")
    }

    @Test func pluralsHaveOneAndOtherInBothLanguages() {
        var incomplete: [String] = []
        for key in AppSources.catalog.keys.sorted() {
            let english = AppSources.values(key, "en") ?? [:]
            let sinhala = AppSources.values(key, "si") ?? [:]
            let isPlural = english.keys.contains("other") || sinhala.keys.contains("other")
            if isPlural, Set(english.keys) != ["one", "other"] || Set(sinhala.keys) != ["one", "other"] {
                incomplete.append(key)
            }
        }
        #expect(incomplete.isEmpty, "Plural forms incomplete: \(incomplete)")
    }

    /// Counts the user reads as "n things" are plurals, not a fixed form.
    @Test func countedNounsArePlurals() {
        let counted = #"^%lld (chapters|drafts|words|favorites|pending writer requests|unread chapters)$"#
        let singular = AppSources.catalog.keys.filter {
            $0.range(of: counted, options: .regularExpression) != nil && AppSources.values($0, "en")?["other"] == nil
        }
        #expect(singular.isEmpty, "Use plural variations for \(singular)")
    }

    @Test func sinhalaUsesTheAgreedTerms() {
        let pinned = [
            "Sign in": "ඇතුළු වන්න", "Pen name": "කතෘ නාමය", "Publish": "පළ කරන්න",
            "Enter a title.": "මාතෘකාවක් ඇතුළත් කරන්න."
        ]
        for (key, value) in pinned {
            #expect(AppSources.values(key, "si")?[""] == value, "\(key)")
        }
        // Older or competing spellings of the same terms.
        let avoided = [
            "ප්‍රකාශයට පත්", "ප්‍රකාශිත", "ඇතුළු කරන්න", "ඇතුලු", "පාඨකයින්", "ලේඛකයන්", "කතුවරයා", "සෙවීම් පාඨ",
            "පුරනය"
        ]
        var found: [String] = []
        for key in AppSources.catalog.keys.sorted() {
            for value in (AppSources.values(key, "si") ?? [:]).values {
                found += avoided.filter { value.contains($0) }.map { "\($0) in \(key)" }
            }
        }
        #expect(found.isEmpty, "\(found)")
    }

    @Test func englishSaysNovelNotBookOrManuscript() {
        let words = AppSources.catalog.keys.filter {
            $0.range(of: #"\b(books?|manuscripts?)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
        }
        #expect(words.isEmpty, "\(words)")
    }
}

struct SourceStringTests {
    /// Every localized literal in the app's sources has a catalog entry.
    @Test func theSourcesAreFound() {
        // The checks below would pass on no files at all (the app has 50 today).
        #expect(AppSources.swiftFiles.count >= 40)
        #expect(AppSources.swiftFiles.contains { $0.name == "AppModel.swift" })
    }

    @Test func everyLocalizedLiteralIsInTheCatalog() {
        let shapes = Set(AppSources.catalog.keys.map(keyShape))
        var missing: [String] = []
        for (name, text) in AppSources.swiftFiles {
            for literal in SwiftLiterals.localized(in: text) where !shapes.contains(literal) {
                missing.append("\(name): \(literal)")
            }
        }
        #expect(missing.isEmpty, "Not in the String Catalog: \(missing)")
    }

    /// Text shown as is (`Text(verbatim:)`, `String` labels) must not be
    /// an English literal: user-facing text goes through the catalog.
    @Test func noHardCodedUserFacingText() {
        var found: [String] = []
        for (name, text) in AppSources.swiftFiles {
            for (line, number) in zip(text.split(separator: "\n", omittingEmptySubsequences: false), 1...) {
                let code = line.trimmingCharacters(in: .whitespaces)
                if code.hasPrefix("//") { continue }
                if SwiftLiterals.hasHardCodedText(String(line)) { found.append("\(name):\(number): \(code)") }
            }
        }
        #expect(found.isEmpty, "Hard-coded text: \(found)")
    }

    @Test func theLexerFindsLiteralsAndInterpolations() {
        let source = #"""
            Text("Hello")
            let a = String(localized: "Saved \(time) ago", locale: .app)
            Button("Try again") { }
            let b = String(localized: """
                Line one \
                and \(count) more.
                """)
            Text(verbatim: "Plain English")
            Text(verbatim: "\(count)")
            """#
        #expect(SwiftLiterals.localized(in: source) == ["Hello", "Saved {} ago", "Try again", "Line one and {} more."])
        #expect(SwiftLiterals.hasHardCodedText(#"Text(verbatim: "Plain English")"#))
        #expect(!SwiftLiterals.hasHardCodedText(#"Text(verbatim: "\(count)")"#))
        #expect(!SwiftLiterals.hasHardCodedText(#".accessibilityIdentifier("writer.new")"#))
        #expect(!SwiftLiterals.hasHardCodedText(#"Text(verbatim: "https://…")"#))
        #expect(SwiftLiterals.hasHardCodedText(#"NoticeView(tone: .error, title: "Could not save")"#))
        #expect(!SwiftLiterals.hasHardCodedText(#"GenreField(prompt: "slice-of-life")"#))
        #expect(!SwiftLiterals.hasHardCodedText(#"subtitle: "x y""#))
    }
}

/// A small lexer for the app's string literals.
enum SwiftLiterals {
    /// Calls whose first string literal is a localization key.
    private static let localizedCalls = [
        "String(localized:", "Text(", "Button(", "Label(", "Toggle(", "Section(", "LocalizedStringKey(",
        ".navigationTitle(", ".accessibilityLabel(", ".accessibilityHint(", ".accessibilityValue(", "prompt: Text("
    ]

    /// The keys of localized literals, interpolations as `{}`.
    static func localized(in source: String) -> [String] {
        let text = Array(source)
        var keys: [String] = []
        var index = 0
        while index < text.count {
            if text[index] == "/", index + 1 < text.count, text[index + 1] == "/" {
                while index < text.count, text[index] != "\n" { index += 1 }
                continue
            }
            if text[index] == "\"" {
                let (literal, end) = readLiteral(text, from: index)
                if isLocalizedCall(text, before: index) { keys.append(literal) }
                index = end
                continue
            }
            index += 1
        }
        return keys
    }

    private static func isLocalizedCall(_ text: [Character], before index: Int) -> Bool {
        var start = index
        while start > 0, text[start - 1] == " " || text[start - 1] == "\n" { start -= 1 }
        let prefix = String(text[max(0, start - 40)..<start])
        if prefix.hasSuffix("Text(verbatim:") { return false }
        return localizedCalls.contains { prefix.hasSuffix($0) }
    }

    /// Reads a literal starting at `index` (a `"`): its key and the index after it.
    static func readLiteral(_ text: [Character], from index: Int) -> (String, Int) {
        if index + 2 < text.count, text[index + 1] == "\"", text[index + 2] == "\"" {
            return readMultiline(text, from: index)
        }
        var cursor = index + 1
        var value = ""
        while cursor < text.count, text[cursor] != "\"" {
            if text[cursor] == "\\", cursor + 1 < text.count {
                if text[cursor + 1] == "(" {
                    cursor = skipInterpolation(text, from: cursor + 2)
                    value += "{}"
                    continue
                }
                value += unescape(text[cursor + 1])
                cursor += 2
                continue
            }
            value.append(text[cursor])
            cursor += 1
        }
        return (value, cursor + 1)
    }

    private static func readMultiline(_ text: [Character], from index: Int) -> (String, Int) {
        var cursor = index + 3
        var raw = ""
        while cursor + 2 < text.count, !(text[cursor] == "\"" && text[cursor + 1] == "\"" && text[cursor + 2] == "\"") {
            if text[cursor] == "\\", cursor + 1 < text.count, text[cursor + 1] == "(" {
                cursor = skipInterpolation(text, from: cursor + 2)
                raw += "\u{1}"
                continue
            }
            raw.append(text[cursor])
            cursor += 1
        }
        var lines = raw.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if lines.first?.trimmingCharacters(in: .whitespaces).isEmpty == true { lines.removeFirst() }
        let indent = lines.last.map { $0.prefix { $0 == " " }.count } ?? 0
        if lines.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { lines.removeLast() }
        var value = ""
        for (offset, line) in lines.enumerated() {
            var content = String(line.dropFirst(min(indent, line.prefix { $0 == " " }.count)))
            let continues = content.hasSuffix("\\")
            if continues { content.removeLast() }
            value += content
            if !continues, offset < lines.count - 1 { value += "\n" }
        }
        value = value.replacingOccurrences(of: "\u{1}", with: "{}")
        value = value.replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\'", with: "'")
        return (value, cursor + 3)
    }

    private static func skipInterpolation(_ text: [Character], from start: Int) -> Int {
        var depth = 1
        var cursor = start
        while cursor < text.count, depth > 0 {
            if text[cursor] == "\"" {
                cursor = readLiteral(text, from: cursor).1
                continue
            }
            if text[cursor] == "(" { depth += 1 }
            if text[cursor] == ")" { depth -= 1 }
            cursor += 1
        }
        return cursor
    }

    private static func unescape(_ character: Character) -> String {
        switch character {
        case "n": "\n"
        case "t": "\t"
        default: String(character)
        }
    }

    /// Labels of `String` parameters that views show as is.
    private static let shownLabels = ["text", "title", "message", "label", "detail", "hint", "prompt", "placeholder"]

    /// A line showing an English literal as is: `Text(verbatim: "…")` with
    /// words outside interpolations, or a sentence (words with a space)
    /// passed as a shown `String` argument such as `title: "…"`.
    static func hasHardCodedText(_ line: String) -> Bool {
        if let range = line.range(of: "Text(verbatim: \"") {
            return isEnglish(literal(in: line, at: range.upperBound), sentenceOnly: false)
        }
        for label in shownLabels {
            guard let range = line.range(of: "\(label): \""),
                  range.lowerBound == line.startIndex || !line[line.index(before: range.lowerBound)].isLetter
            else { continue }
            if isEnglish(literal(in: line, at: range.upperBound), sentenceOnly: true) { return true }
        }
        return false
    }

    private static func literal(in line: String, at quoteEnd: String.Index) -> String {
        let start = line.distance(from: line.startIndex, to: quoteEnd) - 1
        return readLiteral(Array(line), from: start).0
    }

    private static func isEnglish(_ literal: String, sentenceOnly: Bool) -> Bool {
        // An address prompt such as "https://…" is not text to translate.
        if literal.contains("://") { return false }
        let words = literal.replacingOccurrences(of: "{}", with: " ")
        guard words.range(of: "[A-Za-z]{2,}", options: .regularExpression) != nil else { return false }
        // Identifiers and examples such as "slice-of-life" have no spaces.
        return !sentenceOnly || words.trimmingCharacters(in: .whitespaces).contains(" ")
    }
}
