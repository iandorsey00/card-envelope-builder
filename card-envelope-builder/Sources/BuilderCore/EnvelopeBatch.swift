import CoreGraphics
import CoreText
import Foundation

public enum EnvelopeSides: String, CaseIterable, Identifiable {
    case front, back, both

    public var id: Self { self }
    public var title: String {
        switch self {
        case .front: return "Front only"
        case .back: return "Back only"
        case .both: return "Front and back"
        }
    }
}

public struct EnvelopeBatch: Decodable {
    struct Inscription: Decodable {
        let occasion: String
        let year: String
    }

    public struct Sheet: Equatable {
        public let number: Int
        public let isBack: Bool
        public var surface: Surface { isBack ? .envelopeBack : .envelope }
    }

    static let maximumBytes = 256_000
    private let schemaVersion: Int
    public let sender: [String]
    public let recipients: [[String]]
    private let back: Inscription?
    private var document: Design?

    private enum CodingKeys: String, CodingKey { case schemaVersion, sender, recipients, back }

    public init(design: Design) {
        schemaVersion = 1
        sender = Self.lines(design.sender)
        recipients = [Self.lines(design.recipient)] + (design.additionalRecipients ?? []).map(\.lines)
        back = design.hasBackInscription ? Inscription(occasion: design.occasion, year: design.date) : nil
        document = design
    }

    public init(sender: PostalAddress, recipients: [PostalAddress],
                occasion: String? = nil, year: String? = nil) throws {
        guard let first = recipients.first else { throw BuilderError("Choose at least one delivery address.") }
        var design = Design.newProject()
        design.sender = sender.text
        design.recipient = first.text
        design.additionalRecipients = Array(recipients.dropFirst())
        if let occasion, let year, PostalAddress.isValidLine(occasion), PostalAddress.isValidLine(year) {
            design.occasion = occasion
            design.date = year
        } else if occasion != nil || year != nil {
            throw BuilderError("Enter one line each for the back inscription and year.")
        }
        self.init(design: design)
    }

    public var hasBack: Bool { back != nil }
    public var preferredTypeface: EnvelopeTypeface? { document?.envelopeTypefaceChoice }
    public var sheets: [Sheet] { sheets(for: hasBack ? .both : .front) }

    public func sheets(for sides: EnvelopeSides) -> [Sheet] {
        let fronts = sides == .back ? [] : recipients.indices.map { Sheet(number: $0 + 1, isBack: false) }
        let backs = sides == .front ? [] : recipients.indices.map { Sheet(number: $0 + 1, isBack: true) }
        return fronts + backs
    }

    public static func load(_ url: URL) throws -> Self {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        return try decode(file.read(upToCount: maximumBytes + 1) ?? Data())
    }

    public static func decode(_ data: Data) throws -> Self {
        guard data.count <= maximumBytes else { throw BuilderError("The envelope batch exceeds the 256 KB limit.") }
        guard let batch = try? JSONDecoder().decode(Self.self, from: data), batch.schemaVersion == 1,
              !batch.recipients.isEmpty else {
            throw BuilderError("Choose a version 1 envelope JSON file with a sender and at least one recipient.")
        }
        guard PostalAddress.isValid(batch.sender) else { throw BuilderError("The sender needs a name and two to four address lines.") }
        for (index, address) in batch.recipients.enumerated() where !PostalAddress.isValid(address) {
            throw BuilderError("Recipient \(index + 1) needs a name and two to four address lines.")
        }
        if let back = batch.back, !PostalAddress.isValidLine(back.occasion) || !PostalAddress.isValidLine(back.year) {
            throw BuilderError("Enter one line each for the back inscription and year.")
        }
        return batch
    }

    private static func lines(_ text: String) -> [String] {
        text.isEmpty ? [] : text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
    }

    public func pdf(for sheet: Sheet, typeface: EnvelopeTypeface) throws -> Data {
        guard recipients.indices.contains(sheet.number - 1) else { throw BuilderError("Choose an envelope from this batch.") }
        var design = document ?? Design.newProject()
        design.envelopeTypefaceChoice = typeface
        design.sender = sender.joined(separator: "\n")
        let address = recipients[sheet.number - 1]
        design.recipient = (design.envelopeLayoutChoice == .centered && sheet.number > 1
                            ? Array(address.prefix(1)) : address).joined(separator: "\n")
        design.occasion = back?.occasion ?? ""
        design.date = back?.year ?? ""
        if sheet.isBack {
            guard hasBack else { throw BuilderError("Enter an occasion and date in the envelope back.") }
            guard PostalAddress.isValidLine(design.occasion), PostalAddress.isValidLine(design.date) else {
                throw BuilderError("Enter one line each for the back inscription and date.")
            }
        } else if design.envelopeLayoutChoice == .approved {
            guard PostalAddress.isValid(sender), PostalAddress.isValid(address) else {
                throw BuilderError("Enter a name and two to four lines for each address.")
            }
        }
        return try Artwork.pdf(design, surfaces: [sheet.surface])
    }
}

public enum EnvelopeTypeface: String, Codable, CaseIterable, Identifiable {
    case helveticaNow, helveticaNeue

    struct Fonts {
        let bold: CTFont
        let regular: CTFont
    }

    public var id: Self { self }
    public var title: String { self == .helveticaNow ? "Helvetica Now Display" : "Helvetica Neue" }
    public var isAvailable: Bool { (try? resolve()) != nil }

    func resolve() throws -> Fonts {
        let names = self == .helveticaNow ? ("HelveticaNowDisplay-Bd", "HelveticaNowDisplay-Regular")
            : ("HelveticaNeue-Bold", "HelveticaNeue")
        guard let bold = font(named: names.0), let regular = font(named: names.1) else {
            throw BuilderError("Both Bold and Regular must be available for \(title). Choose an available typeface.")
        }
        return Fonts(bold: bold, regular: regular)
    }

    private func font(named name: String) -> CTFont? {
        let font = CTFontCreateWithName(name as CFString, 25, nil)
        if CTFontCopyPostScriptName(font) as String == name { return font }
        guard self == .helveticaNow, let source = Self.localHelveticaNowFaces[name] else { return nil }
        return CTFontCreateWithGraphicsFont(source, 25, nil, nil)
    }

    private static let localHelveticaNowFaces: [String: CGFont] = {
        let names = Set(["HelveticaNowDisplay-Bd", "HelveticaNowDisplay-Regular"])
        let directory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Fonts", isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil,
                                                                  options: .skipsHiddenFiles)) ?? []
        var faces: [String: CGFont] = [:]
        for file in files.sorted(by: { $0.path < $1.path }) where ["otf", "ttf"].contains(file.pathExtension.lowercased()) {
            guard let provider = CGDataProvider(url: file as CFURL), let font = CGFont(provider),
                  let name = font.postScriptName as String?, names.contains(name), faces[name] == nil else { continue }
            faces[name] = font
            if faces.count == names.count { break }
        }
        return faces
    }()
}
