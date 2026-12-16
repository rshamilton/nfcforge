import CoreNFC
import Foundation
import SwiftUI

/// One record written to every tag in a batch, built from a template such as
/// "https://example.com/item/{id}", where {id} is replaced with that row's "id" column.
struct BatchRecordTemplate: Identifiable, Equatable, Codable {
    enum Kind: String, CaseIterable, Identifiable, Codable {
        case url = "Link / URL"
        case text = "Text"
        case phone = "Phone"
        case email = "Email"
        case sms = "SMS"

        var id: String { rawValue }

        var iconName: String {
            switch self {
            case .url: return "link"
            case .text: return "text.alignleft"
            case .phone: return "phone.fill"
            case .email: return "envelope.fill"
            case .sms: return "message.fill"
            }
        }
    }

    var id = UUID()
    var kind: Kind
    var template: String
}

enum BatchRowStatus: Equatable, Codable {
    case pending
    case written(uid: String, date: Date, verified: Bool, locked: Bool = false)
    case failed(message: String)

    var isWritten: Bool {
        if case .written = self { return true }
        return false
    }
}

enum BatchError: LocalizedError {
    case emptyFile
    case tooManyRows(Int)
    case unknownColumn(String)
    case emptyValue(row: Int, kind: String)
    case invalidURL(row: Int, value: String)
    case verifyFailed(String)
    case alreadyWritten(row: Int)

    var errorDescription: String? {
        switch self {
        case .emptyFile:
            return "That file has no rows. Check that it's a CSV with a header row and at least one data row."
        case .tooManyRows(let max):
            return "That file has more than \(max) rows. Split it into smaller files."
        case .unknownColumn(let name):
            return "There's no column named \u{201C}\(name)\u{201D}. Check the spelling in your template."
        case .emptyValue(let row, let kind):
            return "Row \(row) would write an empty \(kind) record."
        case .invalidURL(let row, let value):
            return "Row \(row) isn't a valid link: \(value)"
        case .verifyFailed(let reason):
            return "Written, but the check afterward didn't match (\(reason)). Write this row again on a fresh tag."
        case .alreadyWritten(let row):
            return "This tag was already written as row \(row) in this batch. Remove it and hold up the next blank tag."
        }
    }
}

/// State for one CSV batch: the parsed file, the record templates, and each row's result.
@MainActor
final class BatchWriteModel: ObservableObject {
    static let maxRows = 10_000

    @Published private(set) var fileName: String?
    @Published private(set) var rawRows: [[String]] = []
    @Published var firstRowIsHeader = true {
        didSet { if oldValue != firstRowIsHeader, !isRestoring { resetStatuses() } }
    }
    @Published var templates: [BatchRecordTemplate] = [] {
        didSet { save() }
    }
    @Published private(set) var statuses: [BatchRowStatus] = [] {
        didSet { save() }
    }
    @Published var currentIndex = 0 {
        didSet { save() }
    }
    /// When the batch on screen was restored from an earlier session, the time it was saved.
    @Published private(set) var restoredFrom: Date?

    private var isRestoring = false

    init() {
        restore()
    }

    // MARK: - Saving progress

    /// Everything needed to pick a batch back up after the app is closed.
    private struct Snapshot: Codable {
        var fileName: String
        var rawRows: [[String]]
        var firstRowIsHeader: Bool
        var templates: [BatchRecordTemplate]
        var statuses: [BatchRowStatus]
        var currentIndex: Int
        var savedAt: Date
    }

