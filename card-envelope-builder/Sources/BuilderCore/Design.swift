import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum Ink: String, Codable, CaseIterable, Identifiable {
    case pine, terracotta, charcoal

    public var id: Self { self }
    public var title: String { rawValue.capitalized }

    public var color: CGColor {
        switch self {
        case .pine: return CGColor(red: 0.12, green: 0.26, blue: 0.21, alpha: 1)
        case .terracotta: return CGColor(red: 0.44, green: 0.19, blue: 0.14, alpha: 1)
        case .charcoal: return CGColor(red: 0.136, green: 0.121, blue: 0.124, alpha: 1)
        }
    }
}

public enum DesignLayout: String, Codable, CaseIterable, Identifiable {
    case archive, folded

    public var id: Self { self }
    public var title: String { self == .archive ? "Centered card and envelope" : "Folded card and postal envelope" }
}

public enum EnvelopeLayout: String, Codable, CaseIterable, Identifiable {
    case approved, postal, centered

    public var id: Self { self }
    public var title: String {
        switch self {
        case .approved: return "Envelope"
        case .postal: return "Postal (legacy)"
        case .centered: return "Centered (legacy)"
        }
    }
}

public enum ArchiveTypeface: String, Codable, CaseIterable, Identifiable {
    case original, helveticaNeue

    public var id: Self { self }
    public var title: String { self == .original ? "Helvetica Now Display Bold" : "Helvetica Neue Bold" }
    var postScriptName: String { self == .original ? "HelveticaNowDisplay-Bd" : "HelveticaNeue-Bold" }

    public var isAvailable: Bool {
        let resolved = CTFontCreateWithName(postScriptName as CFString, 12, nil)
        return CTFontCopyPostScriptName(resolved) as String == postScriptName
    }
}

public struct BuilderError: LocalizedError {
    public let errorDescription: String?
    public init(_ message: String) { errorDescription = message }
}

public struct Design: Codable {
    public static let maximumFileBytes = 24_000_000
    private static let maximumPhotoBytes = 8_000_000
    public let schemaVersion: Int
    public var headline: String
    public var subtitle: String
    public var backNote: String
    public var message: String
    public var closing: String
    public var sender: String
    public var recipient: String
    public var ink: Ink
    public var photo: Data?
    public var insidePhoto: Data? = nil
    public var layout: DesignLayout? = nil
    public var archiveTypeface: ArchiveTypeface? = nil
    public var placedCard: PlacedCard? = nil
    public var envelopeLayout: EnvelopeLayout? = nil
    public var envelopeTypeface: EnvelopeTypeface? = nil
    public var additionalRecipients: [PostalAddress]? = nil
    private var envelopeOccasion: String? = nil
    private var envelopeDate: String? = nil
    private var sheetGuides: [SheetGuide]? = nil
    private var canvasOffsets: [String: CanvasOffset]? = nil

    public var guides: [SheetGuide] {
        get { sheetGuides ?? [] }
        set { sheetGuides = newValue.isEmpty ? nil : newValue }
    }

    public var envelopeLayoutChoice: EnvelopeLayout {
        get { envelopeLayout ?? (layoutChoice == .archive ? .centered : .postal) }
        set { envelopeLayout = newValue }
    }

    public var envelopeTypefaceChoice: EnvelopeTypeface {
        get { envelopeTypeface ?? .helveticaNeue }
        set { envelopeTypeface = newValue }
    }

    public var occasion: String {
        get { envelopeOccasion ?? "" }
        set { envelopeOccasion = newValue.isEmpty ? nil : newValue }
    }

    public var date: String {
        get { envelopeDate ?? "" }
        set { envelopeDate = newValue.isEmpty ? nil : newValue }
    }

    public var hasBackInscription: Bool { !occasion.isEmpty || !date.isEmpty }

    public static func newProject(typeface: EnvelopeTypeface = .helveticaNeue) -> Self {
        var design = blank
        design.envelopeLayoutChoice = .approved
        design.envelopeTypefaceChoice = typeface
        return design
    }

    public func guides(on surface: Surface) -> [SheetGuide] {
        guides.filter { $0.scope.includes(surface) }
    }

    public func guideMargin(on surface: Surface) -> Double {
        EnvelopeArtwork.usesApprovedLayout(self, on: surface) ? EnvelopeArtwork.margin : 24
    }

    public func foldPosition(on surface: Surface) -> Double? {
        guard !surface.isEnvelope else { return nil }
        return placedCard?.foldX ?? (layoutChoice == .folded ? surface.size.width / 2 : nil)
    }

    private func offsetKey(for object: CanvasObjectID, on surface: Surface) -> String {
        if surface == .envelopeBack || (surface == .envelope && envelopeLayoutChoice == .approved) {
            return "envelope.\(object.rawValue)"
        }
        if surface == .envelope {
            return "\(envelopeLayoutChoice == .centered ? DesignLayout.archive.rawValue : DesignLayout.folded.rawValue).\(object.rawValue)"
        }
        return "\(layoutChoice.rawValue).\(object.rawValue)"
    }

