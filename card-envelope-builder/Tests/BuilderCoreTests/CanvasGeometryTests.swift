import BuilderCore
import Foundation
import XCTest

final class CanvasGeometryTests: XCTestCase {
    func testUnitsRepresentTheSameSheetCoordinate() {
        for (unit, value) in [(RulerUnit.inches, 6), (.millimeters, 152.4), (.points, 432)] {
            XCTAssertEqual(unit.points(from: value), 432, accuracy: 0.000001)
            XCTAssertEqual(unit.value(fromPoints: 432), value, accuracy: 0.000001)
            XCTAssertLessThan(unit.majorStep(at: 2), unit.majorStep(at: 0.5))
        }
    }

    func testSharedCardGuideSnapsAtDifferentZoomsAndIgnoresEnvelope() {
        let shared = SheetGuide(axis: .vertical, position: 300, scope: .bothCardSides, isLocked: true)
        let inside = SheetGuide(axis: .horizontal, position: 126, scope: .inside)
        let envelope = SheetGuide(axis: .vertical, position: 200, scope: .envelope)
        let guides = [shared, inside, envelope]
        let object = CanvasObject(id: .artwork, frame: CGRect(x: 280, y: 75, width: 50, height: 35))
        for surface in [Surface.outside, .inside] {
            let targets = CanvasAlignment.targets(on: surface, foldX: 396, guides: guides)
            XCTAssertEqual(targets.filter { $0.kind == .guide }.map(\.position),
                           surface == .outside ? [300] : [300, 126])
            for scale in [0.5, 1, 2] {
                let result = CanvasAlignment.move(object, by: .init(x: 20 + 3 / scale, y: 0), on: surface,
                                                  scale: scale, snapping: true, targets: targets, objects: [])
                XCTAssertEqual(result.offset.x, 20, accuracy: 0.000001)
                XCTAssertEqual(result.lines.first?.position, 300)
            }
        }
        XCTAssertEqual(CanvasAlignment.targets(on: .envelope, foldX: nil, guides: guides)
            .filter { $0.kind == .guide }.map(\.position), [200])
    }

    func testEnvelopeMarginsAndCustomFoldAndPanelCenters() {
        let envelope = CanvasAlignment.sheetLines(on: .envelope, foldX: nil)
        XCTAssertTrue(envelope.contains(.init(axis: .vertical, position: 624, kind: .margin)))
        XCTAssertTrue(envelope.contains(.init(axis: .horizontal, position: 408, kind: .margin)))
        XCTAssertTrue(envelope.contains(.init(axis: .vertical, position: 324, kind: .center)))
        XCTAssertFalse(envelope.contains { $0.kind == .fold })

        let card = CanvasAlignment.sheetLines(on: .inside, foldX: 360)
        XCTAssertTrue(card.contains(.init(axis: .vertical, position: 360, kind: .fold)))
        XCTAssertTrue(card.contains(.init(axis: .vertical, position: 180, kind: .center)))
        XCTAssertTrue(card.contains(.init(axis: .vertical, position: 576, kind: .center)))
        XCTAssertEqual(CanvasAlignment.guidePosition(358, axis: .vertical, surface: .inside, scale: 2,
                                                     snapping: true, targets: card, objects: []), 360)
        XCTAssertEqual(CanvasAlignment.guidePosition(358, axis: .vertical, surface: .inside, scale: 2,
                                                     snapping: false, targets: card, objects: []), 358)
        XCTAssertEqual(CanvasAlignment.guidePosition(355, axis: .vertical, surface: .inside, scale: 2,
                                                     snapping: true, targets: card, objects: []), 355)
    }

    func testTextAlignsVisibleInkAndMatchingBaselines() {
        let text = CanvasObject(id: .headline, frame: CGRect(x: 60, y: 80, width: 200, height: 50),
                                inkBounds: CGRect(x: 93, y: 90, width: 34, height: 21), baselines: [103])
        let other = CanvasObject(id: .subtitle, frame: CGRect(x: 270, y: 85, width: 100, height: 90),
                                 inkBounds: CGRect(x: 271, y: 106, width: 54, height: 20), baselines: [123])
        let guide = CanvasSnapLine(axis: .vertical, position: 140, kind: .guide)
        let result = CanvasAlignment.move(text, by: .init(x: 46, y: 19), on: .outside, scale: 2,
                                          snapping: true, targets: [guide], objects: [text, other])
        XCTAssertEqual(result.offset, .init(x: 47, y: 20))
        XCTAssertTrue(result.lines.contains(.init(axis: .horizontal, position: 123, kind: .baseline)))
        XCTAssertTrue(result.lines.contains(guide))
    }

    func testEqualSpacingBetweenAndBeyondNeighbors() {
        let a = CanvasObject(id: .artwork, frame: CGRect(x: 20, y: 30, width: 40, height: 20))
        let b = CanvasObject(id: .qr, frame: CGRect(x: 140, y: 30, width: 20, height: 20))
        let moving = CanvasObject(id: .label, frame: CGRect(x: 75, y: 30, width: 20, height: 20))
        for (proposed, expected, gap) in [(13.0, 15.0, 30.0), (164, 165, 80)] {
            let result = CanvasAlignment.move(moving, by: .init(x: proposed, y: 0), on: .outside, scale: 1,
                                              snapping: true, targets: [], objects: [a, b])
            XCTAssertEqual(result.offset.x, expected, accuracy: 0.000001)
            XCTAssertEqual(result.gaps.filter { $0.axis == .vertical }.map { $0.end - $0.start }, [gap, gap])
        }
    }

    func testSnappingCanBeDisabledAndAnObjectStaysOnItsSheet() {
        let object = CanvasObject(id: .photo, frame: CGRect(x: 40, y: 20, width: 100, height: 120))
        let guide = CanvasSnapLine(axis: .vertical, position: 143, kind: .guide)
        let free = CanvasAlignment.move(object, by: .init(x: 1, y: 800), on: .envelope,
                                        scale: 1, snapping: false, targets: [guide], objects: [])
        XCTAssertEqual(free.offset, .init(x: 1, y: 292))
        XCTAssertTrue(free.lines.isEmpty)
        XCTAssertTrue(free.gaps.isEmpty)
    }
}
