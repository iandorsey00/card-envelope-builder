import BuilderCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class AddressBookSession: ObservableObject {
    @Published private(set) var book = AddressBook()
    @Published private(set) var loadError: String?
    private let store: AddressBookStore

    init(store: AddressBookStore = .local) {
        self.store = store
        reload()
    }

    func reload() {
        do {
            book = try store.load()
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
    }

    @discardableResult
    func change<Result>(_ edit: (inout AddressBook) throws -> Result) throws -> Result {
        var updated = try store.load()
        let result = try edit(&updated)
        try store.save(updated)
        book = updated
        loadError = nil
        return result
    }
}

struct OpenAddressBook: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Address Book…") { openWindow(id: "address-book") }
    }
}

struct SavedAddressRow: View {
    let entry: SavedAddress

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(entry.address.name).font(WorkspaceType.label)
            Text(entry.address.detail)
                .font(WorkspaceType.secondary)
                .foregroundStyle(WorkspaceColor.muted)
                .lineLimit(1)
            if entry.needsReview {
                Label("Needs review", systemImage: "exclamationmark.triangle")
                    .font(WorkspaceType.secondary)
                    .foregroundStyle(WorkspaceColor.warning)
            }
        }
        .accessibilityElement(children: .combine)
        .privacySensitive()
    }
}

struct AddressPickerButton: View {
    let label: String
    let choose: (PostalAddress) -> Void

    @State private var showing = false

    var body: some View {
        Button {
            showing = true
        } label: {
            Label("Choose…", systemImage: "chevron.down").labelStyle(.titleAndIcon)
        }
        .accessibilityLabel("Choose \(label.lowercased()) from Address Book")
        .popover(isPresented: $showing, arrowEdge: .bottom) {
            SavedAddressDropdown { address in
                choose(address)
                showing = false
            }
        }
    }
}

private struct SavedAddressDropdown: View {
    let choose: (PostalAddress) -> Void

    @EnvironmentObject private var session: AddressBookSession
    @State private var query = ""
    @FocusState private var searching: Bool

    var body: some View {
        let matches = session.book.search(query)
        VStack(alignment: .leading, spacing: 10) {
            TextField("Search saved addresses", text: $query)
                .textFieldStyle(.roundedBorder)
                .focused($searching)
                .onSubmit { if matches.count == 1, let entry = matches.first { choose(entry.address) } }
                .privacySensitive()
            if matches.isEmpty {
                Text(session.book.records.isEmpty ? "No saved addresses." : "No matching addresses.")
                    .foregroundStyle(WorkspaceColor.muted)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(matches) { entry in
                            Button {
                                choose(entry.address)
                            } label: {
                                SavedAddressRow(entry: entry)
                                    .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.bordered)
                            .tint(WorkspaceColor.muted)
                        }
                    }
                }
                .frame(height: min(220, CGFloat(matches.count) * 48))
            }
            OpenAddressBook()
        }
        .padding(14)
        .frame(width: 315)
        .onAppear { searching = true }
    }
}

struct AddressDraft: Identifiable {
    let id = UUID()
    let recordID: UUID?
    let text: String

    init(recordID: UUID? = nil, text: String = "") {
        self.recordID = recordID
        self.text = text
    }
}

struct AddressEditor: View {
    let draft: AddressDraft
    let onSave: (UUID) -> Void

    @EnvironmentObject private var session: AddressBookSession
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var error: String?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(draft.recordID == nil ? "Add Address" : "Edit Address").font(.title2)
            Text("Name and mailing address").font(WorkspaceType.label)
            TextEditor(text: $text)
                .font(WorkspaceType.body)
                .frame(height: 110)
                .border(WorkspaceColor.separator)
                .accessibilityLabel("Name and mailing address")
                .privacySensitive()
                .focused($focused)
            Text("Enter the name first, followed by two to four address lines.")
                .foregroundStyle(WorkspaceColor.muted)
            if let error { Text(error).foregroundStyle(WorkspaceColor.warning) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    do {
                        let address = try PostalAddress(text: text)
                        let id = try session.change { try $0.save(address, id: draft.recordID) }
                        onSave(id)
                        dismiss()
                    } catch { self.error = error.localizedDescription }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 410)
        .onAppear { text = draft.text; focused = true }
    }
}

