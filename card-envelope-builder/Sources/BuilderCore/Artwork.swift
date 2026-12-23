import AppKit
import CoreGraphics
import CoreText
import Foundation
import ImageIO

public enum Artwork {
    private struct TextBox {
        let id: CanvasObjectID
        let name: String
        let value: String
        var bounds: CGRect
        let font: String
        let size: CGFloat
        var centered = true
        var baseline: CGFloat? = nil
        var rows = 1
        var trailing = false
    }

    private static func textBoxes(_ design: Design, _ surface: Surface) -> [TextBox] {
        defaultTextBoxes(design, surface).map { original in
            var box = original
            let offset = design.offset(for: box.id, frame: box.bounds, on: surface)
            box.bounds = box.bounds.offsetBy(dx: offset.x, dy: -offset.y)
            box.baseline = box.baseline.map { $0 - offset.y }
            return box
        }
    }

    private static func defaultTextBoxes(_ design: Design, _ surface: Surface) -> [TextBox] {
        if surface == .envelope ? design.envelopeLayoutChoice == .centered : design.layoutChoice == .archive {
            return centeredTextBoxes(design, surface)
        }
        switch surface {
        case .outside:
            return [
                TextBox(id: .headline, name: "Cover title", value: design.headline,
                        bounds: CGRect(x: 435, y: design.photo == nil ? 195 : 112, width: 318, height: 150),
                        font: "Georgia", size: design.photo == nil ? 42 : 34),
                TextBox(id: .subtitle, name: "Cover subtitle", value: design.subtitle,
                        bounds: CGRect(x: 448, y: design.photo == nil ? 144 : 70, width: 292, height: 44),
                        font: "Helvetica Neue", size: 12),
                TextBox(id: .backNote, name: "Back note", value: design.backNote,
                        bounds: CGRect(x: 47, y: 44, width: 302, height: 42), font: "Helvetica Neue", size: 11)
            ]
        case .inside:
            return [
                TextBox(id: .message, name: "Message", value: design.message,
                        bounds: CGRect(x: 456, y: 208, width: 276, height: 210), font: "Georgia", size: 23, centered: false),
                TextBox(id: .closing, name: "Closing", value: design.closing,
                        bounds: CGRect(x: 456, y: 109, width: 276, height: 82), font: "Helvetica Neue", size: 14, centered: false)
            ]
        case .envelope:
            return [
                TextBox(id: .sender, name: "Return address", value: design.sender,
                        bounds: CGRect(x: 43, y: 272, width: 246, height: 116), font: "Helvetica Neue", size: 12, centered: false),
                TextBox(id: .recipient, name: "Delivery address", value: design.recipient,
                        bounds: CGRect(x: 263, y: 71, width: 312, height: 165), font: "Helvetica Neue", size: 18, centered: false)
            ]
        case .envelopeBack: return []
        }
    }

    private static func centeredTextBoxes(_ design: Design, _ surface: Surface) -> [TextBox] {
        let font = design.typefaceChoice.postScriptName
        switch surface {
        case .outside:
            return [
                TextBox(id: .headline, name: "Cover title", value: design.headline, bounds: CGRect(x: 36, y: 252, width: 720, height: 104),
                        font: font, size: 60, baseline: 280),
                TextBox(id: .subtitle, name: "Cover subtitle", value: design.subtitle, bounds: CGRect(x: 36, y: 198, width: 720, height: 40),
                        font: font, size: 20, baseline: 212),
                TextBox(id: .backNote, name: "Back note", value: design.backNote, bounds: CGRect(x: 36, y: 36, width: 324, height: 42),
                        font: font, size: 18, centered: false, baseline: 48)
            ]
        case .inside:
            return [
                TextBox(id: .message, name: "Message", value: design.message, bounds: CGRect(x: 432, y: 126, width: 324, height: 450),
                        font: font, size: 38, centered: false, baseline: 526, rows: 8),
                TextBox(id: .closing, name: "Closing", value: design.closing, bounds: CGRect(x: 432, y: 36, width: 324, height: 68),
                        font: font, size: 30, centered: false, baseline: 56, trailing: true)
            ]
        case .envelope:
            return [
                TextBox(id: .recipient, name: "Recipient name", value: design.recipient, bounds: CGRect(x: 36, y: 168, width: 576, height: 96),
                        font: font, size: 52, baseline: 202)
            ]
        case .envelopeBack: return []
        }
    }

