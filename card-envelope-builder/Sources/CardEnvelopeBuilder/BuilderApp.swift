import BuilderCore
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static let builderProject = UTType(exportedAs: "local.card-envelope-builder.project", conformingTo: .json)
}

struct BuilderFile: FileDocument {
    static var readableContentTypes: [UTType] { [.builderProject] }
    var design = Design.blank

    init(design: Design = .blank) { self.design = design }

    static func newDocument(store: AddressBookStore = .local) -> Self {
        var design = Design.newProject(typeface: EnvelopePreferences.typeface)
        if let saved = try? store.load().defaultReturnAddress {
            design.sender = saved.address.text
        }
        return Self(design: design)
    }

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

enum EnvelopePreferences {
    static let key = "DefaultEnvelopeTypeface"

    static var typeface: EnvelopeTypeface {
        get {
            guard let value = UserDefaults.standard.string(forKey: key),
                  let font = EnvelopeTypeface(rawValue: value), font.isAvailable else { return .helveticaNeue }
            return font
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }
}

@main
@MainActor
struct CardEnvelopeBuilderApp: App {
    @StateObject private var envelopeSession = EnvelopeBatchSession()
    @StateObject private var addressBook = AddressBookSession()
    @StateObject private var updater = AppUpdate()

    var body: some Scene {
        DocumentGroup(newDocument: BuilderFile.newDocument()) { file in
            Workspace(document: file.$document)
                .environmentObject(addressBook)
        }
        .defaultSize(width: 1200, height: 785)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { updater.check() }
                    .disabled(updater.checking)
            }
            CommandGroup(after: .newItem) {
                OpenEnvelopeBatch()
                OpenAddressBook()
            }
        }

        Window("Envelope Batch", id: "envelope-batch") {
            EnvelopeBatchWindow(session: envelopeSession)
                .environmentObject(addressBook)
        }
        .defaultSize(width: 900, height: 730)

        Window("Address Book", id: "address-book") {
            AddressBookWindow()
                .environmentObject(addressBook)
        }
        .defaultSize(width: 720, height: 500)
    }
}

struct OpenEnvelopeBatch: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Envelope Batch…") { openWindow(id: "envelope-batch") }
    }
}
