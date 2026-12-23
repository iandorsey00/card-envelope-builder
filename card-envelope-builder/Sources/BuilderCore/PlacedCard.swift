import CoreGraphics
import CoreText
import Foundation
import ImageIO

public struct SheetRect: Codable {
    public var x: Double
    public var top: Double
    public var width: Double
    public var height: Double

    var topLeftRect: CGRect { CGRect(x: x, y: top, width: width, height: height) }

    mutating func move(by offset: CanvasOffset) {
        x += offset.x
        top += offset.y
    }

    func drawingRect(pageHeight: Double) -> CGRect {
        CGRect(x: x, y: pageHeight - top - height, width: width, height: height)
    }

    func fits(_ page: CGSize) -> Bool {
        [x, top, width, height].allSatisfy(\.isFinite) && x >= 0 && top >= 0 && width > 0 && height > 0 &&
            x + width <= page.width && top + height <= page.height
    }
}

public struct PlacedArtwork: Codable {
    public var image: Data
    public var frame: SheetRect
}

public struct PlacedGreeting: Codable {
    public var text: String
    public var centerX: Double
    public var inkTop: Double
    public var size: Double
    public var tracking: Double
}

public struct PlacedKnockoutLabel: Codable {
    public var text: String
    public var frame: SheetRect
    public var radius: Double
    public var baseline: Double
    public var size: Double
}

public struct PlacedQR: Codable {
    public var rows: [String]
    public var frame: SheetRect
    public var sourceURL: String?
}

public struct PlacedCardSheet: Codable {
    public var artwork: PlacedArtwork
    public var greeting: PlacedGreeting?
    public var label: PlacedKnockoutLabel?
    public var qr: PlacedQR?

    mutating func move(_ object: CanvasObjectID, by offset: CanvasOffset) {
        switch object {
        case .artwork: artwork.frame.move(by: offset)
        case .greeting:
            greeting?.centerX += offset.x
            greeting?.inkTop += offset.y
        case .label:
            label?.frame.move(by: offset)
            label?.baseline += offset.y
        case .qr: qr?.frame.move(by: offset)
        default: break
        }
    }
}

public struct PlacedCard: Codable {
    public var foldX: Double
    public var outside: PlacedCardSheet
    public var inside: PlacedCardSheet

    func sheet(_ surface: Surface) -> PlacedCardSheet? {
        switch surface {
        case .outside: return outside
        case .inside: return inside
        case .envelope, .envelopeBack: return nil
        }
    }

    func validate() throws {
        guard foldX.isFinite, (0...792).contains(foldX) else { throw BuilderError("Enter a fold position within the card sheet.") }
        for sheet in [outside, inside] {
            guard sheet.artwork.frame.fits(Surface.outside.size), sheet.artwork.image.count <= 8_000_000,
                  let input = CGImageSourceCreateWithData(sheet.artwork.image as CFData, nil),
                  let info = CGImageSourceCopyPropertiesAtIndex(input, 0, nil) as? [CFString: Any],
                  let width = info[kCGImagePropertyPixelWidth] as? Int, let height = info[kCGImagePropertyPixelHeight] as? Int,
                  (1...4000).contains(width), (1...4000).contains(height), CGImageSourceCreateImageAtIndex(input, 0, nil) != nil else {
                throw BuilderError("The card’s embedded artwork is invalid or falls outside the sheet.")
            }
            if let greeting = sheet.greeting {
                guard greeting.text.utf8.count <= 512, !greeting.text.contains(where: \.isNewline),
                      (0...792).contains(greeting.centerX), (0...612).contains(greeting.inkTop),
                      (1...150).contains(greeting.size), (-10...10).contains(greeting.tracking) else {
                    throw BuilderError("The greeting must be a single line with valid position, size and tracking.")
                }
            }
            if let label = sheet.label {
                guard label.text.utf8.count <= 512, !label.text.contains(where: \.isNewline),
                      label.frame.fits(Surface.outside.size), (0...min(label.frame.width,label.frame.height)/2).contains(label.radius),
                      (label.frame.top...label.frame.top + label.frame.height).contains(label.baseline), (1...80).contains(label.size) else {
                    throw BuilderError("The label text and settings must fit the rounded box on the sheet.")
                }
            }
            if let qr = sheet.qr {
                let count = qr.rows.count
                guard (21...177).contains(count), qr.frame.width == qr.frame.height, qr.frame.fits(Surface.outside.size),
                      qr.rows.allSatisfy({ $0.utf8.count == count && $0.utf8.allSatisfy { $0 == 48 || $0 == 49 } }) else {
                    throw BuilderError("The QR layer must be a square module grid inside the sheet.")
                }
            }
        }
    }
}

enum PlacedCardRenderer {
    private static let greetingFont = "HelveticaNeue-Bold"
    private static let labelFont = "Menlo-Regular"
    private static let white = CGColor(gray: 1, alpha: 1)
    private static let black = CGColor(gray: 0, alpha: 1)

    private static func font(_ name: String, _ size: Double) -> CTFont? {
        let candidate = CTFontCreateWithName(name as CFString, size, nil)
        return CTFontCopyPostScriptName(candidate) as String == name ? candidate : nil
    }

