import BuilderCore
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class EnvelopeBatchSession: ObservableObject {
    enum PrintResult {
        case queued(Int)
        case unconfirmed
    }

    @Published private(set) var batch: EnvelopeBatch?
    @Published private(set) var position = 0
    @Published private(set) var plan: PrintPlan?
    @Published private(set) var queues: [String] = []
    @Published private(set) var result: PrintResult?
    @Published private(set) var busy = false
    @Published private(set) var message: String?
    @Published var queue = "" {
        didSet { if queue != oldValue { prepare() } }
    }
    @Published var sides = EnvelopeSides.front {
        didSet { if sides != oldValue { prepare() } }
    }
    @Published var typeface: EnvelopeTypeface = EnvelopePreferences.typeface {
        didSet { if typeface != oldValue { prepare() } }
    }

    var sheet: EnvelopeBatch.Sheet? {
        guard let sheets = batch?.sheets(for: sides), sheets.indices.contains(position) else { return nil }
        return sheets[position]
    }

    var canPrint: Bool { !busy && result == nil && !queue.isEmpty && plan != nil }

    func open(_ url: URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        install(try EnvelopeBatch.load(url))
    }

    func install(_ batch: EnvelopeBatch, sides initialSides: EnvelopeSides? = nil, typeface selectedTypeface: EnvelopeTypeface? = nil) {
        guard !busy, result == nil else { return }
        self.batch = batch
        position = 0
        result = nil
        typeface = selectedTypeface ?? EnvelopePreferences.typeface
        sides = initialSides ?? (batch.hasBack ? .both : .front)
        prepare()
        if queues.isEmpty { findQueues() }
    }

    private func prepare() {
        plan = nil
        message = nil
        guard let batch, let sheet else { return }
        do {
            guard let resources = Bundle.main.resourceURL else { throw BuilderError("The app’s print profiles are missing.") }
            plan = try PrintPlan(envelope: batch, sheet: sheet, typeface: typeface,
                                 queueName: queue.isEmpty ? "Preview" : queue,
                                 profiles: resources.appendingPathComponent("Profiles", isDirectory: true))
        } catch {
            message = error.localizedDescription
        }
    }

    func findQueues() {
        guard !busy, result == nil else { return }
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do {
                queues = try await Task.detached { try PrintPlan.localQueueNames() }.value
                if queues.isEmpty, plan != nil {
                    message = "Add your printer in System Settings, then find printers again."
                } else if queues.count == 1 || (!queue.isEmpty && !queues.contains(queue)) {
                    queue = queues.count == 1 ? queues[0] : ""
                }
            } catch {
                message = error.localizedDescription
            }
        }
    }

    func ready() {
        guard canPrint, let plan else { return }
        busy = true
        message = nil
        Task { @MainActor in
            defer { busy = false }
            do {
                let job = try await Task.detached { try plan.submitEnvelope { true } }.value
                result = .queued(job)
            } catch is PrintPlan.SubmissionUnconfirmed {
                result = .unconfirmed
            } catch {
                message = error.localizedDescription
            }
        }
    }

    func markPrinted() {
        guard result != nil else { return }
        position += 1
        result = nil
        prepare()
    }

    func allowRetry() {
        result = nil
        message = nil
    }
}

struct EnvelopeBatchWindow: View {
    @ObservedObject var session: EnvelopeBatchSession
    var allowsSources = true
    private enum Source { case addressBook, json }

