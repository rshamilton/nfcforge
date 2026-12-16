import CoreNFC
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Writes one CSV row per tag: pick a file, choose what each tag gets (with {column}
/// placeholders), then tap through the stack of blank tags with a live counter. Each tag is
/// read back after writing to verify it, and the results can be exported as CSV.
struct BatchWriteView: View {
    @EnvironmentObject private var nfc: NFCSessionManager
    @Environment(\.modelContext) private var modelContext
    @StateObject private var model = BatchWriteModel()

    @AppStorage("batch.verifyAfterWrite") private var verifyAfterWrite = true
    @AppStorage("batch.autoContinue") private var autoContinue = true
    @AppStorage("batch.blockRepeats") private var blockRepeats = true
    /// Deliberately not remembered between launches: locking is permanent.
    @State private var lockAfterWrite = false
    @State private var showingLockConfirm = false
    @State private var showingCloseConfirm = false

    @State private var showingImporter = false
    @State private var errorMessage: String?
    @State private var lastResult: String?
    @State private var isRunning = false
    @State private var stopRequested = false
    @State private var showingResetConfirm = false
    @State private var showingRows = false

    var body: some View {
        List {
            if model.hasFile {
                fileSection
                templatesSection
                previewSection
                optionsSection
                rowsSection
            } else {
                introSection
            }
        }
        .navigationTitle("Batch Write")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            if model.hasFile { bottomBar }
        }
        .fileImporter(isPresented: $showingImporter, allowedContentTypes: [.commaSeparatedText, .plainText, .text]) { result in
            switch result {
            case .success(let url):
                do {
                    try model.load(url: url)
                    errorMessage = nil
                    lastResult = nil
                } catch {
                    errorMessage = error.localizedDescription
                }
            case .failure(let error):
                errorMessage = error.localizedDescription
            }
        }
        .confirmationDialog("Lock every tag after writing?", isPresented: $showingLockConfirm, titleVisibility: .visible) {
            Button("Lock Tags Permanently", role: .destructive) { lockAfterWrite = true }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Each tag becomes read-only right after it's written and verified. This can't be undone, and the tag can never be changed again.")
        }
        .alert("Close this batch?", isPresented: $showingCloseConfirm) {
            Button("Close Batch", role: .destructive) {
                model.clearFile()
                lastResult = nil
                errorMessage = nil
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Its progress (\(model.writtenCount) of \(model.rowCount) written) is discarded. Export the results first if you need them.")
        }
        .alert("Start over?", isPresented: $showingResetConfirm) {
            Button("Reset Progress", role: .destructive) {
                model.resetStatuses()
                lastResult = nil
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Marks all \(model.rowCount) rows as not written. Tags you already wrote aren't changed.")
        }
        .onDisappear { stopRequested = true }
        #if DEBUG
        .onAppear { DemoData.fill(model) }
        #endif
    }

    // MARK: - Sections

    private var introSection: some View {
        Group {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    Image(systemName: "square.stack.3d.down.right")
                        .font(.largeTitle)
                        .foregroundStyle(Color.accentColor)
                    Text("Write a different value to every tag")
                        .font(.headline)
                    Text("Import a CSV with one row per tag, such as a list of links, serial numbers, or contact details. NFC Forge counts you through the stack, checks each tag after writing it, and won't write the same tag twice.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 6)

                PrimaryActionRow(title: "Choose CSV File", systemImage: "doc.badge.plus") {
                    showingImporter = true
                }
            }

            if let errorMessage {
                Section { StatusBanner(kind: .error, message: errorMessage) }
                    .listRowBackground(Color.clear)
            }

            Section {
                Text("id,url,label\n1001,https://example.com/item/1001,Front door\n1002,https://example.com/item/1002,Back door")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                ShareLink(item: BatchWriteModel.sampleFile, preview: SharePreview("Batch template CSV")) {
                    Label("Save Example CSV", systemImage: "square.and.arrow.down")
                }
            } header: {
                Text("Example File")
            } footer: {
                Text("The first row names the columns. Export from Numbers, Excel, or Google Sheets as CSV. Up to \(BatchWriteModel.maxRows.formatted()) rows.")
            }
        }
    }

    private var fileSection: some View {
        Section {
            if let restoredFrom = model.restoredFrom {
                Label("Picked up where you left off \(restoredFrom.formatted(.relative(presentation: .named))).", systemImage: "arrow.uturn.forward.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            LabeledContent("File", value: model.fileName ?? "")
            LabeledContent("Rows", value: "\(model.rowCount)")
            LabeledContent("Columns", value: model.headers.joined(separator: ", "))
            Toggle("First Row Is Column Names", isOn: $model.firstRowIsHeader)
                .disabled(isRunning)
            Button {
                showingImporter = true
            } label: {
                Label("Choose a Different File", systemImage: "doc.badge.arrow.up")
            }
            .disabled(isRunning)
            Button(role: .destructive) {
                showingCloseConfirm = true
            } label: {
                Label("Close Batch", systemImage: "xmark.circle")
            }
            .disabled(isRunning)
        } header: {
            Text("CSV File")
        }
    }

    private var templatesSection: some View {
        Section {
            ForEach($model.templates) { $template in
                VStack(alignment: .leading, spacing: 8) {
                    Picker(selection: $template.kind) {
                        ForEach(BatchRecordTemplate.Kind.allCases) { kind in
                            Label(kind.rawValue, systemImage: kind.iconName).tag(kind)
                        }
                    } label: {
                        Text("Record Type")
                    }
                    TextField("e.g. https://example.com/{id}", text: $template.template, axis: .vertical)
                        .font(.body.monospaced())
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(Array(model.headers.enumerated()), id: \.offset) { index, name in
                                Button(name) {
                                    template.template += model.placeholder(for: index)
                                }
                                .font(.caption)
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }
                        }
                    }
                }
                .padding(.vertical, 4)
                .disabled(isRunning)
            }
            .onDelete { offsets in
                guard model.templates.count > offsets.count else { return }
                model.templates.remove(atOffsets: offsets)
            }

            if model.templates.count < 4 {
                Button {
                    model.templates.append(BatchRecordTemplate(kind: .text, template: ""))
                } label: {
                    Label("Add Another Record", systemImage: "plus.circle")
                }
                .disabled(isRunning)
            }
        } header: {
            Text("What Each Tag Gets")
        } footer: {
            Text("Tap a column name to insert it. {#} inserts the row number. Each tag gets every record listed here, filled in from its own row.")
        }
    }

    @ViewBuilder
    private var previewSection: some View {
        let index = model.currentIndex
        Section {
            if model.rowCount == 0 {
                Text("No data rows.").foregroundStyle(.secondary)
            } else {
                switch Result(catching: { try model.payloads(forRow: index) }) {
                case .success(let payloads):
                    let records = payloads.map { NDEFRecordModel(payload: $0) }
                    ForEach(records) { record in
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(record.kindLabel).font(.caption).foregroundStyle(.secondary)
                                Text(record.displayString ?? record.payloadASCII).font(.subheadline).lineLimit(3)
                            }
                        } icon: {
                            Image(systemName: record.iconName)
                        }
                    }
                    let bytes = NFCNDEFMessage(records: payloads).length
                    sizeBadges(bytes: bytes)
                case .failure(let error):
                    StatusBanner(kind: .error, message: error.localizedDescription)
                        .listRowBackground(Color.clear)
                }
            }
        } header: {
            Text(model.rowCount == 0 ? "Preview" : "Next Tag: Row \(index + 1)")
        }
    }

    private func sizeBadges(bytes: Int) -> some View {
        let largest = model.largestMessageBytes()
        return VStack(alignment: .leading, spacing: 6) {
            Text("This row: \(bytes) bytes · Largest row: \(largest) bytes")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                fitBadge("NTAG213", capacity: 137, bytes: largest)
                fitBadge("NTAG215", capacity: 496, bytes: largest)
                fitBadge("NTAG216", capacity: 868, bytes: largest)
            }
        }
        .padding(.vertical, 2)
    }

    private func fitBadge(_ name: String, capacity: Int, bytes: Int) -> some View {
        let fits = bytes <= capacity
        return Label(name, systemImage: fits ? "checkmark" : "xmark")
            .font(.system(size: 10, weight: .semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background((fits ? Color.green : Color.red).opacity(0.15), in: Capsule())
            .foregroundStyle(fits ? Color.green : Color.red)
    }

    private var optionsSection: some View {
        Section {
            Toggle(isOn: $verifyAfterWrite) {
                Label("Verify After Writing", systemImage: "checkmark.shield")
            }
            Toggle(isOn: $autoContinue) {
                Label("Go Straight to the Next Tag", systemImage: "forward")
            }
            Toggle(isOn: $blockRepeats) {
                Label("Don't Write the Same Tag Twice", systemImage: "nosign")
            }
            Toggle(isOn: Binding(
                get: { lockAfterWrite },
                set: { newValue in
                    if newValue { showingLockConfirm = true } else { lockAfterWrite = false }
                }
            )) {
                Label("Lock Each Tag After Writing", systemImage: "lock")
            }
            .tint(.red)
            .disabled(isRunning)
        } header: {
            Text("Options")
        } footer: {
            Text("Verify reads each tag back and compares it byte for byte. Going straight to the next tag opens the scanner again right after each success, so you can work through a stack without tapping. Locking makes each tag permanently read-only and is off every time you open Batch Write.")
        }
    }

    private var rowsSection: some View {
        Section {
            DisclosureGroup(isExpanded: $showingRows) {
                ForEach(Array(model.dataRows.prefix(500).enumerated()), id: \.offset) { index, row in
                    Button {
                        model.currentIndex = index
                    } label: {
                        rowLabel(index: index, row: row)
                    }
                    .disabled(isRunning)
                    .contextMenu {
                        if model.statuses[index] != .pending {
                            Button("Mark as Not Written") { model.markPending(index) }
                        }
                    }
                }
                if model.rowCount > 500 {
                    Text("Showing the first 500 rows. Export results to see them all.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } label: {
                Text("All Rows")
            }

            if model.writtenCount > 0 || model.failedCount > 0 {
                ShareLink(item: model.resultsFile(), preview: SharePreview("Batch results")) {
                    Label("Export Results (CSV)", systemImage: "square.and.arrow.up")
                }
                Button(role: .destructive) {
                    showingResetConfirm = true
                } label: {
                    Label("Reset Progress", systemImage: "arrow.counterclockwise")
                }
                .disabled(isRunning)
            }
        } footer: {
            Text("Tap a row to write it next. The results file adds each row's status and the UID of the tag it went on.")
        }
    }

    private func rowLabel(index: Int, row: [String]) -> some View {
        HStack(spacing: 10) {
            statusIcon(model.statuses[index])
            Text("\(index + 1)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(minWidth: 28, alignment: .trailing)
            Text(row.joined(separator: " · "))
                .font(.subheadline)
                .lineLimit(1)
                .foregroundStyle(.primary)
            Spacer()
            if index == model.currentIndex {
                Image(systemName: "arrowtriangle.left.fill")
                    .font(.caption2)
                    .foregroundStyle(Color.accentColor)
            }
        }
    }

    @ViewBuilder
    private func statusIcon(_ status: BatchRowStatus) -> some View {
        switch status {
        case .pending:
            Image(systemName: "circle").foregroundStyle(.tertiary)
        case .written(_, _, let verified, let locked):
            Image(systemName: locked ? "lock.fill" : verified ? "checkmark.seal.fill" : "checkmark.circle.fill").foregroundStyle(.green)
        case .failed:
            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red)
        }
    }

    // MARK: - Bottom bar

    private var bottomBar: some View {
        VStack(spacing: 10) {
            if let errorMessage {
                StatusBanner(kind: .error, message: errorMessage)
            } else if let lastResult {
                StatusBanner(kind: .success, message: lastResult)
            }

            HStack(alignment: .firstTextBaseline) {
                Text("\(model.writtenCount)")
                    .font(.system(.largeTitle, design: .rounded).weight(.bold).monospacedDigit())
                    .contentTransition(.numericText())
                Text("of \(model.rowCount) written")
                    .font(.headline)
                    .foregroundStyle(.secondary)
                Spacer()
                if model.failedCount > 0 {
                    Label("\(model.failedCount)", systemImage: "exclamationmark.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.red)
                }
            }
            ProgressView(value: Double(model.writtenCount), total: Double(max(model.rowCount, 1)))
                .tint(model.isComplete ? .green : .accentColor)

            if isRunning && autoContinue {
                Button(role: .destructive) {
                    stopRequested = true
                    nfc.cancel()
                } label: {
                    Label("Stop", systemImage: "stop.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            } else if model.isComplete {
                Label("All \(model.rowCount) tags written", systemImage: "checkmark.circle.fill")
                    .font(.headline)
                    .foregroundStyle(.green)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
            } else {
                PrimaryActionButton(
                    title: "Write Row \(model.currentIndex + 1)",
                    systemImage: "wave.3.right.circle.fill",
                    isBusy: nfc.isScanning,
                    isEnabled: model.rowCount > 0 && (try? model.payloads(forRow: model.currentIndex)) != nil
                ) {
                    Task { await run() }
                }
            }
        }
        .padding(.horizontal)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(.ultraThinMaterial)
        .animation(.default, value: model.writtenCount)
    }

    // MARK: - Writing

    private func run() async {
        guard !isRunning else { return }
        isRunning = true
        stopRequested = false
        errorMessage = nil
        defer { isRunning = false }

        let startCount = model.writtenCount
        while !stopRequested {
            let step = await writeCurrentRow()
            guard autoContinue, !stopRequested else { break }
            switch step {
            case .written:
                guard let next = model.nextPendingIndex(after: model.currentIndex) else { break }
                model.currentIndex = next
            case .sameTagAgain:
                break // Scan again for the same row once the finished tag is moved away.
            case .stop:
                break
            }
            if step == .stop || (step == .written && model.isComplete) { break }
            // Give the user a moment to take the finished tag away and the system sheet time
            // to close before it opens again for the next one.
            try? await Task.sleep(for: .seconds(1.2))
        }

        if model.writtenCount - startCount >= 5 || model.isComplete {
            ReviewPrompter.recordSuccess(.majorSuccess)
        }
    }

    private enum Step { case written, sameTagAgain, stop }

    /// Writes the current row to one tag.
    private func writeCurrentRow() async -> Step {
        let index = model.currentIndex
        let total = model.rowCount
        let message: NFCNDEFMessage
        do {
            message = try model.message(forRow: index)
        } catch {
            errorMessage = error.localizedDescription
            return .stop
        }
        let verify = verifyAfterWrite
        let lock = lockAfterWrite
        let blockRepeats = blockRepeats
        let model = model
        let doneText = ["Row \(index + 1) written", verify ? "verified" : nil, lock ? "locked" : nil]
            .compactMap { $0 }.joined(separator: ", ")

        let outcome = await nfc.perform(
            alertMessage: "Tag \(index + 1) of \(total): hold your iPhone near a blank tag.",
            successMessage: doneText
        ) { tag, _ in
            let identity = TagIdentity(tag)
            if blockRepeats, let row = model.rowWritten(toUID: identity.uid) {
                throw BatchError.alreadyWritten(row: row + 1)
            }
            try await NDEFWriter.write(message, to: tag)
            if verify {
                try await BatchVerifier.verify(message, on: tag)
            }
            if lock {
                try await ndefTag(from: tag).writeLock()
            }
        }

        let detail = "Row \(index + 1) of \(total)" + (verify ? ", verified" : "") + (lock ? ", locked" : "")
        switch outcome {
        case .success:
            FeedbackManager.shared.success()
            let uid = nfc.lastTag?.uid ?? ""
            model.markWritten(index, uid: uid, verified: verify, locked: lock)
            lastResult = doneText + (uid.isEmpty ? "." : " (\(uid)).")
            errorMessage = nil
            TagHistory.log(.batchWrite, tag: nfc.lastTag, summary: TagHistory.summary(of: message.records), result: .success(()), detail: detail, in: modelContext)
            if !autoContinue, let next = model.nextPendingIndex(after: index) {
                model.currentIndex = next
            }
            return .written
        case .failure(let error):
            if stopRequested || NFCSessionManager.isUserCancellation(error) {
                stopRequested = true
                return .stop
            }
            let text = NFCSessionManager.friendlyMessage(for: error)
            errorMessage = text
            if case BatchError.alreadyWritten = error {
                // Not a failure of this row: the finished tag was still on the phone.
                FeedbackManager.shared.warning()
                return .sameTagAgain
            }
            FeedbackManager.shared.error()
            // Only count it against the row if a tag was actually touched.
            if nfc.lastTag != nil {
                model.markFailed(index, message: text)
            }
            TagHistory.log(.batchWrite, tag: nfc.lastTag, summary: TagHistory.summary(of: message.records), result: .failure(error), detail: detail, in: modelContext)
            return .stop
        }
    }
}
