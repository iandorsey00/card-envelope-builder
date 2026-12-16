import BuilderCore
import CoreGraphics
import ET8550Printing
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import XCTest

final class BuilderTests: XCTestCase {
    private var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private var profiles: URL { root.deletingLastPathComponent().appendingPathComponent("et8550-printing/profiles", isDirectory: true) }

    private var sample: Design {
        get throws { try Design.decode(Data(contentsOf: root.appendingPathComponent("Resources/Pine and Finch.cardenv"))) }
    }

    private func checkGeometry(_ bytes: Data, width: CGFloat, height: CGFloat, count: Int) throws -> PDFDocument {
        let pdf = try XCTUnwrap(PDFDocument(data: bytes))
        XCTAssertEqual(pdf.pageCount, count)
        for index in 0..<pdf.pageCount {
            let page = try XCTUnwrap(pdf.page(at: index))
            let expected = CGRect(x: 0, y: 0, width: width, height: height)
            XCTAssertEqual(page.bounds(for: .mediaBox), expected)
            XCTAssertEqual(page.bounds(for: .cropBox), expected)
            XCTAssertEqual(page.rotation, 0)
        }
        return pdf
    }

    func testArtworkUsesWholeSheetsAndNoMixedGeometry() throws {
        let card = try Artwork.pdf(sample, surfaces: [.outside, .inside])
        let pdf = try checkGeometry(card, width: 792, height: 612, count: 2)
        XCTAssertTrue(pdf.page(at: 0)?.string?.contains("Winter wishes") == true)
        XCTAssertTrue(pdf.page(at: 1)?.string?.contains("Quiet skies") == true)
        let envelope = try Artwork.pdf(sample, surfaces: [.envelope])
        let addressed = try checkGeometry(envelope, width: 648, height: 432, count: 1)
        XCTAssertTrue(addressed.page(at: 0)?.string?.contains("Casey") == true)
        XCTAssertThrowsError(try Artwork.pdf(sample, surfaces: [.outside, .envelope]))
    }

    func testProjectRoundTripAndOverflowBlock() throws {
        var design = try sample
        design.ink = .terracotta
        design.message = String(repeating: "Fictional card text that exceeds the panel.\n", count: 50)
        let reopened = try Design.decode(design.encoded())
        XCTAssertEqual(reopened.ink, .terracotta)
        XCTAssertEqual(reopened.message, design.message)
        XCTAssertEqual(Artwork.overflowingFields(reopened, on: .inside), ["Message"])
        XCTAssertThrowsError(try Artwork.pdf(reopened, surfaces: [.outside, .inside]))
        XCTAssertNoThrow(try Artwork.pdf(reopened, surfaces: [.outside]))
    }