    private static func line(_ text: String, _ font: CTFont, _ tracking: Double, _ color: CGColor) -> CTLine {
        let attributes = [kCTFontAttributeName as String: font, kCTKernAttributeName as String: tracking,
                          kCTForegroundColorAttributeName as String: color] as CFDictionary
        return CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, text as CFString, attributes))
    }

    private static func greetingLine(_ item: PlacedGreeting, font: CTFont) -> (CTLine, CGPoint) {
        let text = line(item.text, font, item.tracking, black)
        let bounds = CTLineGetBoundsWithOptions(text, .useGlyphPathBounds)
        return (text, CGPoint(x: item.centerX - CTLineGetTypographicBounds(text, nil, nil, nil) / 2,
                              y: 612 - item.inkTop - bounds.maxY))
    }

    private static func labelLine(_ item: PlacedKnockoutLabel, font: CTFont) -> (CTLine, CGPoint) {
        let text = line(item.text, font, 0, white)
        return (text, CGPoint(x: item.frame.x + item.frame.width / 2 - CTLineGetTypographicBounds(text, nil, nil, nil) / 2,
                              y: 612 - item.baseline))
    }

    static func canvasObjects(_ sheet: PlacedCardSheet) -> [CanvasObject] {
        var objects = [CanvasObject(id: .artwork, frame: sheet.artwork.frame.topLeftRect)]
        if let qr = sheet.qr {
            objects.append(CanvasObject(id: .qr, frame: qr.frame.topLeftRect))
        }
        if let label = sheet.label {
            let frame = label.frame.topLeftRect
            var bounds: CGRect?
            if !label.text.isEmpty, let font = font(labelFont, label.size) {
                let (line, point) = labelLine(label, font: font)
                let ink = Artwork.inkBounds(line, at: point)
                if !ink.isEmpty { bounds = Artwork.topLeft(ink, height: 612) }
            }
            objects.append(CanvasObject(id: .label, frame: frame, inkBounds: bounds,
                                        baselines: bounds == nil ? [] : [label.baseline]))
        }
        if let greeting = sheet.greeting, !greeting.text.isEmpty, let font = font(greetingFont, greeting.size) {
            let (line, point) = greetingLine(greeting, font: font)
            let ink = Artwork.inkBounds(line, at: point)
            if !ink.isEmpty {
                let bounds = Artwork.topLeft(ink, height: 612)
                let left = min(greeting.centerX, bounds.minX)
                let right = max(greeting.centerX, bounds.maxX)
                let frame = CGRect(x: left, y: bounds.minY, width: right - left, height: bounds.height)
                objects.append(CanvasObject(id: .greeting, frame: frame, inkBounds: bounds, baselines: [612 - point.y]))
            }
        }
        return objects
    }

    static func missingFont(_ sheet: PlacedCardSheet) -> String? {
        if let text = sheet.greeting, !text.text.isEmpty, font(greetingFont, text.size) == nil { return greetingFont }
        if let label = sheet.label, !label.text.isEmpty, font(labelFont, label.size) == nil { return labelFont }
        return nil
    }

    static func overflow(_ sheet: PlacedCardSheet) -> [String] {
        var issues: [String] = []
        if let item = sheet.greeting, !item.text.isEmpty, let font = font(greetingFont, item.size) {
            let (line, point) = greetingLine(item, font: font)
            let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds).offsetBy(dx: point.x, dy: point.y)
            if !CGRect(x: 0, y: 0, width: 792, height: 612).contains(bounds) { issues.append("Greeting") }
        }
        if let item = sheet.label, !item.text.isEmpty, let font = font(labelFont, item.size) {
            let (line, point) = labelLine(item, font: font)
            let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds).offsetBy(dx: point.x, dy: point.y)
            if !item.frame.drawingRect(pageHeight: 612).insetBy(dx: 3, dy: 2).contains(bounds) { issues.append("Regex label") }
        }
        return issues
    }

    static func draw(_ sheet: PlacedCardSheet, foldX: Double, in context: CGContext, guides: Bool) {
        context.saveGState()
        defer { context.restoreGState() }
        context.setFillColor(white)
        context.fill(CGRect(x: 0, y: 0, width: 792, height: 612))
        if let image = CGImageSourceCreateWithData(sheet.artwork.image as CFData, nil),
           let pixels = CGImageSourceCreateImageAtIndex(image, 0, nil) {
            context.interpolationQuality = .high
            context.draw(pixels, in: sheet.artwork.frame.drawingRect(pageHeight: 612))
        }
        if let qr = sheet.qr, !qr.rows.isEmpty {
            let frame = qr.frame.drawingRect(pageHeight: 612)
            let module = frame.width / Double(qr.rows.count)
            context.setFillColor(white)
            context.fill(frame)
            let dots = CGMutablePath()
            for (y, row) in qr.rows.enumerated() {
                for (x, byte) in row.utf8.enumerated() where byte == 49 {
                    dots.addRect(CGRect(x: frame.minX + Double(x) * module, y: frame.maxY - Double(y + 1) * module,
                                        width: module, height: module))
                }
            }
            context.setFillColor(black)
            context.addPath(dots)
            context.fillPath()
        }
        context.setBlendMode(.normal)
        context.textMatrix = .identity
        if let item = sheet.label {
            let frame = item.frame.drawingRect(pageHeight: 612)
            context.setFillColor(black)
            context.addPath(CGPath(roundedRect: frame, cornerWidth: item.radius, cornerHeight: item.radius, transform: nil))
            context.fillPath()
            if let font = font(labelFont, item.size) {
                let (line, point) = labelLine(item, font: font)
                context.textPosition = point
                CTLineDraw(line, context)
            }
        }
        if let item = sheet.greeting, let font = font(greetingFont, item.size) {
            let (line, point) = greetingLine(item, font: font)
            context.textPosition = point
            CTLineDraw(line, context)
        }
        if guides {
            context.setStrokeColor(CGColor(gray: 0.45, alpha: 0.65))
            context.setLineWidth(0.8)
            context.setLineDash(phase: 0, lengths: [4, 5])
            context.strokeLineSegments(between: [CGPoint(x: foldX, y: 0), CGPoint(x: foldX, y: 612)])
        }
    }
}