    private static var saveURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("batch-in-progress.json")
    }

    private func save() {
        guard !isRestoring, let fileName else { return }
        let snapshot = Snapshot(
            fileName: fileName, rawRows: rawRows, firstRowIsHeader: firstRowIsHeader,
            templates: templates, statuses: statuses, currentIndex: currentIndex, savedAt: Date()
        )
        if let data = try? JSONEncoder().encode(snapshot) {
            try? data.write(to: Self.saveURL, options: [.atomic, .completeFileProtection])
        }
    }

    private func restore() {
        guard let data = try? Data(contentsOf: Self.saveURL),
              let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data) else { return }
        isRestoring = true
        defer { isRestoring = false }
        fileName = snapshot.fileName
        rawRows = snapshot.rawRows
        firstRowIsHeader = snapshot.firstRowIsHeader
        templates = snapshot.templates
        statuses = snapshot.statuses
        currentIndex = min(snapshot.currentIndex, max(0, snapshot.statuses.count - 1))
        restoredFrom = snapshot.savedAt
    }

    // MARK: - File

    var headers: [String] {
        let width = rawRows.map(\.count).max() ?? 0
        if firstRowIsHeader, let first = rawRows.first {
            return (0..<width).map { i in
                let name = i < first.count ? first[i].trimmingCharacters(in: .whitespaces) : ""
                return name.isEmpty ? "Column \(i + 1)" : name
            }
        }
        return (0..<width).map { "Column \($0 + 1)" }
    }

    var dataRows: [[String]] {
        firstRowIsHeader ? Array(rawRows.dropFirst()) : rawRows
    }

    var rowCount: Int { dataRows.count }
    var writtenCount: Int { statuses.filter(\.isWritten).count }
    var failedCount: Int { statuses.filter { if case .failed = $0 { return true } else { return false } }.count }
    var isComplete: Bool { rowCount > 0 && writtenCount == rowCount }
    var hasFile: Bool { fileName != nil }

    func load(url: URL) throws {
        let data = try FileExport.readFile(at: url)
        let text = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .isoLatin1)
            ?? ""
        try load(text: text, fileName: url.lastPathComponent)
    }

    func load(text: String, fileName: String) throws {
        let rows = CSV.parse(text)
        guard !rows.isEmpty else { throw BatchError.emptyFile }
        guard rows.count <= Self.maxRows + 1 else { throw BatchError.tooManyRows(Self.maxRows) }
        isRestoring = true
        self.rawRows = rows
        self.fileName = fileName
        restoredFrom = nil
        // Guess whether row 1 is a header: it is unless it already looks like data (a link).
        let first = rows[0]
        firstRowIsHeader = rows.count > 1 && !first.contains { Self.looksLikeURL($0) }
        templates = defaultTemplates()
        isRestoring = false
        resetStatuses()
    }

    func clearFile() {
        isRestoring = true
        defer { isRestoring = false }
        try? FileManager.default.removeItem(at: Self.saveURL)
        restoredFrom = nil
        fileName = nil
        rawRows = []
        templates = []
        statuses = []
        currentIndex = 0
    }

    func resetStatuses() {
        statuses = Array(repeating: .pending, count: rowCount)
        currentIndex = 0
    }

    /// Suggests templates from the header names: a URL-ish column becomes a link record,
    /// otherwise the first column is written as a link or text depending on what it holds.
    private func defaultTemplates() -> [BatchRecordTemplate] {
        let names = headers
        let lower = names.map { $0.lowercased() }
        let sample = dataRows.first ?? []

        if let i = lower.firstIndex(where: { ["url", "link", "uri", "website", "href"].contains($0) })
            ?? sample.firstIndex(where: Self.looksLikeURL) {
            return [BatchRecordTemplate(kind: .url, template: placeholder(for: i))]
        }
        if let i = lower.firstIndex(where: { ["phone", "tel", "telephone", "mobile"].contains($0) }) {
            return [BatchRecordTemplate(kind: .phone, template: placeholder(for: i))]
        }
        if let i = lower.firstIndex(where: { ["email", "e-mail", "mail"].contains($0) }) {
            return [BatchRecordTemplate(kind: .email, template: placeholder(for: i))]
        }
        if let i = lower.firstIndex(where: { ["text", "note", "message", "content", "value"].contains($0) }) {
            return [BatchRecordTemplate(kind: .text, template: placeholder(for: i))]
        }
        return [BatchRecordTemplate(kind: .text, template: names.isEmpty ? "" : placeholder(for: 0))]
    }

    func placeholder(for column: Int) -> String {
        firstRowIsHeader ? "{\(headers[column])}" : "{\(column + 1)}"
    }

    // MARK: - Records

    /// Fills a template for one data row. Placeholders are a column name in braces
    /// (case-insensitive), a 1-based column number such as {2}, or {#} for the row number.
    func render(_ template: String, rowIndex: Int) throws -> String {
        let row = dataRows[rowIndex]
        let names = headers.map { $0.lowercased() }
        var output = ""
        var rest = Substring(template)
        while let open = rest.firstIndex(of: "{") {
            output += rest[..<open]
            guard let close = rest[open...].firstIndex(of: "}") else {
                output += rest[open...]
                rest = ""
                break
            }
            let key = rest[rest.index(after: open)..<close].trimmingCharacters(in: .whitespaces)
            if key == "#" {
                output += String(rowIndex + 1)
            } else if let n = Int(key), n >= 1, n <= names.count {
                output += n - 1 < row.count ? row[n - 1] : ""
            } else if let i = names.firstIndex(of: key.lowercased()) {
                output += i < row.count ? row[i] : ""
            } else {
                throw BatchError.unknownColumn(key)
            }
            rest = rest[rest.index(after: close)...]
        }
        output += rest
        return output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func payloads(forRow rowIndex: Int) throws -> [NFCNDEFPayload] {
        let rowNumber = rowIndex + 1
        return try templates.map { template in
            let value = try render(template.template, rowIndex: rowIndex)
            guard !value.isEmpty else {
                throw BatchError.emptyValue(row: rowNumber, kind: template.kind.rawValue.lowercased())
            }
            let payload: NFCNDEFPayload?
            switch template.kind {
            case .text:
                payload = NDEFWriter.text(value)
            case .url:
                let lower = value.lowercased()
                let hasScheme = value.contains("://")
                    || ["mailto:", "tel:", "sms:", "geo:", "facetime:", "maps:"].contains { lower.hasPrefix($0) }
                let link = hasScheme ? value : "https://\(value)"
                guard let url = URL(string: link), url.scheme != nil,
                      hasScheme || url.host?.contains(".") == true else {
                    throw BatchError.invalidURL(row: rowNumber, value: value)
                }
                payload = NDEFWriter.uri(link)
            case .phone:
                let digits = value.filter { $0.isNumber || $0 == "+" }
                guard !digits.isEmpty else { throw BatchError.emptyValue(row: rowNumber, kind: "phone") }
                payload = NDEFWriter.uri("tel:\(digits)")
            case .email:
                payload = NDEFWriter.uri("mailto:\(value.replacingOccurrences(of: " ", with: ""))")
            case .sms:
                let digits = value.filter { $0.isNumber || $0 == "+" }
                guard !digits.isEmpty else { throw BatchError.emptyValue(row: rowNumber, kind: "SMS") }
                payload = NDEFWriter.uri("sms:\(digits)")
            }
            guard let payload else { throw BatchError.invalidURL(row: rowNumber, value: value) }
            return payload
        }
    }

    func message(forRow rowIndex: Int) throws -> NFCNDEFMessage {
        NFCNDEFMessage(records: try payloads(forRow: rowIndex))
    }

    /// Size of the largest row's message, to warn before starting if some rows won't fit.
    func largestMessageBytes() -> Int {
        (0..<rowCount).compactMap { try? message(forRow: $0).length }.max() ?? 0
    }

    /// First row whose records can't be built, with the reason.
    func firstInvalidRow() -> (row: Int, message: String)? {
        for i in 0..<rowCount {
            do { _ = try payloads(forRow: i) } catch {
                return (i, error.localizedDescription)
            }
        }
        return nil
    }

    // MARK: - Progress

    func rowWritten(toUID uid: String) -> Int? {
        statuses.firstIndex { if case .written(let u, _, _, _) = $0 { return u == uid } else { return false } }
    }

    func markWritten(_ index: Int, uid: String, verified: Bool, locked: Bool = false) {
        guard statuses.indices.contains(index) else { return }
        statuses[index] = .written(uid: uid, date: Date(), verified: verified, locked: locked)
    }

    func markFailed(_ index: Int, message: String) {
        guard statuses.indices.contains(index) else { return }
        statuses[index] = .failed(message: message)
    }

    func markPending(_ index: Int) {
        guard statuses.indices.contains(index) else { return }
        statuses[index] = .pending
    }

    /// The next row that hasn't been written, starting after `index` and wrapping around.
    func nextPendingIndex(after index: Int) -> Int? {
        guard rowCount > 0 else { return nil }
        for offset in 1...rowCount {
            let i = (index + offset) % rowCount
            if !statuses[i].isWritten { return i }
        }
        return nil
    }

    // MARK: - Export

    func resultsFile() -> CSVExportFile {
        let base = (fileName as NSString?)?.deletingPathExtension ?? "Batch"
        let rows: [[String]] = dataRows.enumerated().map { index, row in
            var fields = row + Array(repeating: "", count: max(0, headers.count - row.count))
            switch statuses[index] {
            case .pending:
                fields += ["Not written", "", "", ""]
            case .written(let uid, let date, let verified, let locked):
                let status = ["Written", verified ? "verified" : nil, locked ? "locked" : nil].compactMap { $0 }.joined(separator: " + ")
                fields += [status, uid, date.ISO8601Format(), ""]
            case .failed(let message):
                fields += ["Failed", "", "", message]
            }
            return fields
        }
        return CSVExportFile(
            fileName: "\(base)-results.csv",
            header: headers + ["NFC Forge Status", "Tag UID", "Written At", "Error"],
            rows: rows
        )
    }

    static let sampleFile = CSVExportFile(
        fileName: "NFCForge-batch-template.csv",
        header: ["id", "url", "label"],
        rows: [
            ["1001", "https://example.com/item/1001", "Front door"],
            ["1002", "https://example.com/item/1002", "Back door"],
            ["1003", "https://example.com/item/1003", "Garage"]
        ]
    )

    static func looksLikeURL(_ value: String) -> Bool {
        let v = value.trimmingCharacters(in: .whitespaces).lowercased()
        return v.hasPrefix("http://") || v.hasPrefix("https://") || v.hasPrefix("www.")
    }
}

/// Reads the tag back after a write and checks every record matches what was sent.
enum BatchVerifier {
    static func verify(_ expected: NFCNDEFMessage, on tag: NFCTag) async throws {
        let actual = try await ndefTag(from: tag).readNDEF()
        guard actual.records.count == expected.records.count else {
            throw BatchError.verifyFailed("expected \(expected.records.count) record(s), found \(actual.records.count)")
        }
        for (index, (a, e)) in zip(actual.records, expected.records).enumerated() {
            guard a.typeNameFormat == e.typeNameFormat, a.type == e.type, a.payload == e.payload else {
                throw BatchError.verifyFailed("record \(index + 1) differs")
            }
        }
    }
}
