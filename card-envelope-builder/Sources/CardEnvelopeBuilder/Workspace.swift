import BuilderCore
import SwiftUI

enum WorkspaceColor {
    static let canvas = adaptive(0xe8e8ea, 0x202024)
    static let panel = adaptive(0xf9f9fa, 0x2b2b30)
    static let sidebar = adaptive(0xf1f1f3, 0x25252a)
    static let input = adaptive(0xffffff, 0x222226)
    static let ink = adaptive(0x18181c, 0xf5f5f6)
    static let muted = adaptive(0x4f4f57, 0xc3c3cc)
    static let separator = adaptive(0xc4c4ca, 0x55555f)
    static let boundary = adaptive(0x81818a, 0x777783)
    static let accent = Color(red: 0.05, green: 0.32, blue: 0.72)
    static let focus = adaptive(0x0b51ad, 0x86baff)
    static let selection = adaptive(0xdce9ff, 0x203b63)
    static let selectionText = adaptive(0x073e87, 0xdeebff)
    static let success = adaptive(0x24613c, 0x9addb0)
    static let warning = adaptive(0x813c12, 0xffbc80)

    private static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255,
                           blue: Double(hex & 255) / 255, alpha: 1)
        })
    }
}

enum WorkspaceType {
    static let title = Font.custom("HelveticaNeue-Medium", size: 25, relativeTo: .title2)
    static let section = Font.custom("HelveticaNeue-Medium", size: 19, relativeTo: .title3)
    static let body = Font.custom("Helvetica Neue", size: 14, relativeTo: .body)
    static let label = Font.custom("HelveticaNeue-Medium", size: 13, relativeTo: .body)
    static let secondary = Font.custom("Helvetica Neue", size: 12, relativeTo: .callout)
    static let caption = Font.custom("HelveticaNeue-Medium", size: 11, relativeTo: .caption)
}

struct Workspace: View {
    @Binding var document: BuilderFile
    @AppStorage(EnvelopePreferences.key) private var envelopeDefault = EnvelopeTypeface.helveticaNeue.rawValue
    @State private var selected = Surface.outside
    @State private var choosingRecipients = false
    @State private var addressDraft: AddressDraft?
    @State private var showingPhotoPicker = false
    @State private var showingPrintReview = false
    @State private var exporting = false
    @State private var export: PDFExport?
    @State private var exportName = "Card outside"
    @State private var error: String?
    @FocusState private var focusedField: String?
    @FocusState private var focusedSurface: Surface?
    @FocusState private var focusedInk: Ink?

    private var issues: [String] { Artwork.overflowingFields(document.design, on: selected) }
    private var archive: Bool { document.design.layoutChoice == .archive }
    private var centeredEnvelope: Bool { document.design.envelopeLayoutChoice == .centered }
    private var placed: Bool { document.design.placedCard != nil }
    private var surfaces: [Surface] { placed ? [.outside, .inside] : Surface.allCases }