    func testImportedPhotoStaysEmbeddedWhenOriginalIsGone() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("fictional.png")
        let context = try XCTUnwrap(CGContext(data: nil, width: 32, height: 24, bitsPerComponent: 8,
                                              bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(red: 0.4, green: 0.6, blue: 0.2, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 32, height: 24))
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(source as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        var design = try sample
        try design.importPhoto(from: source)
        try FileManager.default.removeItem(at: source)
        let reopened = try Design.decode(design.encoded())
        XCTAssertEqual(reopened.photo, design.photo)
        XCTAssertNotNil(reopened.photo)
        let pdf = try Artwork.pdf(reopened, surfaces: [.outside])
        _ = try checkGeometry(pdf, width: 792, height: 612, count: 1)
    }

    func testShippedProfilesKeepPhysicalSizeAtUnitScale() throws {
        XCTAssertEqual(PrintPreset.defaultPreset(for: .outside), .letter)
        XCTAssertEqual(PrintPreset.defaultPreset(for: .inside), .letter)
        XCTAssertEqual(PrintPreset.defaultPreset(for: .envelope), .envelope)
        for (surface, preset) in [
            (Surface.outside, PrintPreset.letter), (.inside, .cardstock), (.outside, .cardstockRear),
            (.envelope, .envelope), (.envelope, .envelopeCassette)
        ] {
            let plan = try PrintPlan(design: sample, surface: surface, preset: preset, queueName: "ET_8550", profiles: profiles)
            XCTAssertEqual(plan.scaleX, 1)
            XCTAssertEqual(plan.scaleY, 1)
            _ = surface == .envelope ? try checkGeometry(plan.proof, width: 432, height: 648, count: 1)
                : try checkGeometry(plan.proof, width: 612, height: 792, count: 1)
            XCTAssertTrue(plan.ticket.contains("sides one-sided"))
            XCTAssertTrue(plan.ticket.contains("print-scaling none"))
            XCTAssertTrue(plan.ticket.contains("copies 1"))
            XCTAssertTrue(plan.command.contains("ipptool"))
        }
        XCTAssertThrowsError(try PrintPlan(design: sample, surface: .envelope, preset: .letter,
                                           queueName: "ET_8550", profiles: profiles))
    }

    func testValidationSendsNoDocumentAndNeverSubmits() throws {
        let plan = try PrintPlan(design: sample, surface: .envelope, preset: .envelope, queueName: "ET_8550", profiles: profiles)
        var operations: [String] = []
        let mock = CUPSClient { _, args in
            XCTAssertFalse(args.contains("-f"))
            let ticket = try String(contentsOfFile: try XCTUnwrap(args.last), encoding: .utf8)
            let attributes: [String: Any]
            if ticket.contains("OPERATION Get-Printer-Attributes") {
                operations.append("discover")
                attributes = ["printer-make-and-model": "EPSON ET-8550 Series-AirPrint", "printer-is-accepting-jobs": true,
                              "media-source-supported": "rear", "media-type-supported": "envelope", "sides-supported": "one-sided",
                              "print-scaling-supported": "none", "document-format-supported": "application/pdf",
                              "operations-supported": 4, "orientation-requested-supported": 3,
                              "media-col-supported": ["media-size", "media-source", "media-type"],
                              "media-size-supported": ["x-dimension": 15240, "y-dimension": 22860]]
            } else {
                operations.append("validate")
                XCTAssertTrue(ticket.contains("OPERATION Validate-Job"))
                XCTAssertFalse(ticket.contains("FILE"))
                attributes = [:]
            }
            let reply: [String: Any] = ["StatusCode": "successful-ok", "Successful": true, "ResponseAttributes": [attributes]]
            return NativeResult(status: 0, output: try PropertyListSerialization.data(fromPropertyList: ["Tests": [reply]], format: .xml, options: 0))
        }
        try plan.validate(client: mock)
        XCTAssertEqual(operations, ["discover", "validate"])
    }

    func testLoadingGuideUsesTheSelectedCassetteAndPreservesEnvelopeGeometry() throws {
        let plan = try PrintPlan(design: sample, surface: .envelope, preset: .envelopeCassette,
                                 queueName: "ET_8550", profiles: profiles)
        XCTAssertEqual(plan.loadingGuide.layout, .envelopeFront)
        XCTAssertEqual(plan.loadingGuide.feed, .cassette2)
        XCTAssertTrue(plan.loadingGuide.faceDown)
        XCTAssertTrue(plan.loadingGuide.thickPaper)
        XCTAssertTrue(plan.ticket.contains("MEMBER keyword media-source main"))
        XCTAssertTrue(plan.ticket.contains("ATTR keyword print-scaling none"))
        XCTAssertEqual(plan.scaleX, 1)
        XCTAssertEqual(plan.scaleY, 1)
        _ = try checkGeometry(plan.proof, width: 432, height: 648, count: 1)
        XCTAssertEqual(PaperLoadingGuide.envelopeBack.feed, .rear)
        XCTAssertEqual(PaperLoadingGuide.envelopeBack.faceLabel, "Flap side up")
    }

    func testExteriorReloadUsesTheOppositeRotationOnTheSameSheet() throws {
        let normal = try PrintPlan(design: sample, surface: .outside, preset: .cardstockRear,
                                   queueName: "ET_8550", profiles: profiles)
        let reload = try PrintPlan(design: sample, surface: .outside, preset: .cardstockRear,
                                   queueName: "ET_8550", profiles: profiles, reloadAfterInterior: true)
        XCTAssertEqual(normal.loadingGuide.artworkRotation, 90)
        XCTAssertEqual(reload.loadingGuide.artworkRotation, 270)
        XCTAssertEqual(reload.loadingGuide.layout, .cardReload)
        XCTAssertEqual(reload.loadingGuide.feed, .rear)
        XCTAssertEqual(reload.loadingGuide.mediaLabel, "Letter / Plain Paper")
        XCTAssertTrue(reload.thickPaper)
        XCTAssertTrue(reload.ticket.contains("sides one-sided"))
        func titleBounds(_ plan: PrintPlan) throws -> CGRect {
            let pdf = try checkGeometry(plan.proof, width: 612, height: 792, count: 1)
            let page = try XCTUnwrap(pdf.page(at: 0))
            let title = try XCTUnwrap(pdf.findString("winter wishes", withOptions: .caseInsensitive).first)
            return title.bounds(for: page)
        }
        let before = try titleBounds(normal)
        let after = try titleBounds(reload)
        XCTAssertEqual(before.midX + after.midX, 612, accuracy: 1)
        XCTAssertEqual(before.midY + after.midY, 792, accuracy: 1)
        XCTAssertThrowsError(try PrintPlan(design: sample, surface: .outside, preset: .cardstock,
                                            queueName: "ET_8550", profiles: profiles, reloadAfterInterior: true))
    }

    func testNewProjectExportsWithSystemFonts() throws {
        var design = Design.blank
        XCTAssertEqual(design.layoutChoice, .folded)
        XCTAssertEqual(design.typefaceChoice, .helveticaNeue)
        XCTAssertTrue(design.recipient.isEmpty)
        design.headline = "WELCOME"
        design.message = "Stay warm.\nSee you soon."
        design.closing = "Rowan"
        design.recipient = "Casey"
        XCTAssertTrue(ArchiveTypeface.helveticaNeue.isAvailable)
        let reopened = try Design.decode(design.encoded())
        XCTAssertEqual(reopened.layoutChoice, .folded)
        XCTAssertEqual(reopened.typefaceChoice, .helveticaNeue)
        let card = try checkGeometry(Artwork.pdf(reopened, surfaces: [.outside, .inside]), width: 792, height: 612, count: 2)
        XCTAssertTrue(card.page(at: 0)?.string?.contains("WELCOME") == true)
        XCTAssertTrue(card.page(at: 1)?.string?.contains("See you soon.") == true)
        let envelope = try checkGeometry(Artwork.pdf(reopened, surfaces: [.envelope]), width: 648, height: 432, count: 1)
        XCTAssertEqual(envelope.page(at: 0)?.string?.trimmingCharacters(in: .whitespacesAndNewlines), "Casey")
    }

    func testCenteredLayoutRequiresAnAvailableTypefaceAndSingleLineName() throws {
        var design = Design.blank
        design.layoutChoice = .archive
        design.typefaceChoice = .original
        design.recipient = "Casey"
        if !ArchiveTypeface.original.isAvailable {
            XCTAssertTrue(Artwork.requiresArchiveFont(design, on: .envelope))
            XCTAssertThrowsError(try Artwork.pdf(design, surfaces: [.envelope]))
        }
        design.typefaceChoice = .helveticaNeue
        design.recipient = "Casey\nLinden"
        XCTAssertEqual(Artwork.overflowingFields(design, on: .envelope), ["Recipient name"])
    }
}