    private static func attributed(_ text: String, box: TextBox, ink: CGColor) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = box.centered ? .center : .left
        paragraph.lineSpacing = box.size * 0.12
        paragraph.lineBreakMode = .byWordWrapping
        return NSAttributedString(string: text, attributes: [
            .font: CTFontCreateWithName(box.font as CFString, box.size, nil),
            .foregroundColor: NSColor(cgColor: ink) ?? .black,
            .paragraphStyle: paragraph
        ])
    }

    private static func makeFrame(_ box: TextBox, ink: CGColor) -> CTFrame {
        let line = attributed(box.value, box: box, ink: ink)
        return CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(line), CFRange(location: 0, length: 0),
                                       CGPath(rect: box.bounds, transform: nil), nil)
    }

    private static func fixedLines(_ box: TextBox, ink: CGColor) -> [CTLine] {
        box.value.split(separator: "\n", omittingEmptySubsequences: false)
            .map { CTLineCreateWithAttributedString(attributed(String($0), box: box, ink: ink)) }
    }

    private static func fixedLineOrigins(_ box: TextBox, baseline: CGFloat, ink: CGColor) -> [(CTLine, CGPoint)] {
        fixedLines(box, ink: ink).prefix(box.rows).enumerated().map { index, line in
            let width = CTLineGetTypographicBounds(line, nil, nil, nil)
            let x = box.centered ? box.bounds.midX - width / 2 : box.trailing ? box.bounds.maxX - width : box.bounds.minX
            return (line, CGPoint(x: x, y: baseline - CGFloat(index) * box.size * 1.2))
        }
    }

    private static func defaultPhotoFrame(_ design: Design, on surface: Surface) -> CGRect {
        design.layoutChoice == .archive || surface == .inside
            ? CGRect(origin: .zero, size: surface.size) : CGRect(x: 440, y: 275, width: 308, height: 267)
    }

    private static func photoFrame(_ design: Design, on surface: Surface) -> CGRect {
        let frame = defaultPhotoFrame(design, on: surface)
        let offset = design.offset(for: surface == .inside ? .insidePhoto : .photo, frame: frame, on: surface)
        return frame.offsetBy(dx: offset.x, dy: -offset.y)
    }

    static func canvasOffset(for object: CanvasObjectID, in design: Design, on surface: Surface) -> CanvasOffset? {
        if EnvelopeArtwork.usesApprovedLayout(design, on: surface) {
            return EnvelopeArtwork.offset(object, design: design, on: surface)
        }
        if (object == .photo && surface == .outside) || (object == .insidePhoto && surface == .inside) {
            return design.offset(for: object, frame: defaultPhotoFrame(design, on: surface), on: surface)
        }
        guard let box = defaultTextBoxes(design, surface).first(where: { $0.id == object }) else { return nil }
        return design.offset(for: object, frame: box.bounds, on: surface)
    }

    private static func frameLineOrigins(_ frame: CTFrame, in box: CGRect) -> [(CTLine, CGPoint)] {
        let lines = CTFrameGetLines(frame) as! [CTLine]
        guard !lines.isEmpty else { return [] }
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
        return zip(lines, origins).map { line, point in
            (line, CGPoint(x: point.x + box.minX, y: point.y + box.minY))
        }
    }

    static func topLeft(_ rect: CGRect, height: Double) -> CGRect {
        CGRect(x: rect.minX, y: height - rect.maxY, width: rect.width, height: rect.height)
    }

    static func inkBounds(_ line: CTLine, at point: CGPoint) -> CGRect {
        CTLineGetBoundsWithOptions(line, .useGlyphPathBounds).offsetBy(dx: point.x, dy: point.y)
    }

    public static func canvasObjects(_ design: Design, on surface: Surface) -> [CanvasObject] {
        if let sheet = design.placedCard?.sheet(surface) { return PlacedCardRenderer.canvasObjects(sheet) }
        if EnvelopeArtwork.usesApprovedLayout(design, on: surface) {
            return EnvelopeArtwork.objects(design, on: surface)
        }
        let height = surface.size.height
        var objects: [CanvasObject] = []
        let photo = surface == .inside ? design.insidePhoto : design.photo
        if !surface.isEnvelope, photo != nil {
            objects.append(CanvasObject(id: surface == .inside ? .insidePhoto : .photo,
                                        frame: topLeft(photoFrame(design, on: surface), height: height)))
        }
        guard !requiresArchiveFont(design, on: surface) else { return objects }
        let ink = design.ink.color
        for box in textBoxes(design, surface) where !box.value.isEmpty {
            let lines = box.baseline.map { fixedLineOrigins(box, baseline: $0, ink: ink) }
                ?? frameLineOrigins(makeFrame(box, ink: ink), in: box.bounds)
            var bounds = CGRect.null
            var baselines: [Double] = []
            for (line, point) in lines {
                let glyphs = inkBounds(line, at: point).intersection(box.bounds)
                if !glyphs.isEmpty {
                    bounds = bounds.union(glyphs)
                    baselines.append(height - point.y)
                }
            }
            guard !bounds.isNull else { continue }
            objects.append(CanvasObject(id: box.id, frame: topLeft(box.bounds, height: height),
                                        inkBounds: topLeft(bounds, height: height), baselines: baselines))
        }
        return objects
    }

    public static func overflowingFields(_ design: Design, on surface: Surface) -> [String] {
        if let sheet = design.placedCard?.sheet(surface) { return PlacedCardRenderer.overflow(sheet) }
        guard !requiresArchiveFont(design, on: surface) else { return [] }
        if EnvelopeArtwork.usesApprovedLayout(design, on: surface) {
            return EnvelopeArtwork.problems(design, on: surface)
        }
        return textBoxes(design, surface).compactMap { box in
            let count = box.value.utf16.count
            guard count > 0 else { return nil }
            if box.baseline != nil {
                let lines = fixedLines(box, ink: design.ink.color)
                return lines.count > box.rows || lines.contains { CTLineGetTypographicBounds($0, nil, nil, nil) > box.bounds.width }
                    ? box.name : nil
            }
            return CTFrameGetVisibleStringRange(makeFrame(box, ink: design.ink.color)).length < count ? box.name : nil
        }
    }

    public static func requiresArchiveFont(_ design: Design, on surface: Surface) -> Bool {
        if let sheet = design.placedCard?.sheet(surface) { return PlacedCardRenderer.missingFont(sheet) != nil }
        if EnvelopeArtwork.usesApprovedLayout(design, on: surface) {
            return EnvelopeArtwork.hasText(design, on: surface) && !design.envelopeTypefaceChoice.isAvailable
        }
        let centered = surface == .envelope ? design.envelopeLayoutChoice == .centered : design.layoutChoice == .archive
        return centered && !design.typefaceChoice.isAvailable &&
            textBoxes(design, surface).contains { !$0.value.isEmpty }
    }

    public static func draw(_ design: Design, on surface: Surface, in context: CGContext, guides: Bool) {
        if let card = design.placedCard, let sheet = card.sheet(surface) {
            PlacedCardRenderer.draw(sheet, foldX: card.foldX, in: context, guides: guides)
            return
        }
        let size = surface.size
        let ink = design.ink.color
        context.saveGState()
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))

        if !surface.isEnvelope {
            let photo = surface == .inside ? design.insidePhoto : design.photo
            if let photo, let source = CGImageSourceCreateWithData(photo as CFData, nil),
               let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
                drawPhoto(image, in: photoFrame(design, on: surface), context: context)
            } else if surface == .outside && design.layoutChoice == .folded {
                drawCoverRule(in: context, ink: ink)
            }
        }

        context.textMatrix = .identity
        if EnvelopeArtwork.usesApprovedLayout(design, on: surface) {
            EnvelopeArtwork.draw(design, on: surface, context: context)
        }
        let missingArchiveFont = requiresArchiveFont(design, on: surface)
        for box in textBoxes(design, surface) where !box.value.isEmpty && !EnvelopeArtwork.usesApprovedLayout(design, on: surface) {
            if missingArchiveFont {
                context.setStrokeColor(CGColor(gray: 0.45, alpha: 1))
                context.setLineWidth(1)
                context.stroke(box.bounds)
            } else if let baseline = box.baseline {
                context.saveGState()
                context.clip(to: box.bounds)
                for (line, point) in fixedLineOrigins(box, baseline: baseline, ink: ink) {
                    context.textPosition = point
                    CTLineDraw(line, context)
                }
                context.restoreGState()
            } else {
                CTFrameDraw(makeFrame(box, ink: ink), context)
            }
        }

        if guides {
            context.setStrokeColor(CGColor(red: 0.37, green: 0.48, blue: 0.43, alpha: 0.55))
            context.setLineWidth(0.8)
            context.setLineDash(phase: 0, lengths: [4, 5])
            context.stroke(CGRect(x: 24, y: 24, width: size.width - 48, height: size.height - 48))
            if !surface.isEnvelope && design.layoutChoice == .folded {
                context.move(to: CGPoint(x: size.width / 2, y: 0))
                context.addLine(to: CGPoint(x: size.width / 2, y: size.height))
                context.strokePath()
            }
        }
        context.restoreGState()
    }

    private static func drawPhoto(_ image: CGImage, in frame: CGRect, context: CGContext) {
        let scale = max(frame.width / CGFloat(image.width), frame.height / CGFloat(image.height))
        let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        let fill = CGRect(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2, width: size.width, height: size.height)
        context.saveGState()
        context.clip(to: frame)
        context.interpolationQuality = .high
        context.draw(image, in: fill)
        context.restoreGState()
    }

    private static func drawCoverRule(in context: CGContext, ink: CGColor) {
        let center = CGPoint(x: 594, y: 401)
        context.setStrokeColor(ink)
        context.setFillColor(ink)
        context.setLineWidth(1)
        for offset in [-1.0, 1.0] {
            context.move(to: CGPoint(x: center.x + 12 * offset, y: center.y))
            context.addLine(to: CGPoint(x: center.x + 46 * offset, y: center.y))
        }
        context.strokePath()
        context.move(to: CGPoint(x: center.x, y: center.y + 7))
        context.addLine(to: CGPoint(x: center.x + 4, y: center.y))
        context.addLine(to: CGPoint(x: center.x, y: center.y - 7))
        context.addLine(to: CGPoint(x: center.x - 4, y: center.y))
        context.closePath()
        context.fillPath()
    }

    public static func pdf(_ design: Design, surfaces: [Surface]) throws -> Data {
        guard let first = surfaces.first, surfaces.allSatisfy({ $0.size == first.size }) else {
            throw BuilderError("Export card and envelope artwork as separate PDFs.")
        }
        if let card = design.placedCard {
            guard !surfaces.contains(where: \.isEnvelope) else { throw BuilderError("This project contains card artwork only.") }
            try card.validate()
        }
        for surface in surfaces {
            guard !requiresArchiveFont(design, on: surface) else {
                if let sheet = design.placedCard?.sheet(surface), let font = PlacedCardRenderer.missingFont(sheet) {
                    throw BuilderError("\(font) must be available in macOS to export this card.")
                }
                if EnvelopeArtwork.usesApprovedLayout(design, on: surface) {
                    _ = try design.envelopeTypefaceChoice.resolve()
                }
                throw BuilderError("\(design.typefaceChoice.title) is unavailable. Choose an available typeface in Artwork before exporting.")
            }
            let issues = overflowingFields(design, on: surface)
            guard issues.isEmpty else {
                if EnvelopeArtwork.usesApprovedLayout(design, on: surface) {
                    throw BuilderError(issues.joined(separator: " "))
                }
                throw BuilderError("Shorten the following text to fit \(surface.title.lowercased()): \(issues.joined(separator: ", ")).")
            }
        }
        let data = NSMutableData()
        var rect = CGRect(origin: .zero, size: first.size)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &rect, nil) else {
            throw BuilderError("Could not create the artwork PDF.")
        }
        for surface in surfaces {
            context.beginPDFPage(nil)
            draw(design, on: surface, in: context, guides: false)
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }
}