    var body: some View {
        GeometryReader { geometry in
            let compact = geometry.size.width < 1020
            HStack(spacing: 0) {
                if !compact {
                    sidebar
                    Divider().overlay(WorkspaceColor.separator)
                }
                VStack(spacing: 0) {
                    header
                    if compact { compactNavigation }
                    Divider().overlay(WorkspaceColor.separator)
                    HStack(spacing: 0) {
                        artboard
                        Divider().overlay(WorkspaceColor.separator)
                        inspector
                    }
                }
            }
        }
        .frame(minWidth: 800, minHeight: 600)
        .tint(WorkspaceColor.accent)
        .fileImporter(isPresented: $showingPhotoPicker, allowedContentTypes: [.image]) { result in
            do {
                let url = try result.get()
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                try document.design.importPhoto(from: url, on: selected)
            } catch { self.error = error.localizedDescription }
        }
        .fileExporter(isPresented: $exporting, document: export, contentType: .pdf, defaultFilename: exportName) { result in
            if case let .failure(error) = result { self.error = error.localizedDescription }
        }
        .sheet(item: $addressDraft) { draft in
            AddressEditor(draft: draft) { _ in }
        }
        .sheet(isPresented: $showingPrintReview) {
            if selected.isEnvelope {
                EnvelopePrintSetup(design: document.design, startingSide: selected == .envelopeBack ? .back : .front)
            } else {
                PrintReview(design: document.design, surface: selected)
            }
        }
        .sheet(isPresented: $choosingRecipients) {
            let primary = try? PostalAddress(text: document.design.recipient)
            let recipients = (primary.map { [$0] } ?? []) + (document.design.additionalRecipients ?? [])
            AddressBookBatchSheet(recipients: recipients) { chosen in
                guard let first = chosen.first else { return }
                var design = document.design
                design.recipient = centeredEnvelope ? first.name : first.text
                design.additionalRecipients = chosen.count > 1 ? Array(chosen.dropFirst()) : nil
                document.design = design
            }
        }
        .alert("Couldn’t complete the action", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: {
            Text(error ?? "")
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Card & Envelope\nBuilder")
                .font(.custom("HelveticaNeue-Bold", size: 21, relativeTo: .title2))
                .tracking(-1)
                .lineSpacing(0)
                .foregroundStyle(WorkspaceColor.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 32)

            ForEach(surfaces) { surface in
                Button { selected = surface } label: {
                    Label(surface.title, systemImage: icon(for: surface))
                        .font(selected == surface ? WorkspaceType.label : WorkspaceType.body)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 10)
                        .padding(.horizontal, 12)
                        .foregroundStyle(selected == surface ? WorkspaceColor.selectionText : WorkspaceColor.ink)
                        .background(selected == surface ? WorkspaceColor.selection : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focused($focusedSurface, equals: surface)
                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(focusedSurface == surface ? WorkspaceColor.focus : .clear, lineWidth: 2) }
                .accessibilityAddTraits(selected == surface ? .isSelected : [])
                .padding(.bottom, 4)
            }

            Spacer()
            Text(selected.isEnvelope ? selected.title : archive && !placed ? "Full-sheet card" : "Folded card")
                .font(WorkspaceType.label)
                .foregroundStyle(WorkspaceColor.ink)
            Text(selected.isEnvelope ? "6 × 9 in envelope" : archive && !placed ? "US Letter · two sides" : "US Letter · center fold")
                .font(WorkspaceType.secondary)
                .foregroundStyle(WorkspaceColor.muted)
                .padding(.top, 4)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 24)
        .frame(width: 206)
        .background(WorkspaceColor.sidebar)
    }

    private var compactNavigation: some View {
        Picker("Artwork surface", selection: $selected) {
            ForEach(surfaces) { Text($0.title).tag($0) }
        }
        .labelsHidden()
        .pickerStyle(.segmented)
        .controlSize(.large)
        .frame(maxWidth: 420)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 22)
        .padding(.bottom, 12)
        .background(WorkspaceColor.panel)
    }

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(selected.title)
                    .font(WorkspaceType.title)
                    .foregroundStyle(WorkspaceColor.ink)
                Text("\(selected.sizeLabel)  ·  Landscape")
                    .font(WorkspaceType.secondary)
                    .foregroundStyle(WorkspaceColor.muted)
            }
            Spacer()
            Menu {
                Button("Export current sheet…") { exportArtwork([selected], name: selected.title) }
                if selected.isEnvelope {
                    Button("Export both envelope sides…") { exportArtwork([.envelope, .envelopeBack], name: "Envelope") }
                } else {
                    Button("Export both card sides…") { exportArtwork([.outside, .inside], name: "Card") }
                }
            } label: {
                Label("Export PDF", systemImage: "square.and.arrow.up")
            }
            .fixedSize()
            Button {
                showingPrintReview = true
            } label: {
                Label("Print setup", systemImage: "printer")
            }
            .buttonStyle(.borderedProminent)
            .tint(WorkspaceColor.accent)
        }
        .controlSize(.large)
        .padding(.horizontal, 22)
        .padding(.vertical, 16)
        .background(WorkspaceColor.panel)
    }

    private var artboard: some View {
        VStack(spacing: 0) {
            CanvasEditor(design: $document.design, surface: selected, previewText: previewText)

            HStack {
                if Artwork.requiresArchiveFont(document.design, on: selected) {
                    Label(placed ? "A required macOS font is unavailable" : "Choose an available typeface to preview and export text", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(WorkspaceColor.warning)
                } else if !issues.isEmpty {
                    Label(selected.isEnvelope && (selected == .envelopeBack || document.design.envelopeLayoutChoice == .approved)
                          ? issues[0] : "Shorten \(issues.joined(separator: ", ").lowercased()) to fit",
                          systemImage: "exclamationmark.triangle")
                        .foregroundStyle(WorkspaceColor.warning)
                } else if previewText.isEmpty {
                    Text(selected == .envelopeBack ? "Add an occasion and date."
                         : selected == .envelope ? centeredEnvelope ? "Add the recipient’s name." : "Add the return and delivery addresses."
                         : "Add text in the Artwork panel.")
                        .foregroundStyle(WorkspaceColor.muted)
                } else {
                    Label("Text fits on this sheet", systemImage: "checkmark.circle")
                        .foregroundStyle(WorkspaceColor.success)
                }
                Spacer()
                Text(selected.sizeLabel).foregroundStyle(WorkspaceColor.muted)
            }
            .font(WorkspaceType.secondary)
            .padding(.horizontal, 25)
            .padding(.vertical, 12)
        }
        .foregroundStyle(WorkspaceColor.ink)
        .background(WorkspaceColor.canvas)
    }

    private var previewText: String {
        let design = document.design
        if let card = design.placedCard {
            let sheet = selected == .outside ? card.outside : card.inside
            return ["Four-horse artwork", sheet.qr == nil ? nil : "QR code", sheet.label?.text, sheet.greeting?.text]
                .compactMap { $0 }.joined(separator: ". ")
        }
        let text: [String]
        switch selected {
        case .outside: text = [design.backNote, design.headline, design.subtitle]
        case .inside: text = [design.message, design.closing]
        case .envelope: text = centeredEnvelope ? [design.recipient] : [design.sender, design.recipient]
        case .envelopeBack: text = [design.occasion, design.date]
        }
        return text.filter { !$0.isEmpty }.joined(separator: ". ")
    }

    private var inspector: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 19) {
                Text("Artwork")
                    .font(WorkspaceType.section)
                    .foregroundStyle(WorkspaceColor.ink)
                if let card = Binding($document.design.placedCard) {
                    PlacedSheetInspector(sheet: selected == .outside ? card.outside : card.inside, foldX: card.foldX)
                } else {
                if selected.isEnvelope { envelopeControls } else { layoutControls }
                switch selected {
                case .outside:
                    field("Cover title", text: $document.design.headline, lines: archive ? 2 : 3)
                    field("Cover subtitle", text: $document.design.subtitle, lines: 2)
                    field(archive ? "Sheet note" : "Back note", text: $document.design.backNote, lines: 2)
                    photoControls
                case .inside:
                    field("Message", text: $document.design.message, lines: 7)
                    if archive {
                        Text("Use up to eight short lines.").font(WorkspaceType.secondary).foregroundStyle(WorkspaceColor.muted)
                    }
                    field("Closing", text: $document.design.closing, lines: 3)
                    photoControls
                case .envelope:
                    if centeredEnvelope {
                        addressField("Recipient name", text: $document.design.recipient, lines: 2, nameOnly: true)
                    } else {
                        addressField("Return address", text: $document.design.sender, lines: 5)
                        addressField("Delivery address", text: $document.design.recipient, lines: 5)
                    }
                    Button("Choose Recipients…") { choosingRecipients = true }
                    if let count = document.design.additionalRecipients?.count, count > 0 {
                        Text("\(count + 1) recipients in print setup")
                            .font(WorkspaceType.secondary).foregroundStyle(WorkspaceColor.muted)
                        Button("Remove Additional Recipients") { document.design.additionalRecipients = nil }
                    }
                case .envelopeBack:
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Occasion").font(WorkspaceType.label)
                        TextField("Occasion", text: $document.design.occasion)
                            .textFieldStyle(.roundedBorder)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Date").font(WorkspaceType.label)
                        TextField("Date", text: $document.design.date)
                            .textFieldStyle(.roundedBorder)
                    }
                }
                if !selected.isEnvelope || (selected == .envelope && document.design.envelopeLayoutChoice != .approved) {
                    inkPicker
                }
                }
            }
            .padding(20)
        }
        .frame(width: 282)
        .background(WorkspaceColor.panel)
    }

    private var envelopeControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            if selected == .envelope {
                Picker("Envelope layout", selection: $document.design.envelopeLayoutChoice) {
                    ForEach(EnvelopeLayout.allCases) { Text($0.title).tag($0) }
                }
            }
            if selected == .envelopeBack || document.design.envelopeLayoutChoice == .approved {
                Picker("Envelope typeface", selection: $document.design.envelopeTypefaceChoice) {
                    ForEach(EnvelopeTypeface.allCases) { font in
                        Text(font.isAvailable ? font.title : "\(font.title) · Unavailable")
                            .tag(font).disabled(!font.isAvailable)
                    }
                }
                if envelopeDefault == document.design.envelopeTypefaceChoice.rawValue {
                    Text("Default for new envelopes").font(WorkspaceType.secondary).foregroundStyle(WorkspaceColor.muted)
                } else {
                    Button("Use Typeface for New Envelopes") {
                        envelopeDefault = document.design.envelopeTypefaceChoice.rawValue
                    }
                    .disabled(!document.design.envelopeTypefaceChoice.isAvailable)
                }
            } else if centeredEnvelope {
                Picker("Typeface", selection: $document.design.typefaceChoice) {
                    ForEach(ArchiveTypeface.allCases) { Text($0.title).tag($0) }
                }
            }
        }
    }

    private var layoutControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Layout").font(WorkspaceType.label)
            Picker("Layout", selection: $document.design.layoutChoice) {
                ForEach(DesignLayout.allCases) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            if archive {
                Text("Typeface").font(WorkspaceType.label)
                Picker("Typeface", selection: $document.design.typefaceChoice) {
                    ForEach(ArchiveTypeface.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                if !document.design.typefaceChoice.isAvailable {
                    Text("This font is unavailable. Choose an available typeface to preview and export text.")
                        .font(WorkspaceType.secondary)
                        .foregroundStyle(WorkspaceColor.warning)
                }
            }
        }
    }

    private var photoControls: some View {
        let hasPhoto = selected == .inside ? document.design.insidePhoto != nil : document.design.photo != nil
        return VStack(alignment: .leading, spacing: 9) {
            Text(archive || selected == .inside ? "Full-sheet photo" : "Cover photo").font(WorkspaceType.label)
            HStack {
                Button(hasPhoto ? "Replace photo…" : "Add photo…") { showingPhotoPicker = true }
                if hasPhoto {
                    Button("Remove photo") {
                        if selected == .inside { document.design.insidePhoto = nil } else { document.design.photo = nil }
                    }
                }
            }
            if hasPhoto {
                Label("Embedded in this project", systemImage: "checkmark.circle")
                    .font(WorkspaceType.caption)
                    .foregroundStyle(WorkspaceColor.muted)
            }
        }
    }

    private var inkPicker: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Ink color").font(WorkspaceType.label)
            HStack(spacing: 12) {
                ForEach(Ink.allCases) { ink in
                    Button { document.design.ink = ink } label: {
                        Circle().fill(Color(cgColor: ink.color))
                            .frame(width: 24, height: 24)
                            .overlay {
                                if document.design.ink == ink {
                                    Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                                }
                            }
                            .padding(3)
                            .overlay {
                                Circle().strokeBorder(focusedInk == ink ? WorkspaceColor.focus :
                                                       document.design.ink == ink ? WorkspaceColor.boundary : .clear, lineWidth: 2)
                            }
                    }
                    .buttonStyle(.plain)
                    .focused($focusedInk, equals: ink)
                    .help(ink.title)
                    .accessibilityLabel(ink.title)
                    .accessibilityAddTraits(document.design.ink == ink ? .isSelected : [])
                }
                Text(document.design.ink.title)
                    .font(WorkspaceType.secondary)
                    .foregroundStyle(WorkspaceColor.muted)
            }
        }
    }

    private func addressField(_ name: String, text: Binding<String>, lines: Int, nameOnly: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            field(name, text: text, lines: lines)
                .privacySensitive()
            HStack {
                AddressPickerButton(label: name) { address in
                    text.wrappedValue = nameOnly ? address.name : address.text
                }
                if !nameOnly {
                    Button("Save Address…") { addressDraft = AddressDraft(text: text.wrappedValue) }
                        .disabled(text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .controlSize(.small)
        }
    }

    private func field(_ name: String, text: Binding<String>, lines: Int) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(name).font(WorkspaceType.label)
                .foregroundStyle(WorkspaceColor.ink)
            TextEditor(text: text)
                .font(WorkspaceType.body)
                .foregroundStyle(WorkspaceColor.ink)
                .focused($focusedField, equals: name)
                .scrollContentBackground(.hidden)
                .padding(5)
                .frame(height: CGFloat(lines * 19 + 12))
                .background(WorkspaceColor.input, in: RoundedRectangle(cornerRadius: 7))
                .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(focusedField == name ? WorkspaceColor.focus : WorkspaceColor.boundary,
                                                                          lineWidth: focusedField == name ? 2 : 1) }
                .accessibilityLabel(name)
        }
    }

    private func icon(for surface: Surface) -> String {
        switch surface {
        case .outside: return "rectangle.split.2x1"
        case .inside: return "book"
        case .envelope: return "envelope"
        case .envelopeBack: return "envelope.open"
        }
    }

    private func exportArtwork(_ surfaces: [Surface], name: String) {
        do {
            export = PDFExport(bytes: try Artwork.pdf(document.design, surfaces: surfaces))
            exportName = name
            exporting = true
        } catch { self.error = error.localizedDescription }
    }
}

@MainActor
private struct EnvelopePrintSetup: View {
    let design: Design
    let startingSide: EnvelopeSides

    @Environment(\.dismiss) private var dismiss
    @StateObject private var session = EnvelopeBatchSession()
    @State private var loaded = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button("Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(session.busy || session.result != nil)
            }
            .padding([.top, .horizontal], 18)
            EnvelopeBatchWindow(session: session, allowsSources: false)
        }
        .interactiveDismissDisabled(session.busy || session.result != nil)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            session.install(EnvelopeBatch(design: design), sides: startingSide,
                            typeface: design.envelopeTypefaceChoice)
        }
    }
}
