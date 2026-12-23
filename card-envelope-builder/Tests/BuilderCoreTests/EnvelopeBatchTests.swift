import BuilderCore
import CoreGraphics
import ET8550Printing
import Foundation
import PDFKit
import XCTest

final class EnvelopeBatchTests: XCTestCase {
    private let fixture = """
        {"schemaVersion":1,"sender":["Morgan Vale","100 Sample Lane","Example City, CA 00000"],
        "recipients":[["Avery Finch","101 Sample Lane","Example City, CA 00000"],
                      ["Casey Park","103 Sample Lane","Unit 2","Example City, CA 00000"]],
        "back":{"occasion":"Winter Greeting","year":"2027"}}
        """

    private var profiles: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("et8550-printing/profiles", isDirectory: true)
    }

    func testImportPreservesAddressLinesAndOrdersFrontsBeforeBacks() throws {
        let batch = try EnvelopeBatch.decode(Data(fixture.utf8))
        XCTAssertEqual(batch.sheets.map(\.number), [1, 2, 1, 2])
        XCTAssertEqual(batch.sheets.map(\.isBack), [false, false, true, true])
        let front = try batch.pdf(for: batch.sheets[1], typeface: .helveticaNeue)
        let page = try XCTUnwrap(PDFDocument(data: front)?.page(at: 0))
        XCTAssertTrue(try XCTUnwrap(page.string).contains("Unit 2"))
        XCTAssertEqual(page.bounds(for: .mediaBox).size, CGSize(width: 648, height: 432))
        XCTAssertEqual(page.bounds(for: .cropBox), page.bounds(for: .mediaBox))

        let frontsOnly = fixture.replacingOccurrences(of: "{\"occasion\":\"Winter Greeting\",\"year\":\"2027\"}", with: "null")
        XCTAssertEqual(try EnvelopeBatch.decode(Data(frontsOnly.utf8)).sheets.map(\.isBack), [false, false])
        XCTAssertThrowsError(try EnvelopeBatch.decode(Data(fixture.replacingOccurrences(of: "\"schemaVersion\":1", with: "\"schemaVersion\":2").utf8)))
    }

    func testVisibleHalfInchMarginsAndDeliveryArea() throws {
        let batch = try EnvelopeBatch.decode(Data(fixture.utf8))
        let front = try batch.pdf(for: batch.sheets[1], typeface: .helveticaNeue)
        let back = try batch.pdf(for: batch.sheets[2], typeface: .helveticaNeue)
        let sender = try inkBounds(front, rows: 0..<432)
        let recipient = try inkBounds(front, rows: 432..<864)
        let inscription = try inkBounds(back, rows: 0..<864)
        XCTAssertEqual(sender.minX, 36, accuracy: 0.75)
        XCTAssertEqual(sender.minY, 36, accuracy: 0.75)
        XCTAssertEqual(inscription.minX, 36, accuracy: 0.75)
        XCTAssertEqual(432 - inscription.maxY, 36, accuracy: 0.75)
        XCTAssertTrue(CGRect(x: 36, y: 234, width: 576, height: 153).contains(recipient))
    }

    func testOverflowBlocksTheSheetWithAnErrorThatOmitsTheAddress() throws {
        let tooLong = String(repeating: "Sample ", count: 25)
        let batch = try EnvelopeBatch.decode(Data(fixture.replacingOccurrences(of: "101 Sample Lane", with: tooLong).utf8))
        XCTAssertThrowsError(try batch.pdf(for: batch.sheets[0], typeface: .helveticaNeue)) { error in
            XCTAssertTrue(error.localizedDescription.contains("Delivery address, line 2"))
            XCTAssertFalse(error.localizedDescription.contains(tooLong))
        }
    }

    func testBatchFromAddressBookUsesSelectionOrderAndSimulatedPrinting() throws {
        let legacy = try EnvelopeBatch.decode(Data(fixture.utf8))
        let sender = try PostalAddress(lines: legacy.sender)
        let selected = try legacy.recipients.reversed().map { try PostalAddress(lines: $0) }
        let batch = try EnvelopeBatch(sender: sender, recipients: selected, occasion: "Winter Greeting", year: "2027")
        XCTAssertEqual(batch.sheets, legacy.sheets)
        XCTAssertEqual(batch.recipients, selected.map(\.lines))
        let sheet = batch.sheets[0]
        let plan = try PrintPlan(envelope: batch, sheet: sheet, typeface: .helveticaNeue,
                                 queueName: "Test", profiles: profiles)
        let page = try XCTUnwrap(PDFDocument(data: plan.artwork)?.page(at: 0))
        XCTAssertTrue(try XCTUnwrap(page.string).contains("Casey Park"))
        let simulated = MockPrint(expectProof: plan.proof, settings: [
            "media-source main", "print-quality 5", "print-scaling none", "copies 1", "sides one-sided"
        ])
        XCTAssertEqual(try plan.submitEnvelope(client: CUPSClient(runner: simulated.run)) { true }, 42)
        XCTAssertEqual(simulated.names, ["Get-Printer-Attributes", "Validate-Job", "Print-Job"])
    }

    func testReadySendsOnlyOneSheetWithTheDisplayedSettings() throws {
        let batch = try EnvelopeBatch.decode(Data(fixture.utf8))
        for sheet in [batch.sheets[0], batch.sheets[2]] {
            let plan = try PrintPlan(envelope: batch, sheet: sheet, typeface: .helveticaNeue, queueName: "Test", profiles: profiles)
            XCTAssertEqual(plan.loadingGuide.layout, sheet.isBack ? .envelopeBack : .envelopeFront)
            let feed = sheet.isBack ? "rear" : "main"
            let allowedTicketSettings = ["media-source \(feed)", "print-quality 5", "print-color-mode monochrome", "print-scaling none", "copies 1", "sides one-sided"]
            XCTAssertTrue(allowedTicketSettings.allSatisfy(plan.ticket.contains))
            let operations = MockPrint(expectProof: plan.proof, settings: allowedTicketSettings)
            let client = CUPSClient(runner: operations.run)
            XCTAssertThrowsError(try plan.submitEnvelope(client: client) { false })
            XCTAssertEqual(operations.names, ["Get-Printer-Attributes", "Validate-Job"])
            operations.names.removeAll()
            XCTAssertEqual(try plan.submitEnvelope(client: client) { true }, 42)
            XCTAssertEqual(operations.names, ["Get-Printer-Attributes", "Validate-Job", "Print-Job"])
            operations.names.removeAll()
            operations.failAfterSending = true
            XCTAssertThrowsError(try plan.submitEnvelope(client: client) { true }) { error in
                XCTAssertTrue(error is PrintPlan.SubmissionUnconfirmed)
            }
            XCTAssertEqual(operations.names, ["Get-Printer-Attributes", "Validate-Job", "Print-Job"])
        }
    }

    private func inkBounds(_ data: Data, rows: Range<Int>) throws -> CGRect {
        let pdf = try XCTUnwrap(CGPDFDocument(try XCTUnwrap(CGDataProvider(data: data as CFData))))
        let page = try XCTUnwrap(pdf.page(at: 1))
        let width = 1296
        let height = 864
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                              bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                              bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: 2, y: 2)
        context.drawPDFPage(page)
        let pixels = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        var minX = width
        var maxX = -1
        var minY = height
        var maxY = -1
        for y in rows {
            for x in 0..<width where pixels[y * width + x] < 155 {
                minX = min(minX, x)
                maxX = max(maxX, x)
                minY = min(minY, y)
                maxY = max(maxY, y)
            }
        }
        XCTAssertLessThanOrEqual(minX, maxX)
        XCTAssertLessThanOrEqual(minY, maxY)
        return CGRect(x: Double(minX) / 2, y: Double(minY) / 2,
                      width: Double(maxX + 1 - minX) / 2, height: Double(maxY + 1 - minY) / 2)
    }
}

