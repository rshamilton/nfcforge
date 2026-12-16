import AppIntents
import CoreNFC
import Foundation

/// Shortcuts actions. Both open NFC Forge, because iOS only lets an app scan NFC tags while
/// it's in the foreground.

struct ReadNFCTagIntent: AppIntent {
    static let title: LocalizedStringResource = "Read NFC Tag"
    static let description = IntentDescription(
        "Scans an NFC tag and returns what's on it: the first link or text record, or the tag's UID if it has no readable content.",
        categoryName: "NFC"
    )
    static let openAppWhenRun = true

    @Parameter(title: "Return", default: .content)
    var output: ReadOutput

    static var parameterSummary: some ParameterSummary {
        Summary("Read an NFC tag and return its \(\.$output)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let nfc = NFCSessionManager()
        switch await TagScanner.scan(using: nfc, alertMessage: "Hold your iPhone near the tag to read it.") {
        case .success(let tag):
            let context = AppModelContainer.shared.mainContext
            TagHistory.log(.read, tag: nfc.lastTag, summary: TagHistory.summary(of: tag.records), result: .success(()), detail: "From Shortcuts", in: context)
            let content = tag.records.lazy.compactMap(\.displayString).first
            let value: String
            switch output {
            case .content: value = content ?? tag.uid
            case .uid: value = tag.uid
            case .allRecords:
                value = tag.records.map { "\($0.kindLabel): \($0.displayString ?? $0.payloadASCII)" }.joined(separator: "\n")
            }
            return .result(value: value, dialog: IntentDialog(stringLiteral: value.isEmpty ? "The tag is empty." : value))
        case .failure(let error):
            throw IntentError.nfc(NFCSessionManager.friendlyMessage(for: error))
        }
    }
}

enum ReadOutput: String, AppEnum {
    case content, uid, allRecords

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Tag Value"
    static let caseDisplayRepresentations: [ReadOutput: DisplayRepresentation] = [
        .content: "Content",
        .uid: "UID",
        .allRecords: "All Records",
    ]
}

struct WriteNFCTagIntent: AppIntent {
    static let title: LocalizedStringResource = "Write to NFC Tag"
    static let description = IntentDescription(
        "Writes a link or text to an NFC tag, replacing what's on it. Blank NTAG tags are formatted automatically.",
        categoryName: "NFC"
    )
    static let openAppWhenRun = true

    @Parameter(title: "Content", inputOptions: String.IntentInputOptions(keyboardType: .URL, capitalizationType: .none))
    var content: String

    @Parameter(title: "Write As", default: .automatic)
    var kind: WriteKind

    static var parameterSummary: some ParameterSummary {
        Summary("Write \(\.$content) to an NFC tag as \(\.$kind)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw IntentError.nfc("There's nothing to write.") }

        let asLink: Bool
        switch kind {
        case .link: asLink = true
        case .text: asLink = false
        case .automatic: asLink = trimmed.contains("://") || BatchWriteModel.looksLikeURL(trimmed)
        }
        let link = trimmed.contains(":") ? trimmed : "https://\(trimmed)"
        guard let record = asLink ? NDEFWriter.uri(link) : NDEFWriter.text(trimmed) else {
            throw IntentError.nfc("That isn't a valid link.")
        }
        let message = NFCNDEFMessage(records: [record])

        let nfc = NFCSessionManager()
        let outcome = await nfc.perform(alertMessage: "Hold your iPhone near the tag to write.", successMessage: "Written") { tag, _ in
            try await NDEFWriter.write(message, to: tag)
        }
        TagHistory.log(.write, tag: nfc.lastTag, summary: TagHistory.summary(of: [record]), result: outcome, detail: "From Shortcuts", in: AppModelContainer.shared.mainContext)
        switch outcome {
        case .success:
            let uid = nfc.lastTag?.uid ?? ""
            return .result(value: uid, dialog: "Written to the tag.")
        case .failure(let error):
            throw IntentError.nfc(NFCSessionManager.friendlyMessage(for: error))
        }
    }
}

enum WriteKind: String, AppEnum {
    case automatic, link, text

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Record Type"
    static let caseDisplayRepresentations: [WriteKind: DisplayRepresentation] = [
        .automatic: "Automatic",
        .link: "Link",
        .text: "Text",
    ]
}

enum IntentError: Error, CustomLocalizedStringResourceConvertible {
    case nfc(String)

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .nfc(let message): return "\(message)"
        }
    }
}

struct NFCForgeShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ReadNFCTagIntent(),
            phrases: [
                "Read an NFC tag with \(.applicationName)",
                "Scan a tag with \(.applicationName)",
            ],
            shortTitle: "Read NFC Tag",
            systemImageName: "wave.3.right"
        )
        AppShortcut(
            intent: WriteNFCTagIntent(),
            phrases: [
                "Write an NFC tag with \(.applicationName)",
            ],
            shortTitle: "Write to NFC Tag",
            systemImageName: "square.and.pencil"
        )
    }
}
