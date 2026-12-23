import BuilderCore
import SwiftUI

struct AddressBookBatchSheet: View {
    let prepare: (EnvelopeBatch) -> Void

    @EnvironmentObject private var session: AddressBookSession
    @Environment(\.dismiss) private var dismiss
    @State private var sender = ""
    @State private var query = ""
    @State private var selected: [UUID] = []
    @State private var manual: [SavedAddress] = []
    @State private var showingManual = false
    @State private var manualText = ""
    @State private var printBacks = false
    @State private var occasion = ""
    @State private var year = ""
    @State private var error: String?

    private var choices: [SavedAddress] { session.book.search("") + manual }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("New Envelope Batch").font(.title2)
            HStack {
                Text("Return address").font(WorkspaceType.label)
                Spacer()
                AddressPickerButton(label: "Return address") { sender = $0.text }
            }
            addressEditor("Return address", text: $sender, height: 72)
            HStack {
                Text("Delivery addresses").font(WorkspaceType.label)
                Spacer()
                Text("\(selected.filter { id in choices.contains { $0.id == id } }.count) selected")
                    .foregroundStyle(WorkspaceColor.muted)
            }
            TextField("Search saved recipients", text: $query)
                .textFieldStyle(.roundedBorder)
                .privacySensitive()
            recipients
            DisclosureGroup("Add an unsaved recipient", isExpanded: $showingManual) {
                VStack(alignment: .leading, spacing: 8) {
                    addressEditor("Unsaved delivery address", text: $manualText, height: 72)
                    Button("Add Recipient") { addManualRecipient() }
                }
                .padding(.top, 8)
            }
            Toggle("Include a back inscription", isOn: $printBacks)
            if printBacks {
                HStack {
                    TextField("Occasion", text: $occasion)
                    TextField("Year", text: $year).frame(width: 105)
                }
                .textFieldStyle(.roundedBorder)
            }
            if let error { Text(error).foregroundStyle(WorkspaceColor.warning) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Prepare Batch") { build() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(selected.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 550)
        .onAppear { sender = session.book.defaultReturnAddress?.address.text ?? "" }
    }

    private var recipients: some View {
        let matches = choices.filter { $0.address.matches(query) }
        return ScrollView {
            if matches.isEmpty {
                Text(choices.isEmpty ? "No saved recipients. Add an unsaved recipient or open Address Book." : "No matching recipients.")
                    .foregroundStyle(WorkspaceColor.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(matches) { entry in
                        Toggle(isOn: Binding(get: { selected.contains(entry.id) }, set: { checked in
                            if checked { selected.append(entry.id) }
                            else { selected.removeAll { $0 == entry.id } }
                        })) {
                            SavedAddressRow(entry: entry)
                        }
                        .toggleStyle(.checkbox)
                    }
                }
            }
        }
        .frame(height: 130)
        .padding(8)
        .border(WorkspaceColor.separator)
        .accessibilityLabel("Recipients")
    }

    private func addressEditor(_ title: String, text: Binding<String>, height: CGFloat) -> some View {
        TextEditor(text: text)
            .font(WorkspaceType.body)
            .frame(height: height)
            .border(WorkspaceColor.separator)
            .accessibilityLabel(title)
            .privacySensitive()
    }

    private func addManualRecipient() {
        do {
            let address = try PostalAddress(text: manualText)
            let entry = choices.first { $0.address == address } ?? SavedAddress(address: address)
            if !choices.contains(where: { $0.id == entry.id }) { manual.append(entry) }
            if !selected.contains(entry.id) { selected.append(entry.id) }
            manualText = ""
            query = ""
            showingManual = false
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    private func build() {
        do {
            let sender = try PostalAddress(text: sender)
            let addresses = Dictionary(uniqueKeysWithValues: choices.map { ($0.id, $0.address) })
            let batch = try EnvelopeBatch(sender: sender, recipients: selected.compactMap { addresses[$0] },
                                          occasion: printBacks ? occasion : nil, year: printBacks ? year : nil)
            dismiss()
            prepare(batch)
        } catch { self.error = error.localizedDescription }
    }
}
