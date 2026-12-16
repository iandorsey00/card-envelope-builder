import CoreGraphics
import CoreText
import Foundation

public struct PreparedPDF {
    public let sourcePages: [Int]
    public let sizePoints: CGSize
}

private func openPDF(_ url: URL) throws -> CGPDFDocument {
    guard let pdf = CGPDFDocument(url as CFURL), pdf.isUnlocked, pdf.allowsPrinting, pdf.numberOfPages > 0 else {
        throw PrintingError("Expected a readable, unlocked PDF that permits printing.")
    }
    return pdf
}

private func writePDF(_ destination: URL, size: CGSize, draw: (CGContext) throws -> Void) throws {
    var sheet = CGRect(origin: .zero, size: size)
    let bytes = NSMutableData()
    guard let consumer = CGDataConsumer(data: bytes as CFMutableData),
          let context = CGContext(consumer: consumer, mediaBox: &sheet, nil) else {
        throw PrintingError("Could not create a PDF context.")
    }
    try draw(context)
    context.closePDF()
    try (bytes as Data).write(to: destination, options: .withoutOverwriting)
}

public func preparePDF(input: URL, output: URL, profile: PrintProfile, pages: String?) throws -> PreparedPDF {
    try profile.validate()
    let pdf = try openPDF(input)
    let selection = try selectedPages(pages, count: pdf.numberOfPages)
    let size = profile.paper.sizePoints
    let drawList: [(CGPDFPage, CGAffineTransform)] = try selection.map { index in
        guard let page = pdf.page(at: index), let dictionary = page.dictionary else {
            throw PrintingError("Cannot read page \(index).")
        }
        var userUnit: CGPDFReal = 1
        if CGPDFDictionaryGetNumber(dictionary, "UserUnit", &userUnit), userUnit != 1 {
            throw PrintingError("Page \(index) uses a nonstandard PDF UserUnit.")
        }
        var annotations: CGPDFArrayRef?
        if CGPDFDictionaryGetArray(dictionary, "Annots", &annotations),
           let annotations, CGPDFArrayGetCount(annotations) > 0 {
            throw PrintingError("Flatten annotations and form fields before preparing page \(index).")
        }
        let media = page.getBoxRect(.mediaBox)
        guard media == page.getBoxRect(.cropBox) else {
            throw PrintingError("Page \(index) has different MediaBox and CropBox geometry.")
        }
        let combinedRotation = (Int(page.rotationAngle) + profile.rotation) % 360
        guard combinedRotation % 90 == 0 else { throw PrintingError("Invalid PDF rotation on page \(index).") }
        let turned = combinedRotation % 180 != 0
        let actual = CGSize(width: turned ? media.height : media.width, height: turned ? media.width : media.height)
        guard abs(actual.width - size.width) <= 0.01, abs(actual.height - size.height) <= 0.01 else {
            throw PrintingError("Page \(index) maps to \(actual.width) × \(actual.height) pt. Expected \(size.width) × \(size.height) pt. Choose the matching rotation or export an exact-size PDF.")
        }
        let transform = page.getDrawingTransform(.mediaBox, rect: CGRect(origin: .zero, size: actual),
                                                 rotate: Int32(profile.rotation), preserveAspectRatio: true)
        guard abs(hypot(transform.a, transform.b) - 1) < 0.000001,
              abs(hypot(transform.c, transform.d) - 1) < 0.000001 else {
            throw PrintingError("Page \(index) would require scaling.")
        }
        return (page, transform)
    }
    try writePDF(output, size: size) { context in
        for (page, transform) in drawList {
            context.beginPDFPage(nil)
            context.clip(to: CGRect(origin: .zero, size: size))
            context.translateBy(x: profile.offsetXPoints, y: profile.offsetYPoints)
            if let scale = profile.scaleCompensation {
                // Apply compensation in the physical sheet axes after artwork rotation.
                context.scaleBy(x: scale.x, y: scale.y)
            }
            context.concatenate(transform)
            context.drawPDFPage(page)
            context.endPDFPage()
        }
    }
    let count = try validatePreparedPDF(output, size: size)
    guard count == selection.count else { throw PrintingError("Prepared PDF page count changed.") }
    return PreparedPDF(sourcePages: selection, sizePoints: size)
}

@discardableResult
func validatePreparedPDF(_ url: URL, size: CGSize) throws -> Int {
    let prepared = try openPDF(url)
    let sheet = CGRect(origin: .zero, size: size)
    guard (1...prepared.numberOfPages).allSatisfy({ index in
        guard let page = prepared.page(at: index), let dictionary = page.dictionary else { return false }
        var unit: CGPDFReal = 1
        if CGPDFDictionaryGetNumber(dictionary, "UserUnit", &unit), unit != 1 { return false }
        return page.rotationAngle == 0 && page.getBoxRect(.mediaBox) == sheet && page.getBoxRect(.cropBox) == sheet
    }) else { throw PrintingError("Prepared PDF did not pass the geometry recheck.") }
    return prepared.numberOfPages
}