private final class MockPrint {
    var names: [String] = []
    var failAfterSending = false
    let expectProof: Data
    let settings: [String]

    init(expectProof: Data, settings: [String]) {
        self.expectProof = expectProof
        self.settings = settings
    }

    func run(_ executable: String, _ arguments: [String]) throws -> NativeResult {
        let ticket = try String(contentsOfFile: XCTUnwrap(arguments.last), encoding: .utf8)
        let operation = try XCTUnwrap(ticket.lines.first { $0.hasPrefix(" OPERATION ") }).dropFirst(" OPERATION ".count)
        names.append(String(operation))
        var attributes: [String: Any] = [:]
        switch operation {
        case "Get-Printer-Attributes":
            attributes = ["printer-make-and-model": "Epson ET-8550", "printer-is-accepting-jobs": true,
                          "media-source-supported": ["main", "rear"], "media-type-supported": "envelope",
                          "sides-supported": "one-sided", "print-scaling-supported": "none",
                          "document-format-supported": "application/pdf", "operations-supported": 4,
                          "orientation-requested-supported": 3, "print-quality-supported": [3, 5],
                          "print-color-mode-supported": "monochrome",
                          "media-size-supported": ["x-dimension": 15240, "y-dimension": 22860],
                          "media-col-supported": ["media-size", "media-type", "media-source"]]
        case "Validate-Job":
            XCTAssertFalse(arguments.contains("-f"))
            XCTAssertFalse(ticket.contains("FILE"))
            XCTAssertTrue(settings.allSatisfy(ticket.contains))
        case "Print-Job":
            XCTAssertTrue(settings.allSatisfy(ticket.contains))
            XCTAssertFalse(ticket.contains("Avery Finch"))
            let fileFlag = try XCTUnwrap(arguments.firstIndex(of: "-f"))
            let pdf = try Data(contentsOf: URL(fileURLWithPath: arguments[fileFlag + 1]))
            XCTAssertEqual(pdf, expectProof)
            if failAfterSending { return NativeResult(status: 1, output: Data()) }
            attributes = ["job-id": 42]
        default: XCTFail("Unexpected operation \(operation)")
        }
        let report = ["Tests": [["Successful": true, "StatusCode": "successful-ok", "ResponseAttributes": [attributes]]]]
        return NativeResult(status: 0, output: try PropertyListSerialization.data(fromPropertyList: report, format: .xml, options: 0))
    }
}

private extension String {
    var lines: [Substring] { split(separator: "\n") }
}