    func storedOffset(for object: CanvasObjectID, on surface: Surface) -> CanvasOffset {
        canvasOffsets?[offsetKey(for: object, on: surface)] ?? .zero
    }

    func offset(for object: CanvasObjectID, frame: CGRect, on surface: Surface) -> CanvasOffset {
        let saved = storedOffset(for: object, on: surface)
        return CanvasOffset(x: min(surface.size.width - frame.maxX, max(-frame.minX, saved.x)),
                            y: min(frame.minY, max(frame.maxY - surface.size.height, saved.y)))
    }

    public mutating func move(_ object: CanvasObjectID, on surface: Surface, by offset: CanvasOffset) {
        if var sheet = placedCard?.sheet(surface) {
            sheet.move(object, by: offset)
            if surface == .outside { placedCard?.outside = sheet }
            if surface == .inside { placedCard?.inside = sheet }
        } else if object.usesLayoutOffset && offset != .zero {
            guard let old = Artwork.canvasOffset(for: object, in: self, on: surface) else { return }
            let updated = CanvasOffset(x: old.x + offset.x, y: old.y + offset.y)
            guard updated.isValid else { return }
            var offsets = canvasOffsets ?? [:]
            offsets[offsetKey(for: object, on: surface)] = updated == .zero ? nil : updated
            canvasOffsets = offsets.isEmpty ? nil : offsets
        }
    }

    public var layoutChoice: DesignLayout {
        get { layout ?? .folded }
        set { layout = newValue }
    }

    public var typefaceChoice: ArchiveTypeface {
        get { archiveTypeface ?? .helveticaNeue }
        set { archiveTypeface = newValue }
    }

    public static let blank = Design(
        schemaVersion: 1, headline: "", subtitle: "", backNote: "", message: "", closing: "", sender: "",
        recipient: "", ink: .charcoal, photo: nil, layout: .folded
    )

    public static func decode(_ data: Data) throws -> Self {
        guard data.count <= maximumFileBytes else { throw BuilderError("This project exceeds the 24 MB file limit.") }
        let design = try JSONDecoder().decode(Self.self, from: data)
        try design.validate()
        return design
    }

    public func encoded() throws -> Data {
        try validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(self)
        guard data.count <= Self.maximumFileBytes else { throw BuilderError("This project exceeds the 24 MB file limit.") }
        return data
    }

    private func validate() throws {
        guard (schemaVersion == 1 && placedCard == nil) || (schemaVersion == 2 && placedCard != nil) else {
            throw BuilderError("This project uses an unsupported file version.")
        }
        try placedCard?.validate()
        guard guides.count <= SheetGuide.maximumCount, Set(guides.map(\.id)).count == guides.count,
              guides.allSatisfy(\.isValid) else {
            throw BuilderError("The project contains invalid sheet guides.")
        }
        if let canvasOffsets {
            let objects = CanvasObjectID.allCases.filter(\.usesLayoutOffset)
            let keys = Set((DesignLayout.allCases.map(\.rawValue) + ["envelope"]).flatMap { layout in
                objects.map { "\(layout).\($0.rawValue)" }
            })
            guard canvasOffsets.allSatisfy({ keys.contains($0.key) && $0.value.isValid }) else {
                throw BuilderError("The project contains invalid artwork positions.")
            }
        }
        guard [headline, subtitle, backNote, message, closing, sender, recipient, occasion, date].allSatisfy({ $0.utf8.count <= 12_000 }) else {
            throw BuilderError("A text field exceeds the project’s 12 KB limit.")
        }
        guard (additionalRecipients?.count ?? 0) < AddressBook.maximumRecords else {
            throw BuilderError("This project has too many envelope recipients.")
        }
        for photo in [photo, insidePhoto].compactMap({ $0 }) {
            guard photo.count <= Self.maximumPhotoBytes,
                  let source = CGImageSourceCreateWithData(photo as CFData, nil),
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? Int,
                  let height = properties[kCGImagePropertyPixelHeight] as? Int,
                  (1...2400).contains(width), (1...2400).contains(height),
                  CGImageSourceCreateImageAtIndex(source, 0, nil) != nil else {
                throw BuilderError("The embedded photograph is unreadable or exceeds the project’s image limits.")
            }
        }
    }

    public mutating func importPhoto(from url: URL, on surface: Surface = .outside) throws {
        guard !surface.isEnvelope else { throw BuilderError("Select a card side to add a photo.") }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 2400
              ] as CFDictionary) else { throw BuilderError("Choose a photo in a format macOS can read.") }
        let bytes = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(bytes, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw BuilderError("Could not embed the photograph.")
        }
        CGImageDestinationAddImage(destination, thumbnail, [kCGImageDestinationLossyCompressionQuality: 0.94] as CFDictionary)
        guard CGImageDestinationFinalize(destination), bytes.length <= Self.maximumPhotoBytes else {
            throw BuilderError("Could not fit the photograph within the 8 MB image limit.")
        }
        if surface == .inside {
            insidePhoto = bytes as Data
        } else {
            photo = bytes as Data
        }
    }
}