public func makeCalibrationPDF(_ destination: URL, paper: Paper) throws {
    try makeCalibrationPDF(destination, pattern: paper == .letter ? .letterPlain : .envelopeFront)
}

public func makeCalibrationPDF(_ destination: URL, pattern: CalibrationPattern) throws {
    let pointsPerMM = 72.0 / 25.4
    let size = pattern.paper.sizePoints
    let width = size.width / pointsPerMM
    let height = size.height / pointsPerMM
    let upper = height - pattern.topInsetMM
    try writePDF(destination, size: size) { context in
        context.beginPDFPage(nil)
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * pointsPerMM, y: y * pointsPerMM) }
        func line(_ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat) {
            context.move(to: point(x1, y1))
            context.addLine(to: point(x2, y2))
        }
        func label(_ text: String, _ x: CGFloat, _ y: CGFloat, size: CGFloat = 8) {
            let font = CTFontCreateWithName("Helvetica" as CFString, size, nil)
            let label = CTLineCreateWithAttributedString(NSAttributedString(string: text,
                attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]))
            context.textPosition = point(x, y)
            CTLineDraw(label, context)
        }
        func target(_ x: CGFloat, _ y: CGFloat, name: String, labelToLeft: Bool = false) {
            line(x - 2, y, x + 2, y)
            line(x, y - 2, x, y + 2)
            context.strokePath()
            label(name, labelToLeft ? x - 4.5 : x + 2.5, y + 2.3)
        }

        context.setStrokeColor(CGColor(gray: 0.45, alpha: 1))
        context.setLineWidth(0.5)
        context.setLineDash(phase: 0, lengths: [3, 2])
        let inset = CalibrationPattern.safeInsetMM
        context.stroke(CGRect(origin: point(inset, inset),
                              size: CGSize(width: (width - 2 * inset) * pointsPerMM,
                                           height: (upper - inset) * pointsPerMM)))
        context.setLineDash(phase: 0, lengths: [])
        context.setStrokeColor(CGColor(gray: 0.12, alpha: 1))
        context.setLineWidth(0.65)

        let a = CalibrationPattern.originMM
        let long = pattern == .letterPlainLong
        let endX = a + pattern.horizontalSpanMM
        let endY = a + pattern.verticalSpanMM
        func ruler(horizontal: Bool, span: Double) {
            if horizontal { line(a, a, a + span, a) } else { line(a, a, a, a + span) }
            for millimeter in 1..<Int(span) {
                let position = a + CGFloat(millimeter)
                let length: CGFloat = millimeter.isMultiple(of: 10) ? 2.6 : millimeter.isMultiple(of: 5) ? 1.8 : 1
                if horizontal { line(position, a, position, a + length) } else { line(a, position, a + length, position) }
                if millimeter.isMultiple(of: long ? 20 : 10) {
                    if horizontal {
                        label(String(millimeter), position - 1.8, a - 4.5, size: 6.5)
                    } else {
                        label(String(millimeter), a + 3.5, position - 0.7, size: 6.5)
                    }
                }
            }
        }
        ruler(horizontal: true, span: pattern.horizontalSpanMM)
        ruler(horizontal: false, span: pattern.verticalSpanMM)
        context.strokePath()
        target(a, a, name: "A")
        target(endX, a, name: "B", labelToLeft: long)
        target(a, endY, name: "C")
        target(endX, endY, name: "D", labelToLeft: long)
        label("A  20 mm from left and bottom", a + 14, a + 4)
        label("X  A to B = \(Int(pattern.horizontalSpanMM)) mm", a + 14, a + 10)
        label("Y  A to C = \(Int(pattern.verticalSpanMM)) mm", a + 14, a + 16)
        label("Measure centers on the printed face.", a + 14, a + 22)

        let arrowX = width - 22
        let heading = upper - (long ? 16 : 0)
        let labelX = long ? 35.0 : 20.0
        line(arrowX, heading - 23, arrowX, heading - 7)
        line(arrowX, heading - 7, arrowX - 3, heading - 11)
        line(arrowX, heading - 7, arrowX + 3, heading - 11)
        context.strokePath()
        label("TOP", arrowX - 3.5, heading - 27)
        label("ET-8550  |  FICTIONAL CALIBRATION", labelX, heading - 9, size: 12)
        label(pattern.title, labelX, heading - 16, size: 11)
        label(pattern == .envelopeBack ? "Dashed frame: 12.7 mm side and bottom insets."
                                      : "Dashed frame: target safe boundary, 12.7 mm inset.", labelX, heading - 23)
        if pattern == .envelopeBack {
            label("Top 40 mm left blank for the flap. Check actual seams and flap.", 20, upper - 29)
        }
        context.endPDFPage()
    }
}
