import BuilderCore
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static let builderTemplate = UTType(exportedAs: "local.card-envelope-builder.template", conformingTo: .json)
}

private struct BuilderTemplate: FileDocument {
    static var readableContentTypes: [UTType] { [.builderTemplate] }
    let design: Design

    init(design: Design) { self.design = design }

    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        design = try Design.decode(bytes)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: try design.encoded())
    }
}

struct TemplateControls: View {
    let design: Design

    @Environment(\.newDocument) private var newDocument
    @State private var importing = false
    @State private var exporting = false
    @State private var template: BuilderTemplate?
    @State private var error: String?

    var body: some View {
        Menu("Templates") {
            Button("New from Template…") { importing = true }
            Button("Save as Template…") {
                template = BuilderTemplate(design: design)
                exporting = true
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.builderTemplate]) { result in
            do {
                let url = try result.get()
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let design = try Design.decode(Data(contentsOf: url, options: .mappedIfSafe))
                newDocument(BuilderFile(design: design))
            } catch {
                self.error = error.localizedDescription
            }
        }
        .fileExporter(isPresented: $exporting, document: template, contentType: .builderTemplate,
                      defaultFilename: "Card & Envelope Template") { result in
            if case .failure(let error) = result { self.error = error.localizedDescription }
        }
        .alert("Couldn’t use the template", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: {
            Text(error ?? "")
        }
    }
}
