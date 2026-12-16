#if DEBUG
import CoreNFC
import Foundation
import SwiftData

/// Sample content for App Store screenshots in the Simulator, which has no NFC hardware.
/// Debug builds only, and only when launched with one of these arguments:
///   -demoData   fill Tag History and the saved tag library
///   -demoRead   open the Read tab on a sample NTAG215 result
///   -demoBatch  open Batch Write with a sample CSV partly written
enum DemoData {
    static var isEnabled: Bool { ProcessInfo.processInfo.arguments.contains("-demoData") }
    static var showsReadResult: Bool { ProcessInfo.processInfo.arguments.contains("-demoRead") }
    static var showsBatch: Bool { ProcessInfo.processInfo.arguments.contains("-demoBatch") }

    @MainActor
    static func seed(_ context: ModelContext) {
        guard isEnabled else { return }
        let existing = (try? context.fetchCount(FetchDescriptor<TagHistoryEntry>())) ?? 0
        guard existing == 0 else { return }

        let now = Date()
        let samples: [(TagAction, String, String, String, Bool, String, TimeInterval)] = [
            (.batchWrite, "04 A2 24 1A 6B 2C 80", "https://shop.example.com/p/1018", "Row 18 of 48, verified", true, "", 60),
            (.batchWrite, "04 A2 24 1A 6B 2C 7F", "https://shop.example.com/p/1017", "Row 17 of 48, verified", true, "", 110),
            (.batchWrite, "04 A2 24 1A 6B 2C 7E", "https://shop.example.com/p/1016", "Row 16 of 48, verified", true, "", 160),
            (.batchWrite, "04 A2 24 1A 6B 2C 7D", "https://shop.example.com/p/1015", "Row 15 of 48", false, "The tag is read-only", 230),
            (.read, "04 C5 1E 8A 7F 6D 81", "URI / Link: https://rshamilton.github.io/nfcforge/ (+1 more)", "", true, "", 3_600),
            (.write, "04 C5 1E 8A 7F 6D 81", "Text: Front door spare key is under the planter", "", true, "", 3_900),
            (.duplicate, "04 F1 9B 2A 6E 4C 80", "Contact card (vCard): Alex Rivera", "From \u{201C}Business card\u{201D}", true, "", 90_000),
            (.erase, "E0 04 01 50 A3 B7 C2 D1", "Erased", "", true, "", 92_000),
            (.lock, "04 A2 24 1A 6B 2C 01", "Locked read-only", "", true, "", 180_000),
        ]
        for (action, uid, content, detail, ok, error, age) in samples {
            context.insert(TagHistoryEntry(
                action: action,
                uid: uid,
                tagType: uid.hasPrefix("E0") ? TagFamily.iso15693.rawValue : TagFamily.ultralightOrNTAG.rawValue,
                summary: content.hasPrefix("http") ? "URI / Link: \(content)" : content,
                succeeded: ok,
                detail: ok ? detail : "\(detail). \(error)",
                date: now.addingTimeInterval(-age)
            ))
        }
        context.insert(SavedTag(name: "Business card", scannedTag: readResult))
        context.insert(SavedTag(name: "Office door", scannedTag: readResult))
    }

    static var readResult: ScannedTag {
        let records = [
            NDEFWriter.uri("https://rshamilton.github.io/nfcforge/"),
            NDEFWriter.text("Scan me with NFC Forge"),
        ].compactMap { $0 }.map(NDEFRecordModel.init(payload:))

        var blocks: [Data] = [
            Data([0x04, 0xC5, 0x1E, 0x57]), Data([0x8A, 0x7F, 0x6D, 0x81]),
            Data([0xB9, 0x48, 0x00, 0x00]), Data([0xE1, 0x10, 0x3E, 0x00]),
            Data([0x03, 0x2C, 0xD1, 0x01]),
        ]
        while blocks.count < 135 { blocks.append(Data([0x00, 0x00, 0x00, 0x00])) }
        let dump = TagDump(family: .ultralightOrNTAG, blockSize: 4, blocks: blocks, chipLabel: "NTAG215")

        var details = TagDetails()
        details.versionBytes = Data([0x00, 0x04, 0x04, 0x02, 0x01, 0x00, 0x11, 0x03])
        details.capabilityContainer = Data([0xE1, 0x10, 0x3E, 0x00])
        details.staticLockBytes = Data([0x00, 0x00])
        details.dynamicLockBytes = Data([0x00, 0x00, 0x00])
        details.readCounter = 42

        return ScannedTag(
            uid: "04 C5 1E 8A 7F 6D 81",
            family: .ultralightOrNTAG,
            techDetail: "NTAG215",
            ndefStatus: .readWrite,
            ndefCapacity: 492,
            records: records,
            dump: dump,
            details: details
        )
    }

    static let batchCSV: String = {
        var lines = ["sku,label"]
        for n in 1...48 {
            let sku = 1000 + n
            lines.append("\(sku),Shelf \(["A", "B", "C", "D"][n % 4])\(n)")
        }
        return lines.joined(separator: "\n")
    }()

    @MainActor
    static func fill(_ model: BatchWriteModel) {
        guard showsBatch, !model.hasFile else { return }
        try? model.load(text: batchCSV, fileName: "store-shelf-tags.csv")
        model.templates = [
            BatchRecordTemplate(kind: .url, template: "https://shop.example.com/p/{sku}"),
            BatchRecordTemplate(kind: .text, template: "{label}"),
        ]
        for i in 0..<17 {
            model.markWritten(i, uid: String(format: "04 A2 24 1A 6B 2C %02X", 0x6E + i), verified: true)
        }
        model.currentIndex = 17
    }
}
#endif
