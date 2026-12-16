import CoreNFC
import SwiftData
import SwiftUI

struct SettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.openURL) private var openURL
    @Query(sort: \SavedTag.dateSaved, order: .reverse) private var savedTags: [SavedTag]
    @Query(sort: \CommandHistoryEntry.date, order: .reverse) private var commandHistory: [CommandHistoryEntry]
    @Query private var tagHistory: [TagHistoryEntry]
    @AppStorage(TagHistory.enabledKey) private var tagHistoryEnabled = true

    @AppStorage("hapticsEnabled") private var hapticsEnabled: Bool = true
    @AppStorage("soundEnabled") private var soundEnabled: Bool = true
    @AppStorage("autoSaveScans") private var autoSaveScans: Bool = false

    @State private var showingClearSavedConfirm = false
    @State private var showingClearHistoryConfirm = false
    @State private var exportedTagsURL: URL?
    @State private var exportedHistoryURL: URL?
    @State private var toastMessage: String?

    private var appVersion: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(version) (Build \(build))"
    }

    var body: some View {
        List {
            deviceSection
            preferencesSection
            dataManagementSection
            guidesSection
            feedbackSection
            aboutSection
        }
        .navigationTitle("Settings")
        .alert("Clear all saved tags?", isPresented: $showingClearSavedConfirm) {
            Button("Clear All", role: .destructive) {
                savedTags.forEach(modelContext.delete)
                FeedbackManager.shared.medium()
                toastMessage = "Saved tags cleared"
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This will permanently remove all \(savedTags.count) saved tags from your local library.")
        }
        .alert("Clear command history?", isPresented: $showingClearHistoryConfirm) {
            Button("Clear All", role: .destructive) {
                commandHistory.forEach(modelContext.delete)
                FeedbackManager.shared.medium()
                toastMessage = "Command history cleared"
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This will delete all \(commandHistory.count) logged manual transceive entries.")
        }
        .overlay(alignment: .bottom) {
            if let toastMessage {
                StatusBanner(kind: .success, message: toastMessage)
                    .padding()
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .task {
                        try? await Task.sleep(for: .seconds(1.5))
                        self.toastMessage = nil
                    }
            }
        }
        .animation(.easeInOut, value: toastMessage)
        .onAppear {
            prepareExports()
        }
    }

    // MARK: - Sections

    private var deviceSection: some View {
        Section("Hardware & Scanning") {
            HStack {
                Label("NFC Reader Status", systemImage: "wave.3.right.circle.fill")
                    .foregroundStyle(.blue)
                Spacer()
                Text(NFCReaderSession.readingAvailable ? "Ready" : "Unavailable")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(NFCReaderSession.readingAvailable ? .green : .red)
            }
        }
    }

    private var preferencesSection: some View {
        Section("Preferences") {
            Toggle(isOn: $hapticsEnabled) {
                Label("Haptic Feedback", systemImage: "hand.tap.fill")
            }
            .onChange(of: hapticsEnabled) { _, newValue in
                if newValue { FeedbackManager.shared.light() }
            }

            Toggle(isOn: $soundEnabled) {
                Label("Audio Signals", systemImage: "speaker.wave.2.fill")
            }

            Toggle(isOn: $autoSaveScans) {
                Label("Auto-Save Scanned Tags", systemImage: "arrow.down.doc.fill")
            }

            Toggle(isOn: $tagHistoryEnabled) {
                Label("Keep Tag History", systemImage: "clock.arrow.circlepath")
            }
        }
    }

    private var dataManagementSection: some View {
        Section("Data & Storage") {
            NavigationLink {
                TagHistoryView()
            } label: {
                HStack {
                    Label("Tag History", systemImage: "clock.arrow.circlepath")
                    Spacer()
                    Text("\(tagHistory.count)")
                        .foregroundStyle(.secondary)
                }
            }

            HStack {
                Text("Saved Tags")
                Spacer()
                Text("\(savedTags.count)")
                    .foregroundStyle(.secondary)
            }

            if !savedTags.isEmpty, let exportedTagsURL {
                ShareLink(item: exportedTagsURL) {
                    Label("Export Saved Tags (JSON)", systemImage: "square.and.arrow.up")
                }
            }

            Button(role: .destructive) {
                showingClearSavedConfirm = true
            } label: {
                Label("Clear Saved Tags", systemImage: "trash")
            }
            .disabled(savedTags.isEmpty)

            HStack {
                Text("Logged Manual Commands")
                Spacer()
                Text("\(commandHistory.count)")
                    .foregroundStyle(.secondary)
            }

            if !commandHistory.isEmpty, let exportedHistoryURL {
                ShareLink(item: exportedHistoryURL) {
                    Label("Export Commands (CSV)", systemImage: "square.and.arrow.up")
                }
            }

            Button(role: .destructive) {
                showingClearHistoryConfirm = true
            } label: {
                Label("Clear Command History", systemImage: "clock.arrow.circlepath")
            }
            .disabled(commandHistory.isEmpty)
        }
    }

    private var guidesSection: some View {
        Section("Help & Documentation") {
            NavigationLink {
                SupportedTagsDetailView()
            } label: {
                Label("Tag Compatibility & Tech Matrix", systemImage: "cpu")
            }

            NavigationLink {
                SupportHelpView()
            } label: {
                Label("Support & Troubleshooting", systemImage: "questionmark.circle")
            }

            NavigationLink {
                PrivacyPolicyView()
            } label: {
                Label("Privacy Policy", systemImage: "hand.raised.shield")
            }
        }
    }

    private var feedbackSection: some View {
        Section {
            Button {
                openURL(ReviewPrompter.writeReviewURL)
            } label: {
                Label("Rate NFC Forge", systemImage: "star")
            }

            NavigationLink {
                FeedbackView()
            } label: {
                Label("Send Feedback", systemImage: "envelope")
            }

            NavigationLink {
                IssueReportView()
            } label: {
                Label("Report a Bug / Request a Feature", systemImage: "ladybug")
            }
        } header: {
            Text("Feedback")
        } footer: {
            Text("NFC Forge is free and ad-free. Ratings and feedback are the best way to support it.")
        }
    }

    private var aboutSection: some View {
        Section {
            HStack {
                Text("App Version")
                Spacer()
                Text(appVersion)
                    .foregroundStyle(.secondary)
            }

            Button {
                if let url = URL(string: "https://rshamilton.github.io/nfcforge/") {
                    openURL(url)
                }
            } label: {
                Label("NFC Forge Website", systemImage: "globe")
            }

            Button {
                if let url = URL(string: "https://github.com/rshamilton/nfcforge") {
                    openURL(url)
                }
            } label: {
                Label("GitHub Repository", systemImage: "chevron.left.forwardslash.chevron.right")
            }
        } header: {
            Text("About")
        } footer: {
            VStack(alignment: .center, spacing: 4) {
                Text("NFC Forge · Open-Source")
                Text("Zero Ads · Zero Trackers · No Cloud Required")
                Text("© 2026 Ryan Hamilton · MIT License")
            }
            .font(.caption2)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.top, 8)
        }
    }

    private func prepareExports() {
        // Prepare tags JSON export
        if !savedTags.isEmpty {
            let tagModels = savedTags.compactMap { $0.scannedTag }
            if let data = try? JSONEncoder().encode(tagModels) {
                exportedTagsURL = try? FileExport.writeTempFile(data: data, suggestedName: "NFCForge_SavedTags_\(Date().formatted(date: .numeric, time: .omitted)).json")
            }
        } else {
            exportedTagsURL = nil
        }

        // Prepare command history CSV export
        if !commandHistory.isEmpty {
            let csv = CSV.document(
                header: ["Date", "Technology", "Command (Hex)", "Response (Hex)", "Succeeded"],
                rows: commandHistory.map {
                    [$0.date.ISO8601Format(), $0.techLabel, $0.commandHex, $0.responseHex, String($0.succeeded)]
                }
            )
            if let data = csv.data(using: .utf8) {
                exportedHistoryURL = try? FileExport.writeTempFile(data: data, suggestedName: "NFCForge_Commands_\(Date().formatted(date: .numeric, time: .omitted)).csv")
            }
        } else {
            exportedHistoryURL = nil
        }
    }
}