struct AddressBookWindow: View {
    @EnvironmentObject private var session: AddressBookSession
    @State private var query = ""
    @State private var onlyReview = false
    @State private var selectedID: UUID?
    @State private var editor: AddressDraft?
    @State private var importing = false
    @State private var pendingDeletion: UUID?
    @State private var showingDelete = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Address Book").font(WorkspaceType.title).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Add Address…") { editor = AddressDraft() }
                Button("Import Batch Addresses…") { importing = true }
            }
            if let error = session.loadError {
                HStack {
                    Text(error).foregroundStyle(WorkspaceColor.warning)
                    Button("Reload") { session.reload() }
                }
            }
            HStack {
                TextField("Search names and addresses", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .privacySensitive()
                Toggle("Needs review", isOn: $onlyReview)
            }
            let matches = session.book.search(query, onlyReview: onlyReview)
            List(selection: $selectedID) {
                ForEach(matches) { entry in
                    SavedAddressRow(entry: entry).tag(entry.id)
                }
            }
            .accessibilityLabel("Saved addresses")
            .overlay {
                if matches.isEmpty {
                    Text(session.book.records.isEmpty ? "No saved addresses." : "No matching addresses.")
                        .foregroundStyle(WorkspaceColor.muted)
                        .allowsHitTesting(false)
                }
            }
            if let selection = matches.first(where: { $0.id == selectedID }) {
                details(selection)
            }
        }
        .padding(20)
        .frame(minWidth: 650, minHeight: 450)
        .background(WorkspaceColor.panel)
        .sheet(item: $editor) { draft in
            AddressEditor(draft: draft) { selectedID = $0 }
        }
        .sheet(isPresented: $importing) { AddressImportSheet() }
        .alert("Delete this saved address?", isPresented: $showingDelete) {
            Button("Cancel", role: .cancel) { pendingDeletion = nil }
            Button("Delete", role: .destructive) {
                if let pendingDeletion { change { $0.delete(pendingDeletion) } }
                pendingDeletion = nil
            }
        }
        .alert("Couldn’t update the address book", isPresented: Binding(
            get: { error != nil }, set: { if !$0 { error = nil } }
        )) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
    }

    private func details(_ entry: SavedAddress) -> some View {
        let isDefault = session.book.defaultReturnID == entry.id
        return VStack(alignment: .leading, spacing: 10) {
            Text(entry.address.text)
                .font(WorkspaceType.body)
                .textSelection(.enabled)
                .privacySensitive()
            if isDefault {
                Text(entry.needsReview ? "Default return address is paused for review" : "Default return address")
                    .foregroundStyle(WorkspaceColor.muted)
            }
            HStack {
                Button("Edit…") { editor = AddressDraft(recordID: entry.id, text: entry.address.text) }
                Button(entry.needsReview ? "Mark Reviewed" : "Flag for Review") {
                    change { $0.setNeedsReview(!entry.needsReview, for: entry.id) }
                }
                Button(isDefault ? "Clear Default" : "Set Default Return") {
                    change { try $0.setDefaultReturn(isDefault ? nil : entry.id) }
                }
                Spacer()
                Button("Delete…", role: .destructive) {
                    pendingDeletion = entry.id
                    showingDelete = true
                }
            }
        }
    }

    private func change(_ edit: (inout AddressBook) throws -> Void) {
        do { try session.change(edit) }
        catch { self.error = error.localizedDescription }
    }
}

private struct AddressImportSheet: View {
    @EnvironmentObject private var session: AddressBookSession
    @Environment(\.dismiss) private var dismiss
    @State private var choosing = false
    @State private var folders = false
    @State private var importing = false
    @State private var reviewNames = ""
    @State private var summary: AddressMigrationSummary?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text("Import Batch Addresses").font(.title2)
            Text("Choose existing envelope batch JSON files or search a folder. Sender and recipient addresses are copied into the local address book.")
                .fixedSize(horizontal: false, vertical: true)
            Text("Names to flag for review (optional)").font(WorkspaceType.label)
            TextEditor(text: $reviewNames)
                .frame(height: 54)
                .border(WorkspaceColor.separator)
                .accessibilityLabel("Names to flag for review")
                .privacySensitive()
            Text("Enter one name per line. Matching names with different addresses are flagged automatically.")
                .foregroundStyle(WorkspaceColor.muted)
            if let summary {
                Text("\(summary.sources) batch files · \(summary.added) added · \(summary.duplicates) duplicates · \(summary.skipped) skipped")
                Text("\(summary.flagged) addresses need review.")
            }
            if let error { Text(error).foregroundStyle(WorkspaceColor.warning) }
            HStack {
                Button("Choose JSON Files…") { folders = false; choosing = true }.disabled(importing)
                Button("Search Folder…") { folders = true; choosing = true }.disabled(importing)
                if importing { ProgressView().controlSize(.small) }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction).disabled(importing)
            }
        }
        .padding(20)
        .frame(width: 495)
        .fileImporter(isPresented: $choosing, allowedContentTypes: folders ? [.folder] : [.json],
                      allowsMultipleSelection: !folders) { result in
            do { start(try result.get()) }
            catch { self.error = "The selected files could not be opened." }
        }
    }

    private func start(_ urls: [URL]) {
        let names = reviewNames.split(whereSeparator: \.isNewline).map(String.init)
        importing = true
        error = nil
        summary = nil
        Task { @MainActor in
            defer { importing = false }
            do {
                let input = try await Task.detached { try AddressMigrationInput.read(urls) }.value
                if input.sources == 0 {
                    summary = AddressMigrationSummary(sources: 0, skipped: input.skipped, added: 0, duplicates: 0,
                                                      flagged: session.book.records.filter(\.needsReview).count)
                } else {
                    summary = try session.change { try $0.merge(input, reviewNames: names) }
                }
            } catch { self.error = error.localizedDescription }
        }
    }
}