    @State private var importing = false
    @State private var choosingAddresses = false
    @State private var replacing = false
    @State private var replacementSource = Source.json
    @State private var retrying = false
    @State private var exporting = false
    @State private var fileError: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(heading).font(WorkspaceType.title).accessibilityAddTraits(.isHeader)
                    if let batch = session.batch, let sheet = session.sheet {
                        Text(batch.recipients[sheet.number - 1].first ?? "")
                            .font(WorkspaceType.body).foregroundStyle(WorkspaceColor.muted).privacySensitive()
                    }
                }
                Spacer()
                if allowsSources {
                    Button("From Address Book…") { choose(.addressBook) }
                        .disabled(session.busy || session.result != nil)
                    Button("Import JSON…") { choose(.json) }
                        .disabled(session.busy || session.result != nil)
                }
            }
            .padding(19)
            Divider()

            if session.batch == nil {
                Text("Choose saved addresses or import a local envelope batch JSON file.")
                    .font(WorkspaceType.body).foregroundStyle(WorkspaceColor.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if session.sheet == nil {
                Text("All envelope sides are marked printed.")
                    .font(WorkspaceType.body).foregroundStyle(WorkspaceColor.success)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 0) {
                    proof
                    Divider()
                    controls
                }
                Divider()
                actions
            }
        }
        .frame(minWidth: 730, minHeight: 560)
        .foregroundStyle(WorkspaceColor.ink)
        .background(WorkspaceColor.panel)
        .tint(WorkspaceColor.accent)
        .sheet(isPresented: $choosingAddresses) {
            AddressBookBatchSheet { session.install($0) }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            do { try session.open(result.get()) }
            catch { fileError = error.localizedDescription }
        }
        .fileExporter(isPresented: $exporting, document: session.plan.map { PDFExport(bytes: $0.artwork) },
                      contentType: .pdf, defaultFilename: exportName) { result in
            if case let .failure(error) = result { fileError = error.localizedDescription }
        }
        .alert("Couldn’t open or save the file", isPresented: Binding(get: { fileError != nil }, set: { if !$0 { fileError = nil } })) {
            Button("OK") { fileError = nil }
        } message: {
            Text(fileError ?? "")
        }
        .alert("Replace the current batch?", isPresented: $replacing) {
            Button("Keep batch", role: .cancel) {}
            Button("Continue") { show(replacementSource) }
        } message: {
            Text("Preparing another batch resets the print progress in this window.")
        }
        .alert("Prepare to retry this side?", isPresented: $retrying) {
            Button("Cancel", role: .cancel) {}
            Button("Queue checked") { session.allowRetry() }
        } message: {
            Text("Check that this side is blank and the previous job is clear of the printer queue. You’ll confirm Ready again after loading the envelope.")
        }
    }

    private var heading: String {
        guard let batch = session.batch, let sheet = session.sheet else { return "Envelope Batch" }
        return "Envelope \(sheet.number) of \(batch.recipients.count) · \(sheet.isBack ? "Back" : "Front")"
    }

    private var exportName: String {
        guard let sheet = session.sheet else { return "Envelope" }
        return "Envelope \(sheet.number) - \(sheet.isBack ? "Back" : "Front")"
    }

    private func choose(_ source: Source) {
        if session.position > 0 && session.sheet != nil {
            replacementSource = source
            replacing = true
        } else {
            show(source)
        }
    }

    private func show(_ source: Source) {
        switch source {
        case .addressBook: choosingAddresses = true
        case .json: importing = true
        }
    }

    private var proof: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Envelope proof").font(WorkspaceType.label).accessibilityAddTraits(.isHeader)
            if let plan = session.plan {
                EnvelopeProof(bytes: plan.artwork)
                    .privacySensitive()
            } else {
                Spacer()
            }
        }
        .padding(19)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(WorkspaceColor.canvas)
    }

    private var controls: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Picker("Printer", selection: $session.queue) {
                        Text("Choose a printer").tag("")
                        ForEach(session.queues, id: \.self) { Text($0).tag($0) }
                    }
                    Button("Find printers") { session.findQueues() }
                }
                Picker("Print sides", selection: $session.sides) {
                    ForEach(EnvelopeSides.allCases) { sides in
                        Text(sides.title).tag(sides).disabled(sides != .front && session.batch?.hasBack != true)
                    }
                }
                .disabled(session.position > 0)
                if allowsSources {
                    Picker("Typeface", selection: $session.typeface) {
                        ForEach(EnvelopeTypeface.allCases) { typeface in
                            Text(typeface.isAvailable ? typeface.title : "\(typeface.title) · Unavailable")
                                .tag(typeface).disabled(!typeface.isAvailable)
                        }
                    }
                }
                if let plan = session.plan {
                    PaperLoadingView(guide: plan.loadingGuide, title: "Load one envelope")
                        .id(plan.loadingGuide.sourceName)
                    Text("One side · Monochrome · High quality · Actual size")
                        .font(WorkspaceType.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(17)
        }
        .frame(width: 350)
        .disabled(session.busy || session.result != nil)
    }

    private var actions: some View {
        HStack(spacing: 12) {
            if session.busy { ProgressView().controlSize(.small) }
            if let message = session.message {
                Text(message).font(WorkspaceType.secondary).foregroundStyle(WorkspaceColor.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let result = session.result {
                resultMessage(result)
                Spacer()
                Button("Retry…") { retrying = true }
                Button("Printed") { session.markPrinted() }.buttonStyle(.borderedProminent)
                    .help("Mark this side printed after inspecting the envelope")
            } else {
                Spacer()
                Button("Save proof…") { exporting = true }.disabled(session.busy || session.plan == nil)
                Button("Ready") { session.ready() }.buttonStyle(.borderedProminent)
                    .accessibilityHint("Print one envelope side with the displayed settings")
                    .disabled(!session.canPrint)
            }
        }
        .padding(15)
    }

    private func resultMessage(_ result: EnvelopeBatchSession.PrintResult) -> some View {
        let text: String
        switch result {
        case let .queued(job): text = "Job \(job) sent. Check the envelope before continuing."
        case .unconfirmed: text = "Print status uncertain. Check the envelope and printer queue."
        }
        return Text(text).font(WorkspaceType.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

private struct EnvelopeProof: View {
    private let document: CGPDFDocument?
    private let addressText: String

    init(bytes: Data) {
        document = CGDataProvider(data: bytes as CFData).flatMap { CGPDFDocument($0) }
        addressText = PDFDocument(data: bytes)?.page(at: 0)?.string ?? ""
    }

    var body: some View {
        Canvas { drawing, size in
            guard let page = document?.page(at: 1) else { return }
            drawing.withCGContext { context in
                context.translateBy(x: 0, y: size.height)
                context.scaleBy(x: 1, y: -1)
                context.concatenate(page.getDrawingTransform(.mediaBox, rect: CGRect(origin: .zero, size: size),
                                                             rotate: 0, preserveAspectRatio: true))
                context.drawPDFPage(page)
            }
        }
        .aspectRatio(1.5, contentMode: .fit)
        .background(.white)
        .overlay { Rectangle().strokeBorder(WorkspaceColor.separator) }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityLabel("Envelope proof")
        .accessibilityValue(addressText)
    }
}
