import BuilderCore
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static let builderProject = UTType(exportedAs: "local.card-envelope-builder.project", conformingTo: .json)
}

struct BuilderFile: FileDocument {
    static var readableContentTypes: [UTType] { [.builderProject] }
    var design = Design.blank

    init() {}

    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        design = try Design.decode(bytes)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: try design.encoded())
    }
}

struct PDFExport: FileDocument {
    static var readableContentTypes: [UTType] { [.pdf] }
    let bytes: Data

    init(bytes: Data) { self.bytes = bytes }

    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.bytes = bytes
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: bytes)
    }
}

@main
struct CardEnvelopeBuilderApp: App {
    var body: some Scene {
        DocumentGroup(newDocument: BuilderFile()) { file in
            Workspace(document: file.$document)
        }
        .defaultSize(width: 1200, height: 785)
    }
}
