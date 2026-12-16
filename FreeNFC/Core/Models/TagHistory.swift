import CoreNFC
import Foundation
import SwiftData

/// What was done to a tag, for the Tag History log.
enum TagAction: String, CaseIterable, Codable {
    case read = "Read"
    case write = "Write"
    case batchWrite = "Batch Write"
    case duplicate = "Duplicate"
    case erase = "Erase"
    case format = "Format"
    case lock = "Lock"

    var iconName: String {
        switch self {
        case .read: return "doc.text.magnifyingglass"
        case .write: return "square.and.pencil"
        case .batchWrite: return "square.stack.3d.down.right"
        case .duplicate: return "doc.on.doc"
        case .erase: return "eraser"
        case .format: return "sparkles.rectangle.stack"
        case .lock: return "lock"
        }
    }
}

/// One entry in the Tag History log: every tag the app read, wrote, duplicated, erased,
/// formatted, or locked, whether it worked or not. Stored only on this device.
@Model
final class TagHistoryEntry {
    var date: Date
    var actionRawValue: String
    var uid: String
    var tagType: String
    /// Short human-readable description of the content, e.g. "URL: https://example.com".
    var summary: String
    var succeeded: Bool
    /// Error message for failures, or extra detail such as "Row 12 of 50, verified".
    var detail: String

    init(action: TagAction, uid: String, tagType: String, summary: String, succeeded: Bool, detail: String = "", date: Date = Date()) {
        self.date = date
        self.actionRawValue = action.rawValue
        self.uid = uid
        self.tagType = tagType
        self.summary = summary
        self.succeeded = succeeded
        self.detail = detail
    }

    var action: TagAction { TagAction(rawValue: actionRawValue) ?? .read }
}

/// The UID and chip type of the tag an NFC session connected to.
struct TagIdentity: Equatable {
    let uid: String
    let family: TagFamily

    init(uid: String, family: TagFamily) {
        self.uid = uid
        self.family = family
    }

    init(_ tag: NFCTag) {
        self.uid = TagFamilyResolver.uidData(for: tag).hexString
        self.family = TagFamilyResolver.family(for: tag)
    }
}

@MainActor
enum TagHistory {
    static let enabledKey = "tagHistoryEnabled"

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }

    /// Logs an action against the tag a session connected to. Does nothing when there was no
    /// tag (the user cancelled before holding one up) or when the log is turned off.
    static func log(
        _ action: TagAction,
        tag: TagIdentity?,
        summary: String,
        result: Result<Void, Error>,
        detail: String = "",
        in context: ModelContext
    ) {
        guard isEnabled, let tag else { return }
        let succeeded: Bool
        var detailText = detail
        switch result {
        case .success:
            succeeded = true
        case .failure(let error):
            succeeded = false
            let message = NFCSessionManager.friendlyMessage(for: error)
            detailText = detailText.isEmpty ? message : "\(detailText). \(message)"
        }
        context.insert(TagHistoryEntry(
            action: action,
            uid: tag.uid,
            tagType: tag.family.rawValue,
            summary: summary,
            succeeded: succeeded,
            detail: detailText
        ))
    }

    /// One-line description of a set of records, e.g. "URL: https://… (+1 more)".
    static func summary(of records: [NDEFRecordModel]) -> String {
        guard let first = records.first(where: { $0.typeNameFormat != .empty }) else { return "Empty" }
        var text = "\(first.kindLabel): \(first.displayString ?? first.payloadASCII)"
        if text.count > 120 { text = String(text.prefix(117)) + "\u{2026}" }
        let others = records.filter { $0.typeNameFormat != .empty }.count - 1
        if others > 0 { text += " (+\(others) more)" }
        return text
    }

    static func summary(of payloads: [NFCNDEFPayload]) -> String {
        summary(of: payloads.map { NDEFRecordModel(payload: $0) })
    }

    static func csvFile(for entries: [TagHistoryEntry]) -> CSVExportFile {
        CSVExportFile(
            fileName: csvFileName(),
            header: ["Date", "Action", "Result", "UID", "Tag Type", "Content", "Detail"],
            rows: entries.map {
                [
                    $0.date.ISO8601Format(),
                    $0.actionRawValue,
                    $0.succeeded ? "Success" : "Failed",
                    $0.uid,
                    $0.tagType,
                    $0.summary,
                    $0.detail
                ]
            }
        )
    }

    static func csvFileName() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return "NFCForge-TagHistory-\(formatter.string(from: Date())).csv"
    }
}
