import BuilderCore
import PDFKit
import SwiftUI

struct PrintReview: View {
    let design: Design
    let surface: Surface
    @Environment(\.dismiss) private var dismiss
    @State private var preset: PrintPreset
    @State private var queue = ""
    @State private var queues: [String] = []
    @State private var plan: PrintPlan?
    @State private var message: String?
    @State private var isError = false
    @State private var checking = false
    @State private var exporting = false
    @State private var showingTicket = false
    @State private var reloadAfterInterior = false
    @State private var showingBackGuide = false

    init(design: Design, surface: Surface) {
        self.design = design
        self.surface = surface
        _preset = State(initialValue: PrintPreset.defaultPreset(for: surface))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Print setup").font(WorkspaceType.title)
                    Text("\(surface.title)  ·  One sheet, one side, one copy")
                        .font(WorkspaceType.secondary).foregroundStyle(WorkspaceColor.muted)
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(19)
            Divider()

            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 11) {
                    Label("Prepared sheet", systemImage: "doc")
                        .font(WorkspaceType.label)
                    if let plan {
                        ProofView(bytes: plan.proof)
                            .background(.white)
                            .overlay { Rectangle().strokeBorder(WorkspaceColor.separator) }
                    } else {
                        Text("Adjust the artwork or job settings to prepare a proof.")
                            .font(WorkspaceType.secondary).foregroundStyle(WorkspaceColor.muted)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    if let plan {
                        Text("Portrait feed orientation · artwork rotated \(plan.loadingGuide.artworkRotation)°")
                            .font(WorkspaceType.caption).foregroundStyle(WorkspaceColor.muted)
                    }
                }
                .padding(19)
                .background(WorkspaceColor.canvas)
                Divider()
                controls
            }
            Divider()
            HStack(spacing: 12) {
                if checking { ProgressView().controlSize(.small) }
                if let message {
                    Label(message, systemImage: isError ? "exclamationmark.circle" : "info.circle")
                        .font(WorkspaceType.secondary)
                        .foregroundStyle(isError ? WorkspaceColor.warning : WorkspaceColor.ink)
                } else {
                    Text("Settings checks send no artwork and create no print job.")
                        .font(WorkspaceType.secondary).foregroundStyle(WorkspaceColor.muted)
                }
                Spacer()
                Button("Save proof…") { exporting = true }.disabled(plan == nil || checking)
                Button("Check printer settings") { validate() }
                    .buttonStyle(.borderedProminent).tint(WorkspaceColor.accent)
                    .disabled(plan == nil || checking || queue.isEmpty)
            }
            .padding(15)
        }
        .foregroundStyle(WorkspaceColor.ink)
        .background(WorkspaceColor.panel)
        .frame(width: 830, height: 620)
        .onAppear(perform: prepare)
        .onChange(of: preset) { _ in prepare() }
        .onChange(of: reloadAfterInterior) { _ in prepare() }
        .onChange(of: queue) { _ in prepare() }
        .fileExporter(isPresented: $exporting, document: plan.map { PDFExport(bytes: $0.proof) }, contentType: .pdf,
                      defaultFilename: "\(surface.title) - print proof") { result in
            if case let .failure(error) = result { show(error) }
        }
    }

    private var controls: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 17) {
                VStack(alignment: .leading, spacing: 7) {
                    Text("Media profile").font(WorkspaceType.label)
                    Picker("Media profile", selection: $preset) {
                        ForEach(PrintPreset.available(for: surface)) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    if preset.isPlainPaper {
                        Text("Plain paper is available for digital proofs.").font(WorkspaceType.secondary)
                    }
                    if surface == .outside && preset != .cardstock {
                        Toggle("Reload after printing the interior", isOn: $reloadAfterInterior)
                    }
                    if preset == .envelopeCassette {
                        Text("Use Cassette 2 only if the envelope fits flat and the Epson accepts its size.")
                            .font(WorkspaceType.secondary).foregroundStyle(WorkspaceColor.muted)
                    }
                }
                if let plan {
                    PaperLoadingView(guide: plan.loadingGuide)
                        .id("\(preset.rawValue)-\(reloadAfterInterior)")
                }
                if surface == .envelope {
                    Button("Envelope back loading guide") { showingBackGuide = true }
                        .popover(isPresented: $showingBackGuide) {
                            VStack(alignment: .leading, spacing: 10) {
                                PaperLoadingView(guide: .envelopeBack, title: "Load an envelope back")
                                Text("The prepared sheet shows the envelope front.")
                                    .font(WorkspaceType.secondary).foregroundStyle(WorkspaceColor.muted)
                                Button("Done") { showingBackGuide = false }.keyboardShortcut(.cancelAction)
                            }
                            .padding(16).frame(width: 350)
                        }
                }
                VStack(alignment: .leading, spacing: 7) {
                    Text("Printer queue").font(WorkspaceType.label)
                    HStack {
                        TextField("Printer queue", text: $queue)
                            .textFieldStyle(.roundedBorder)
                        Button("Find queues") { discover() }
                    }
                    if !queues.isEmpty {
                        Menu("Choose a discovered queue") {
                            ForEach(queues, id: \.self) { name in Button(name) { queue = name } }
                        }
                    }
                }
                if let plan {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Job settings").font(WorkspaceType.label)
                        Text("Driver scaling\nNone")
                        Text("Artwork scale\nX \(plan.scaleX.formatted(.number.precision(.fractionLength(0...7)))) · Y \(plan.scaleY.formatted(.number.precision(.fractionLength(0...7))))")
                    }
                    .font(WorkspaceType.secondary)
                    DisclosureGroup("Exact job settings", isExpanded: $showingTicket) {
                        Text("Prospective command with temporary file paths")
                            .font(.caption).foregroundStyle(WorkspaceColor.muted).padding(.vertical, 6)
                        Text(plan.command + "\n\n" + plan.ticket)
                            .font(.system(size: 10, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .font(WorkspaceType.label)
                }
            }
            .padding(17)
        }
        .frame(width: 355)
        .disabled(checking)
    }

    private func prepare() {
        do {
            guard let resources = Bundle.main.resourceURL else { throw BuilderError("The app’s profile folder is missing.") }
            plan = try PrintPlan(design: design, surface: surface, preset: preset, queueName: queue.isEmpty ? "YOUR_QUEUE" : queue,
                                 profiles: resources.appendingPathComponent("Profiles", isDirectory: true),
                                 reloadAfterInterior: surface == .outside && preset != .cardstock && reloadAfterInterior)
            message = nil
        } catch {
            plan = nil
            show(error)
        }
    }

    private func discover() {
        checking = true
        message = nil
        Task { @MainActor in
            defer { checking = false }
            do {
                queues = try await Task.detached { try PrintPlan.localQueueNames() }.value
                if queues.isEmpty { message = "No local CUPS queues were found."; isError = false }
            } catch { show(error) }
        }
    }

    private func validate() {
        guard let plan else { return }
        checking = true
        message = nil
        Task { @MainActor in
            defer { checking = false }
            do {
                try await Task.detached { try plan.validate() }.value
                message = "CUPS accepted the settings. Physical fit is unverified."
                isError = false
            } catch { show(error) }
        }
    }

    private func show(_ error: Error) {
        message = error.localizedDescription
        isError = true
    }
}

private struct ProofView: NSViewRepresentable {
    let bytes: Data

    final class Coordinator { var displayed: Data? }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.displayMode = .singlePage
        view.displaysPageBreaks = false
        view.autoScales = true
        view.backgroundColor = .white
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        if context.coordinator.displayed != bytes {
            view.document = PDFDocument(data: bytes)
            view.autoScales = true
            context.coordinator.displayed = bytes
        }
    }
}
