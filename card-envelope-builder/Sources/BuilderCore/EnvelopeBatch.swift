import CoreGraphics
import CoreText
import Foundation

public struct EnvelopeBatch: Decodable {
    struct Inscription: Decodable {
        let occasion: String
        let year: String
    }

    public struct Sheet: Equatable {
        public let number: Int
        public let isBack: Bool
    }

    static let maximumBytes = 256_000
    private static let lineSpacing: CGFloat = 25
    private static let margin: CGFloat = 36
    private static let deliveryArea = CGRect(x: 36, y: 45, width: 576, height: 153)

    private let schemaVersion: Int
    public let sender: [String]
    public let recipients: [[String]]
    private let back: Inscription?

    public init(sender: PostalAddress, recipients: [PostalAddress],
                occasion: String? = nil, year: String? = nil) throws {
        guard !recipients.isEmpty else { throw BuilderError("Choose at least one delivery address.") }
        if let occasion, let year, PostalAddress.isValidLine(occasion), PostalAddress.isValidLine(year) {
            back = Inscription(occasion: occasion, year: year)
        } else if occasion == nil && year == nil {
            back = nil
        } else {
            throw BuilderError("Enter one line each for the back inscription and year.")
        }
        schemaVersion = 1
        self.sender = sender.lines
        self.recipients = recipients.map(\.lines)
    }

    public var sheets: [Sheet] {
        let fronts = recipients.indices.map { Sheet(number: $0 + 1, isBack: false) }
        guard back != nil else { return fronts }
        return fronts + recipients.indices.map { Sheet(number: $0 + 1, isBack: true) }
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

    public func pdf(for sheet: Sheet, typeface: EnvelopeTypeface) throws -> Data {
        guard recipients.indices.contains(sheet.number - 1) else { throw BuilderError("Choose an envelope from this batch.") }
        let fonts = try typeface.resolve()
        var page = CGRect(origin: .zero, size: Surface.envelope.size)
        let inset = page.insetBy(dx: Self.margin, dy: Self.margin)
        let bytes = NSMutableData()
        guard let consumer = CGDataConsumer(data: bytes as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &page, nil) else {
            throw BuilderError("The envelope proof couldn’t be created.")
        }
        do {
            context.beginPDFPage(nil)
            defer {
                context.endPDFPage()
                context.closePDF()
            }
            context.textMatrix = .identity
            if sheet.isBack {
                guard let back else { throw BuilderError("This batch has no back inscription.") }
                let inscription = NSMutableAttributedString(attributedString: Self.text(back.occasion + " ", font: fonts.bold))
                inscription.append(Self.text(back.year, font: fonts.regular))
                let line = CTLineCreateWithAttributedString(inscription)
                let bounds = Self.inkBounds(line)
                let origin = CGPoint(x: inset.minX - bounds.minX, y: inset.minY - bounds.minY)
                try Self.draw(line, at: origin, inside: inset, label: "Back inscription", fonts: fonts, in: context)
            } else {
                let lines = Self.lines(sender, fonts: fonts)
                let bounds = lines.enumerated().reduce(CGRect.null) { bounds, row in
                    bounds.union(Self.inkBounds(row.element).offsetBy(dx: 0, dy: -CGFloat(row.offset) * Self.lineSpacing))
                }
                let origin = CGPoint(x: inset.minX - bounds.minX, y: inset.maxY - bounds.maxY)
                try Self.draw(lines, at: origin, inside: inset, label: "Return address", fonts: fonts, in: context)
                try Self.draw(Self.lines(recipients[sheet.number - 1], fonts: fonts), at: CGPoint(x: 234, y: 176.12),
                              inside: Self.deliveryArea, label: "Delivery address", fonts: fonts, in: context)
            }
        }
        return bytes as Data
    }

    private static func text(_ value: String, font: CTFont) -> NSAttributedString {
        NSAttributedString(string: value, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): Ink.charcoal.color
        ])
    }

    private static func lines(_ address: [String], fonts: EnvelopeTypeface.Fonts) -> [CTLine] {
        address.enumerated().map { index, value in
            CTLineCreateWithAttributedString(text(value, font: index == 0 ? fonts.bold : fonts.regular))
        }
    }

    private static func inkBounds(_ line: CTLine) -> CGRect {
        CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
    }

    private static func draw(_ lines: [CTLine], at origin: CGPoint, inside bounds: CGRect, label: String,
                             fonts: EnvelopeTypeface.Fonts, in context: CGContext) throws {
        for (index, line) in lines.enumerated() {
            let point = CGPoint(x: origin.x, y: origin.y - CGFloat(index) * lineSpacing)
            try draw(line, at: point, inside: bounds, label: "\(label), line \(index + 1)", fonts: fonts, in: context)
        }
    }

    private static func draw(_ line: CTLine, at point: CGPoint, inside area: CGRect, label: String,
                             fonts: EnvelopeTypeface.Fonts, in context: CGContext) throws {
        let bounds = inkBounds(line).offsetBy(dx: point.x, dy: point.y)
        guard !bounds.isEmpty, area.contains(bounds) else {
            throw BuilderError("\(label) doesn’t fit. Shorten the text and prepare the batch again.")
        }
        let names = [CTFontCopyPostScriptName(fonts.bold) as String, CTFontCopyPostScriptName(fonts.regular) as String]
        for run in CTLineGetGlyphRuns(line) as! [CTRun] {
            let font = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont
            var glyphs = [CGGlyph](repeating: 0, count: CTRunGetGlyphCount(run))
            CTRunGetGlyphs(run, CFRangeMake(0, 0), &glyphs)
            guard names.contains(CTFontCopyPostScriptName(font) as String), !glyphs.contains(0) else {
                throw BuilderError("\(label) contains a character unavailable in the selected typeface.")
            }
        }
        context.textPosition = point
        CTLineDraw(line, context)
    }
}

public enum EnvelopeTypeface: String, CaseIterable, Identifiable {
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
