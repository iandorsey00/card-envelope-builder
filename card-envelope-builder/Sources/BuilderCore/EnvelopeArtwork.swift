import CoreGraphics
import CoreText
import Foundation

enum EnvelopeArtwork {
    static let margin: Double = 36
    private static let spacing: CGFloat = 25
    private static let inset = CGRect(origin: .zero, size: Surface.envelope.size).insetBy(dx: margin, dy: margin)
    private static let deliveryArea = CGRect(x: 36, y: 45, width: 576, height: 153)

    static func usesApprovedLayout(_ design: Design, on surface: Surface) -> Bool {
        surface == .envelopeBack || (surface == .envelope && design.envelopeLayoutChoice == .approved)
    }

    static func hasText(_ design: Design, on surface: Surface) -> Bool {
        surface == .envelopeBack ? design.hasBackInscription : !design.sender.isEmpty || !design.recipient.isEmpty
    }

    private struct Lines {
        let id: CanvasObjectID
        let text: [CTLine]
        let origin: CGPoint
        let area: CGRect

        func position(_ row: Int, offset: CanvasOffset = .zero) -> CGPoint {
            CGPoint(x: origin.x + offset.x, y: origin.y - CGFloat(row) * spacing - offset.y)
        }

        var bounds: CGRect {
            text.enumerated().reduce(.null) { rect, item in
                rect.union(Artwork.inkBounds(item.element, at: position(item.offset)))
            }
        }
    }

    private static func text(_ value: String, font: CTFont) -> NSAttributedString {
        NSAttributedString(string: value, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): Ink.charcoal.color
        ])
    }

    private static func address(_ value: String, fonts: EnvelopeTypeface.Fonts) -> [CTLine] {
        value.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated().map { index, line in
            CTLineCreateWithAttributedString(text(String(line), font: index == 0 ? fonts.bold : fonts.regular))
        }
    }

    private static func lines(_ design: Design, on surface: Surface, fonts: EnvelopeTypeface.Fonts) -> [Lines] {
        if surface == .envelopeBack {
            guard design.hasBackInscription else { return [] }
            let value = NSMutableAttributedString(attributedString: text(
                design.occasion + (!design.occasion.isEmpty && !design.date.isEmpty ? " " : ""), font: fonts.bold))
            value.append(text(design.date, font: fonts.regular))
            let line = CTLineCreateWithAttributedString(value)
            let bounds = Artwork.inkBounds(line, at: .zero)
            return [Lines(id: .inscription, text: [line], origin: CGPoint(x: inset.minX - bounds.minX,
                                                                        y: inset.minY - bounds.minY), area: inset)]
        }
        var groups: [Lines] = []
        if !design.sender.isEmpty {
            let sender = address(design.sender, fonts: fonts)
            let relative = Lines(id: .sender, text: sender, origin: .zero, area: inset)
            groups.append(Lines(id: .sender, text: sender, origin: CGPoint(x: inset.minX - relative.bounds.minX,
                                                                         y: inset.maxY - relative.bounds.maxY), area: inset))
        }
        if !design.recipient.isEmpty {
            groups.append(Lines(id: .recipient, text: address(design.recipient, fonts: fonts),
                                origin: CGPoint(x: 234, y: 176.12), area: deliveryArea))
        }
        return groups
    }

    private static func offset(_ group: Lines, design: Design, on surface: Surface) -> CanvasOffset {
        guard !group.bounds.isEmpty else { return .zero }
        return design.storedOffset(for: group.id, on: surface)
    }

    static func offset(_ object: CanvasObjectID, design: Design, on surface: Surface) -> CanvasOffset? {
        guard let fonts = try? design.envelopeTypefaceChoice.resolve(),
              let group = lines(design, on: surface, fonts: fonts).first(where: { $0.id == object }) else { return nil }
        return offset(group, design: design, on: surface)
    }

    static func objects(_ design: Design, on surface: Surface) -> [CanvasObject] {
        guard let fonts = try? design.envelopeTypefaceChoice.resolve() else { return [] }
        return lines(design, on: surface, fonts: fonts).compactMap { group in
            let shift = offset(group, design: design, on: surface)
            let bounds = group.bounds.offsetBy(dx: shift.x, dy: -shift.y)
            guard !bounds.isEmpty else { return nil }
            let height = surface.size.height
            return CanvasObject(id: group.id, frame: Artwork.topLeft(bounds, height: height),
                                baselines: group.text.indices.map { height - group.position($0, offset: shift).y })
        }
    }

    static func draw(_ design: Design, on surface: Surface, context: CGContext) {
        guard let fonts = try? design.envelopeTypefaceChoice.resolve() else { return }
        for group in lines(design, on: surface, fonts: fonts) {
            let shift = offset(group, design: design, on: surface)
            for (row, line) in group.text.enumerated() {
                context.textPosition = group.position(row, offset: shift)
                CTLineDraw(line, context)
            }
        }
    }

    static func problems(_ design: Design, on surface: Surface) -> [String] {
        guard hasText(design, on: surface),
              let fonts = try? design.envelopeTypefaceChoice.resolve() else { return [] }
        if surface == .envelopeBack,
           [design.occasion, design.date].contains(where: { !$0.isEmpty && !PostalAddress.isValidLine($0) }) {
            return ["Enter one line each for the occasion and date."]
        }
        let fontNames = [fonts.bold, fonts.regular].map { CTFontCopyPostScriptName($0) as String }
        return lines(design, on: surface, fonts: fonts).compactMap { group in
            let shift = offset(group, design: design, on: surface)
            let title = group.id == .recipient ? "Delivery address" : group.id.title
            for (row, line) in group.text.enumerated() {
                let label = group.id == .inscription ? title : "\(title), line \(row + 1)"
                let bounds = Artwork.inkBounds(line, at: group.position(row, offset: shift))
                guard !bounds.isEmpty, group.area.contains(bounds) else {
                    return "\(label) doesn’t fit in its printable area."
                }
                for run in CTLineGetGlyphRuns(line) as! [CTRun] {
                    let font = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName as String] as! CTFont
                    var glyphs = [CGGlyph](repeating: 0, count: CTRunGetGlyphCount(run))
                    CTRunGetGlyphs(run, CFRangeMake(0, 0), &glyphs)
                    if !fontNames.contains(CTFontCopyPostScriptName(font) as String) || glyphs.contains(0) {
                        return "\(label) contains a character unavailable in the selected typeface."
                    }
                }
            }
            return nil
        }
    }
}
