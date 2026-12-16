import CoreTransferable
import UniformTypeIdentifiers

/// A CSV file for ShareLink. The CSV text is only assembled when the user actually shares it.
struct CSVExportFile: Transferable {
    let fileName: String
    let header: [String]
    let rows: [[String]]

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .commaSeparatedText) { file in
            Data(CSV.document(header: file.header, rows: file.rows).utf8)
        }
        .suggestedFileName { $0.fileName }
    }
}
