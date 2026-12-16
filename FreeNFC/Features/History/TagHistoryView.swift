import SwiftData
import SwiftUI

/// Every tag the app has read, written, duplicated, erased, formatted, or locked, newest
/// first, with search, filters, and CSV export. Stored only on this device.
struct TagHistoryView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \TagHistoryEntry.date, order: .reverse) private var entries: [TagHistoryEntry]
    @AppStorage(TagHistory.enabledKey) private var historyEnabled = true

    @State private var searchText = ""
    @State private var actionFilter: TagAction?
    @State private var failuresOnly = false
    @State private var showingClearConfirm = false

    private var filtered: [TagHistoryEntry] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        return entries.filter { entry in
            if let actionFilter, entry.action != actionFilter { return false }
            if failuresOnly, entry.succeeded { return false }
            guard !query.isEmpty else { return true }
            let compactQuery = query.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: ":", with: "")
            return entry.uid.replacingOccurrences(of: " ", with: "").localizedCaseInsensitiveContains(compactQuery)
                || entry.summary.localizedCaseInsensitiveContains(query)
                || entry.detail.localizedCaseInsensitiveContains(query)
                || entry.tagType.localizedCaseInsensitiveContains(query)
        }
    }

    private var groupedByDay: [(day: Date, entries: [TagHistoryEntry])] {
        let calendar = Calendar.current
        let groups = Dictionary(grouping: filtered) { calendar.startOfDay(for: $0.date) }
        return groups.keys.sorted(by: >).map { ($0, groups[$0] ?? []) }
    }

    private var isFiltering: Bool {
        actionFilter != nil || failuresOnly || !searchText.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        List {
            if !historyEnabled {
                Section {
                    Label("Tag History is turned off. New scans and writes aren't being logged.", systemImage: "pause.circle")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button("Turn On Tag History") { historyEnabled = true }
                }
            }

            if entries.isEmpty {
                ContentUnavailableView(
                    "No Tag History Yet",
                    systemImage: "clock.arrow.circlepath",
                    description: Text("Tags you read, write, duplicate, erase, format, or lock show up here with their UID, time, and result.")
                )
                .listRowBackground(Color.clear)
            } else if filtered.isEmpty {
                ContentUnavailableView.search(text: searchText)
                    .listRowBackground(Color.clear)
            } else {
                summarySection
                ForEach(groupedByDay, id: \.day) { group in
                    Section(group.day.formatted(date: .complete, time: .omitted)) {
                        ForEach(group.entries) { entry in
                            NavigationLink {
                                TagHistoryDetailView(entry: entry)
                            } label: {
                                TagHistoryRow(entry: entry)
                            }
                        }
                        .onDelete { offsets in
                            offsets.map { group.entries[$0] }.forEach(modelContext.delete)
                        }
                    }
                }
            }
        }
        .navigationTitle("Tag History")
        .searchable(text: $searchText, prompt: "UID, content, or tag type")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                filterMenu
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    let rows = filtered
                    ShareLink(
                        item: TagHistory.csvFile(for: rows),
                        preview: SharePreview("Tag History (\(rows.count) entries)")
                    ) {
                        Label(isFiltering ? "Export Filtered (CSV)" : "Export All (CSV)", systemImage: "square.and.arrow.up")
                    }
                    .disabled(rows.isEmpty)

                    Toggle(isOn: $historyEnabled) {
                        Label("Keep Tag History", systemImage: "clock")
                    }

                    Button(role: .destructive) {
                        showingClearConfirm = true
                    } label: {
                        Label("Clear History", systemImage: "trash")
                    }
                    .disabled(entries.isEmpty)
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .accessibilityLabel("More")
                }
            }
        }
        .alert("Clear tag history?", isPresented: $showingClearConfirm) {
            Button("Clear All", role: .destructive) {
                entries.forEach(modelContext.delete)
                FeedbackManager.shared.medium()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This permanently deletes all \(entries.count) entries from this device.")
        }
    }

    private var summarySection: some View {
        let rows = filtered
        let failures = rows.filter { !$0.succeeded }.count
        let uniqueTags = Set(rows.map(\.uid)).count
        return Section {
            HStack {
                stat("\(rows.count)", "Entries")
                Divider()
                stat("\(uniqueTags)", "Unique Tags")
                Divider()
                stat("\(failures)", "Failed", color: failures > 0 ? .red : .secondary)
            }
            .padding(.vertical, 4)
        }
    }

    private func stat(_ value: String, _ label: String, color: Color = .primary) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.title3.weight(.semibold).monospacedDigit()).foregroundStyle(color)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private var filterMenu: some View {
        Menu {
            Picker("Action", selection: $actionFilter) {
                Text("All Actions").tag(TagAction?.none)
                ForEach(TagAction.allCases, id: \.self) { action in
                    Label(action.rawValue, systemImage: action.iconName).tag(TagAction?.some(action))
                }
            }
            Toggle("Failures Only", isOn: $failuresOnly)
        } label: {
            Image(systemName: isFiltering ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                .accessibilityLabel("Filter")
        }
    }
}

struct TagHistoryRow: View {
    let entry: TagHistoryEntry

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: entry.action.iconName)
                .font(.headline)
                .foregroundStyle(entry.succeeded ? Color.accentColor : .red)
                .frame(width: 28)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(entry.action.rawValue).font(.subheadline.weight(.semibold))
                    if !entry.succeeded {
                        Text("Failed")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Color.red.opacity(0.15), in: Capsule())
                            .foregroundStyle(.red)
                    }
                    Spacer()
                    Text(entry.date.formatted(date: .omitted, time: .shortened))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if !entry.summary.isEmpty {
                    Text(entry.summary).font(.caption).lineLimit(2)
                }
                Text(entry.uid.isEmpty ? entry.tagType : entry.uid)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

struct TagHistoryDetailView: View {
    let entry: TagHistoryEntry

    var body: some View {
        List {
            Section {
                LabeledContent("Action", value: entry.action.rawValue)
                LabeledContent("Result", value: entry.succeeded ? "Success" : "Failed")
                LabeledContent("Date", value: entry.date.formatted(date: .abbreviated, time: .standard))
            }
            Section("Tag") {
                LabeledContent("UID") {
                    Text(entry.uid).font(.body.monospaced()).textSelection(.enabled)
                }
                LabeledContent("Type", value: entry.tagType)
                Button {
                    Clipboard.copy(entry.uid)
                } label: {
                    Label("Copy UID", systemImage: "doc.on.doc")
                }
            }
            if !entry.summary.isEmpty {
                Section("Content") {
                    Text(entry.summary).textSelection(.enabled)
                }
            }
            if !entry.detail.isEmpty {
                Section(entry.succeeded ? "Details" : "Error") {
                    Text(entry.detail).textSelection(.enabled)
                }
            }
        }
        .navigationTitle(entry.action.rawValue)
        .navigationBarTitleDisplayMode(.inline)
    }
}
