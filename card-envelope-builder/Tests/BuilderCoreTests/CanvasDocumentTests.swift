import BuilderCore
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest

final class CanvasDocumentTests: XCTestCase {
    private var fixture: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/Pine and Finch.cardenv")
    }

    func testLegacyProjectAndTemplatePayloadRoundTrip() throws {
        var design = try Design.decode(Data(contentsOf: fixture))
        XCTAssertEqual(design.schemaVersion, 1)
        XCTAssertTrue(design.guides.isEmpty)
        let oldHeadline = try XCTUnwrap(Artwork.canvasObjects(design, on: .outside).first { $0.id == .headline })
        design.guides = [
            SheetGuide(axis: .vertical, position: 144, scope: .bothCardSides, isLocked: true),
            SheetGuide(axis: .horizontal, position: 72, scope: .inside),
            SheetGuide(axis: .horizontal, position: 108, scope: .envelope)
        ]
        design.move(.headline, on: .outside, by: CanvasOffset(x: -12, y: 16))
        let reopened = try Design.decode(design.encoded())
        XCTAssertEqual(reopened.guides, design.guides)
        XCTAssertEqual(reopened.guides(on: .outside), [design.guides[0]])
        XCTAssertEqual(reopened.guides(on: .envelope), [design.guides[2]])
        let headline = try XCTUnwrap(Artwork.canvasObjects(reopened, on: .outside).first { $0.id == .headline })
        XCTAssertEqual(headline.visibleBounds.minX, oldHeadline.visibleBounds.minX - 12, accuracy: 0.001)
        XCTAssertEqual(headline.visibleBounds.minY, oldHeadline.visibleBounds.minY + 16, accuracy: 0.001)
        XCTAssertFalse(headline.baselines.isEmpty)
    }

    func testSwitchingLayoutsPreservesEachLayoutsPositions() throws {
        var design = try Design.decode(Data(contentsOf: fixture))
        design.layoutChoice = .archive
        let archive = try XCTUnwrap(Artwork.canvasObjects(design, on: .outside).first { $0.id == .headline })
        design.layoutChoice = .folded
        design.move(.headline, on: .outside, by: CanvasOffset(x: -330, y: 0))
        let folded = try XCTUnwrap(Artwork.canvasObjects(design, on: .outside).first { $0.id == .headline })
        design.layoutChoice = .archive
        XCTAssertEqual(Artwork.canvasObjects(design, on: .outside).first { $0.id == .headline }?.visibleBounds,
                       archive.visibleBounds)
        var reopened = try Design.decode(design.encoded())
        reopened.layoutChoice = .folded
        XCTAssertEqual(Artwork.canvasObjects(reopened, on: .outside).first { $0.id == .headline }?.visibleBounds,
                       folded.visibleBounds)
    }

    func testMalformedGuidesAreRejected() throws {
        var design = Design.blank
        for position in [-1.0, 433, .infinity, .nan] {
            design.guides = [SheetGuide(axis: .horizontal, position: position, scope: .envelope)]
            XCTAssertThrowsError(try design.encoded())
        }
        let guide = SheetGuide(axis: .vertical, position: 396, scope: .bothCardSides)
        design.guides = [guide, guide]
        XCTAssertThrowsError(try design.encoded())
    }

    func testVersionTwoPositionsAndGuideScopesSurviveEditing() throws {
        var design = try positionedDesign()
        XCTAssertEqual(design.schemaVersion, 2)
        XCTAssertTrue(design.guides.isEmpty)
        XCTAssertEqual(design.foldPosition(on: .inside), 370)
        let original = try XCTUnwrap(Artwork.canvasObjects(design, on: .outside).first { $0.id == .greeting })
        XCTAssertEqual(original.visibleBounds.minY, 116, accuracy: 0.001)
        let baseline = try XCTUnwrap(original.baselines.first)
        let guide = SheetGuide(axis: .horizontal, position: baseline + 18, scope: .bothCardSides)
        design.guides = [guide]

        let targets = CanvasAlignment.targets(on: .outside, foldX: 370, guides: design.guides)
        let move = CanvasAlignment.move(original, by: .init(x: 0, y: 18), on: .outside, scale: 1,
                                        snapping: true, targets: targets, objects: [])
        XCTAssertEqual(move.offset.y, 18, accuracy: 0.001)
        design.move(.greeting, on: .outside, by: move.offset)
        let reopened = try Design.decode(design.encoded())
        XCTAssertEqual(reopened.guides(on: .inside), [guide])
        XCTAssertEqual(reopened.placedCard?.outside.greeting?.inkTop, 134)
        XCTAssertNil(reopened.placedCard?.inside.greeting)
        let moved = try XCTUnwrap(Artwork.canvasObjects(reopened, on: .outside).first { $0.id == .greeting })
        XCTAssertEqual(try XCTUnwrap(moved.baselines.first), guide.position, accuracy: 0.001)
        XCTAssertNoThrow(try Artwork.pdf(reopened, surfaces: [.outside, .inside]))
    }

    func testGuidesDoNotChangeExportOrET8550ProofPixels() throws {
        let original = try Design.decode(Data(contentsOf: fixture))
        var withGuides = original
        withGuides.guides = [
            SheetGuide(axis: .vertical, position: 210, scope: .bothCardSides),
            SheetGuide(axis: .horizontal, position: 180, scope: .envelope)
        ]
        let profiles = fixture.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("et8550-printing/profiles", isDirectory: true)
        for (surface, preset) in [(Surface.outside, PrintPreset.cardstockRear), (.inside, .cardstockRear),
                                  (.envelope, .envelopeCassette)] {
            let before = try Artwork.pdf(original, surfaces: [surface])
            let after = try Artwork.pdf(withGuides, surfaces: [surface])
            XCTAssertEqual(try pixels(before), try pixels(after))
            let initialPlan = try PrintPlan(design: original, surface: surface, preset: preset, queueName: "ET_8550", profiles: profiles)
            let guidedPlan = try PrintPlan(design: withGuides, surface: surface, preset: preset, queueName: "ET_8550", profiles: profiles)
            XCTAssertEqual(initialPlan.ticket, guidedPlan.ticket)
            XCTAssertEqual(try pixels(initialPlan.proof), try pixels(guidedPlan.proof))
        }
    }

    private func pixels(_ bytes: Data) throws -> Data {
        let source = try XCTUnwrap(CGDataProvider(data: bytes as CFData))
        let pdf = try XCTUnwrap(CGPDFDocument(source))
        let page = try XCTUnwrap(pdf.page(at: 1))
        let box = page.getBoxRect(.mediaBox)
        let context = try XCTUnwrap(CGContext(data: nil, width: Int(box.width), height: Int(box.height),
                                              bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.drawPDFPage(page)
        return Data(bytes: try XCTUnwrap(context.data), count: context.bytesPerRow * context.height)
    }

    private func positionedDesign() throws -> Design {
        let image = NSMutableData()
        let context = try XCTUnwrap(CGContext(data: nil, width: 10, height: 10, bitsPerComponent: 8,
                                              bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(gray: 0.5, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 10, height: 10))
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(image, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))

        let artwork: [String: Any] = ["image": image.base64EncodedString(),
                                      "frame": ["x": 210, "top": 240, "width": 300, "height": 210]]
        let greeting: [String: Any] = ["text": "Winter wishes", "centerX": 520, "inkTop": 116, "size": 36, "tracking": 1]
        var project = try XCTUnwrap(JSONSerialization.jsonObject(with: Design.blank.encoded()) as? [String: Any])
        project["schemaVersion"] = 2
        project["placedCard"] = ["foldX": 370, "outside": ["artwork": artwork, "greeting": greeting],
                                 "inside": ["artwork": artwork]]
        return try Design.decode(JSONSerialization.data(withJSONObject: project))
    }
}
