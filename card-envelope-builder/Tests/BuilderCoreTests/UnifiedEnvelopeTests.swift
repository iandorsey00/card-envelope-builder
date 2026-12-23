import BuilderCore
import CoreGraphics
import Foundation
import PDFKit
import XCTest
@testable import CardEnvelopeBuilder

final class UnifiedEnvelopeTests: XCTestCase {
    private var design: Design {
        var design = Design.newProject()
        design.sender = "Morgan Vale\n100 Sample Lane\nExample City, CA 00000"
        design.recipient = "Avery Finch\n101 Sample Lane\nExample City, CA 00000"
        design.occasion = "Winter Greeting"
        design.date = "2027"
        return design
    }

    private var profiles: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("et8550-printing/profiles", isDirectory: true)
    }

    func testIndividualEditorMatchesImportedBatchOnBothSurfaces() throws {
        let design = design
        let bytes = try JSONSerialization.data(withJSONObject: [
            "schemaVersion": 1,
            "sender": design.sender.components(separatedBy: "\n"),
            "recipients": [design.recipient.components(separatedBy: "\n")],
            "back": ["occasion": design.occasion, "year": design.date]
        ])
        let imported = try EnvelopeBatch.decode(bytes)
        for sheet in imported.sheets {
            let individual = try Artwork.pdf(design, surfaces: [sheet.surface])
            let batch = try imported.pdf(for: sheet, typeface: .helveticaNeue)
            XCTAssertEqual(try raster(individual), try raster(batch))
            let preset: PrintPreset = sheet.isBack ? .envelope : .envelopeCassette
            let individualPlan = try PrintPlan(design: design, surface: sheet.surface, preset: preset,
                                               queueName: "Test", profiles: profiles)
            let batchPlan = try PrintPlan(envelope: imported, sheet: sheet, typeface: .helveticaNeue,
                                          queueName: "Test", profiles: profiles)
            XCTAssertEqual(try raster(individualPlan.proof), try raster(batchPlan.proof))
            XCTAssertEqual(individualPlan.ticket, batchPlan.ticket)
            XCTAssertEqual(batchPlan.loadingGuide.feed, sheet.isBack ? .rear : .cassette2)
            XCTAssertEqual(batchPlan.loadingGuide.faceLabel, sheet.isBack ? "Flap side up" : "Address side down")
            XCTAssertEqual(batchPlan.loadingGuide.turnsEnvelopeBeforeLoading, sheet.isBack)
            XCTAssertTrue(batchPlan.ticket.contains("media-type envelope"))
            XCTAssertTrue(batchPlan.ticket.contains("sides one-sided"))
            XCTAssertTrue(batchPlan.ticket.contains("print-scaling none"))
            XCTAssertEqual(batchPlan.loadingGuide.artworkRotation, 90)
        }
    }

    func testEditorBackAndRecipientSetPersistWithGuidesAndPlacement() throws {
        var edited = design
        let extra = try PostalAddress(lines: ["Casey Park", "102 Sample Lane", "Example City, CA 00000"])
        edited.additionalRecipients = [extra]
        edited.guides = [SheetGuide(axis: .horizontal, position: 180, scope: .bothEnvelopeSides, isLocked: true)]
        let inscription = try XCTUnwrap(Artwork.canvasObjects(edited, on: .envelopeBack).first)
        edited.move(.inscription, on: .envelopeBack, by: CanvasOffset(x: 14, y: -10))
        let reopened = try Design.decode(edited.encoded())
        XCTAssertEqual(reopened.envelopeLayoutChoice, .approved)
        XCTAssertEqual(reopened.envelopeTypefaceChoice, .helveticaNeue)
        XCTAssertEqual(reopened.occasion, "Winter Greeting")
        XCTAssertEqual(reopened.date, "2027")
        XCTAssertEqual(reopened.additionalRecipients, [extra])
        XCTAssertEqual(reopened.guides(on: .envelope), edited.guides)
        XCTAssertEqual(reopened.guides(on: .envelopeBack), edited.guides)
        XCTAssertEqual(Artwork.canvasObjects(reopened, on: .envelopeBack).first?.visibleBounds.minX,
                       inscription.visibleBounds.minX + 14)
        let job = EnvelopeBatch(design: reopened)
        XCTAssertEqual(job.sheets(for: .front).map(\.surface), [.envelope, .envelope])
        XCTAssertEqual(job.sheets(for: .back).map(\.surface), [.envelopeBack, .envelopeBack])
        XCTAssertEqual(job.sheets(for: .both).map(\.number), [1, 2, 1, 2])
        let artwork = try Artwork.pdf(reopened, surfaces: [.envelope, .envelopeBack])
        let pdf = try XCTUnwrap(PDFDocument(data: artwork))
        XCTAssertEqual(pdf.pageCount, 2)
        XCTAssertTrue(pdf.page(at: 1)?.string?.contains("2027") == true)
        XCTAssertEqual(try raster(job.pdf(for: job.sheets(for: .back)[0], typeface: .helveticaNeue)),
                       try raster(Artwork.pdf(reopened, surfaces: [.envelopeBack])))
    }

    func testBackOnlyDoesNotRequireAddressesAndFrontRequiresCompleteAddresses() throws {
        var design = design
        design.sender = ""
        design.recipient = ""
        let job = EnvelopeBatch(design: design)
        XCTAssertNoThrow(try job.pdf(for: job.sheets(for: .back)[0], typeface: .helveticaNeue))
        XCTAssertThrowsError(try job.pdf(for: job.sheets(for: .front)[0], typeface: .helveticaNeue))
    }

    func testLegacyProjectAndTemplatePayloadKeepTheirEnvelopeLayout() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let sample = folder.appendingPathComponent("Resources/Pine and Finch.cardenv")
        let legacy = try Design.decode(Data(contentsOf: sample))
        XCTAssertNil(legacy.envelopeLayout)
        XCTAssertEqual(legacy.envelopeLayoutChoice, .postal)
        let templatePayload = try Design.decode(legacy.encoded())
        XCTAssertEqual(templatePayload.envelopeLayoutChoice, .postal)
        XCTAssertEqual(try raster(Artwork.pdf(legacy, surfaces: [.envelope])),
                       try raster(Artwork.pdf(templatePayload, surfaces: [.envelope])))
        XCTAssertEqual(BuilderFile.newDocument(store: AddressBookStore(file: sample.appendingPathExtension("unused")))
            .design.envelopeLayoutChoice, .approved)
    }

    private func raster(_ pdf: Data) throws -> Data {
        let provider = try XCTUnwrap(CGDataProvider(data: pdf as CFData))
        let document = try XCTUnwrap(CGPDFDocument(provider))
        let page = try XCTUnwrap(document.page(at: 1))
        let box = page.getBoxRect(.mediaBox)
        let context = try XCTUnwrap(CGContext(data: nil, width: Int(box.width), height: Int(box.height),
            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(box)
        context.drawPDFPage(page)
        return Data(bytes: try XCTUnwrap(context.data), count: context.bytesPerRow * context.height)
    }
}
