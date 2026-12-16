import Foundation

/// Minimal RFC 4180 CSV reading and writing: quoted fields, escaped quotes (""), commas and
/// line breaks inside quotes, CRLF or LF line endings, and an optional UTF-8 BOM.
enum CSV {
    /// Parses CSV text into rows of fields. Blank lines are dropped.
    static func parse(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        var chars = Array(text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text)
        let separator: Character = isSemicolonSeparated(chars) ? ";" : ","
        // Make sure the last row is flushed.
        if let last = chars.last, !last.isNewline { chars.append("\n") }

        var i = 0
        while i < chars.count {
            let c = chars[i]
            if inQuotes {
                if c == "\"" {
                    if i + 1 < chars.count, chars[i + 1] == "\"" {
                        field.append("\"")
                        i += 1
                    } else {
                        inQuotes = false
                    }
                } else {
                    field.append(c)
                }
            } else {
                if c == "\"" {
                    inQuotes = true
                } else if c == separator {
                    row.append(field)
                    field = ""
                } else if c.isNewline {
                    row.append(field)
                    field = ""
                    if !(row.count == 1 && row[0].trimmingCharacters(in: .whitespaces).isEmpty) {
                        rows.append(row)
                    }
                    row = []
                } else {
                    field.append(c)
                }
            }
            i += 1
        }
        return rows
    }

    /// Spreadsheet apps in many European locales export with ";" instead of ",". Treat the
    /// file as semicolon-separated when its first line has semicolons and no commas.
    private static func isSemicolonSeparated(_ chars: [Character]) -> Bool {
        var sawSemicolon = false
        for c in chars {
            if c.isNewline { break }
            if c == "," { return false }
            if c == ";" { sawSemicolon = true }
        }
        return sawSemicolon
    }

    /// Quotes a field when it contains a comma, quote, or line break. Fields that a
    /// spreadsheet would run as a formula are prefixed with an apostrophe.
    static func escape(_ field: String) -> String {
        var value = field
        if let first = value.first, "=+-@".contains(first), !looksNumeric(value) {
            value = "'" + value
        }
        if value.contains(where: { $0 == "," || $0 == "\"" || $0.isNewline }) {
            return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return value
    }

    static func line(_ fields: [String]) -> String {
        fields.map(escape).joined(separator: ",")
    }

    static func document(header: [String], rows: [[String]]) -> String {
        ([line(header)] + rows.map(line)).joined(separator: "\r\n") + "\r\n"
    }

    private static func looksNumeric(_ value: String) -> Bool {
        Double(value) != nil
    }
}
