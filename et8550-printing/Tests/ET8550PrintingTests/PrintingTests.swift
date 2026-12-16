import CoreGraphics
import Foundation
import XCTest
@testable import ET8550Printing

final class PrintingTests: XCTestCase {
    private var scratch: URL!

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: scratch) }

    private func profile(_ paper: Paper = .envelope6x9) -> PrintProfile {
        PrintProfile(schemaVersion: 1, id: "test", revision: 1, paper: paper, feed: .rear,
                     mediaType: paper == .letter ? "com.epson-thickpaper1" : "envelope", marginHundredthsMM: 300,
                     thickPaper: true, rotation: 0, offsetXPoints: 0, offsetYPoints: 0)
    }

    private func pdf(_ name: String, sizes: [CGSize]) throws -> URL {
        let url = scratch.appendingPathComponent(name)
        let context = try XCTUnwrap(CGContext(url as CFURL, mediaBox: nil, nil))
        for (index, size) in sizes.enumerated() {
            var box = CGRect(origin: .zero, size: size)
            let boxData = Data(bytes: &box, count: MemoryLayout<CGRect>.size)
            context.beginPDFPage([kCGPDFContextMediaBox as String: boxData] as CFDictionary)
            context.setFillColor(CGColor(gray: 0, alpha: 1))
            context.fill(CGRect(x: 40 + 30 * index, y: 50, width: 12, height: 12))
            context.endPDFPage()
        }
        context.closePDF()
        return url
    }

    private func darkestPixel(_ url: URL, page: Int, x: Int, y: Int) throws -> UInt8 {
        let doc = try XCTUnwrap(CGPDFDocument(url as CFURL))
        let sheet = try XCTUnwrap(doc.page(at: page))
        let box = sheet.getBoxRect(.mediaBox)
        let width = Int(box.width), height = Int(box.height)
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                               bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                               bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.setFillColor(gray: 1, alpha: 1); context.fill(box)
        context.drawPDFPage(sheet)
        let bytes = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        return bytes[(height - 1 - y) * context.bytesPerRow + x]
    }

    func testPagesPreserveSelectionOrderAndRejectAmbiguity() throws {
        XCTAssertEqual(try selectedPages("4,1-2", count: 4), [4, 1, 2])
        for invalid in ["", "0", "4-1", "1,1", "1-2,2", "1,", "6", "2--4"] {
            XCTAssertThrowsError(try selectedPages(invalid, count: 4), invalid)
        }
    }

    func testPDFSelectionRotationAndOffsetsPreservePhysicalScale() throws {
        let landscape = CGSize(width: 648, height: 432)
        let source = try pdf("landscape.pdf", sizes: [landscape, landscape])
        let out = scratch.appendingPathComponent("prepared.pdf")
        var spec = profile()
        spec.rotation = 90; spec.offsetXPoints = 7; spec.offsetYPoints = -4
        let prepared = try preparePDF(input: source, output: out, profile: spec, pages: "2,1")
        XCTAssertEqual(prepared.sourcePages, [2, 1])
        XCTAssertEqual(try validatePreparedPDF(out, size: CGSize(width: 432, height: 648)), 2)
        // The lower-left source mark moves to the top left, 12 pt wide with a 1:1 transform.
        XCTAssertLessThan(try darkestPixel(out, page: 1, x: 58, y: 565), 12)
        XCTAssertGreaterThan(try darkestPixel(out, page: 1, x: 56, y: 565), 240)
        XCTAssertGreaterThan(try darkestPixel(out, page: 1, x: 69, y: 565), 240)
        XCTAssertLessThan(try darkestPixel(out, page: 2, x: 61, y: 598), 12)
    }

    func testRejectsIncorrectSizeAndNeverOverwrites() throws {
        let source = try pdf("letter.pdf", sizes: [Paper.letter.sizePoints])
        let out = scratch.appendingPathComponent("preview.pdf")
        XCTAssertThrowsError(try preparePDF(input: source, output: out, profile: profile(), pages: nil))
        XCTAssertFalse(FileManager.default.fileExists(atPath: out.path))
        try makeCalibrationPDF(out, paper: .letter)
        let digest = try pdfDigest(out)
        XCTAssertThrowsError(try preparePDF(input: source, output: out, profile: profile(.letter), pages: nil))
        XCTAssertEqual(try pdfDigest(out), digest)
    }

    func testPDFCompensationUsesSheetAxesAfterRotationAndKeepsPageBoxes() throws {
        let source = try pdf("letter-landscape.pdf", sizes: [CGSize(width: 792, height: 612)])
        let output = scratch.appendingPathComponent("compensated.pdf")
        var plain = PrintProfile(schemaVersion: 1, id: "letter-plain", revision: 2, paper: .letter, feed: .rear,
                                 mediaType: "stationery", marginHundredthsMM: 300, thickPaper: false,
                                 rotation: 90, offsetXPoints: 7, offsetYPoints: -4)
        plain.scaleCompensation = PrintScaleCompensation(x: 1.1, y: 0.9)
        _ = try preparePDF(input: source, output: output, profile: plain, pages: nil)
        XCTAssertEqual(try validatePreparedPDF(output, size: Paper.letter.sizePoints), 1)
        // After rotation, the mark starts at (50, 740). Scaling and offsets put it at (62, 662).
        XCTAssertLessThan(try darkestPixel(output, page: 1, x: 68, y: 667), 12)
        XCTAssertGreaterThan(try darkestPixel(output, page: 1, x: 61, y: 667), 240)
        XCTAssertGreaterThan(try darkestPixel(output, page: 1, x: 77, y: 667), 240)
        XCTAssertGreaterThan(try darkestPixel(output, page: 1, x: 68, y: 660), 240)
        XCTAssertGreaterThan(try darkestPixel(output, page: 1, x: 68, y: 675), 240)

        let compensation = plain.scaleCompensation
        plain.feed = .manual
        XCTAssertThrowsError(try plain.validate())
        plain.feed = .rear
        plain.scaleCompensation = PrintScaleCompensation(x: 0, y: 1)
        XCTAssertThrowsError(try plain.validate())

        var envelope = profile()
        envelope.scaleCompensation = compensation
        XCTAssertThrowsError(try envelope.validate())
        var cardstock = profile(.letter)
        cardstock.feed = .manual
        XCTAssertNoThrow(try cardstock.validate())
        cardstock.scaleCompensation = compensation
        XCTAssertThrowsError(try cardstock.validate())
    }

    func testRejectsUntrustedQueueNamesAndProfileFields() throws {
        for invalid in ["-P", "Remote/printers", "two words", "Queue\nPrint-Job"] {
            XCTAssertThrowsError(try CUPSQueue(invalid))
        }
        var invalid = profile()
        invalid.offsetXPoints = .infinity
        XCTAssertThrowsError(try invalid.validate())
        invalid = profile(); invalid.rotation = 45
        XCTAssertThrowsError(try invalid.validate())
        invalid = profile(.letter)
        XCTAssertThrowsError(try invalid.validate(), "Epson Card Stock 1 requires manual feed")
    }

    private func simulatedAttributes() -> [String: Any] {
        ["printer-make-and-model": "EPSON ET-8550 Series-AirPrint", "printer-is-accepting-jobs": true,
         "media-source-supported": ["rear", "manual"], "media-type-supported": ["envelope", "com.epson-thickpaper1"],
         "media-size-supported": [["x-dimension": ["lower": 5398, "upper": 32914], "y-dimension": ["lower": 8608, "upper": 199990]]],
         "media-col-supported": ["media-size", "media-source", "media-type"],
         "sides-supported": ["one-sided", "two-sided-long-edge"], "sides-default": "two-sided-long-edge",
         "print-scaling-supported": ["none", "fit"], "document-format-supported": "application/pdf",
         "orientation-requested-supported": [3, 4, 5, 6], "operations-supported": [2, 4, 11]]
    }

    private func reply(_ attributes: [String: Any], status: String = "successful-ok") throws -> NativeResult {
        let ok = status == "successful-ok"
        let test: [String: Any] = ["StatusCode": status, "Successful": ok, "ResponseAttributes": [attributes]]
        let data = try PropertyListSerialization.data(fromPropertyList: ["Tests": [test]], format: .xml, options: 0)
        return NativeResult(status: ok ? 0 : 1, output: data)
    }

    func testTicketsUseExplicitMediaAndSeparateValidationFromPrinting() throws {
        let job = try IPPJob(queue: CUPSQueue("ET_8550"), profile: profile(), pdf: scratch.appendingPathComponent("test.pdf"))
        let validation = job.ticket(.validate)
        let printing = job.ticket(.print)
        XCTAssertTrue(validation.contains("sides one-sided"))
        XCTAssertTrue(validation.contains("print-scaling none"))
        XCTAssertTrue(validation.contains("x-dimension 15240"))
        XCTAssertTrue(validation.contains("y-dimension 22860"))
        XCTAssertTrue(validation.contains("ipp-attribute-fidelity true"))
        XCTAssertFalse(validation.contains("FILE"))
        XCTAssertTrue(printing.contains("FILE $filename"))
        let file = scratch.appendingPathComponent("script.test")
        XCTAssertFalse(job.command(.validate, ticketFile: file).contains("-f"))
        XCTAssertTrue(job.command(.print, ticketFile: file).contains(job.pdf.path))
    }

    func testConfirmationIsRequiredAfterStrictValidation() throws {
        let input = try pdf("fictional.pdf", sizes: [Paper.envelope6x9.sizePoints])
        let job = try IPPJob(queue: CUPSQueue("ET_8550"), profile: profile(), pdf: input)
        var operations: [String] = []
        let client = CUPSClient { tool, argv in
            XCTAssertEqual(tool, "/usr/bin/ipptool")
            let ticket = try String(contentsOfFile: try XCTUnwrap(argv.last), encoding: .utf8)
            if ticket.contains("OPERATION Get-Printer-Attributes") {
                operations.append("discover")
                return try self.reply(self.simulatedAttributes())
            }
            if ticket.contains("OPERATION Validate-Job") {
                operations.append("validate")
                XCTAssertFalse(argv.contains("-f"))
                return try self.reply([:])
            }
            operations.append("print")
            return try self.reply(["job-id": 17])
        }
        XCTAssertThrowsError(try client.submit(job, scratch: scratch) { _ in operations.append("decline"); return false })
        XCTAssertEqual(operations, ["discover", "validate", "decline"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: scratch.appendingPathComponent("print.test").path))

        let second = scratch.appendingPathComponent("second")
        try FileManager.default.createDirectory(at: second, withIntermediateDirectories: false)
        operations.removeAll()
        XCTAssertEqual(try client.submit(job, scratch: second) { phrase in
            XCTAssertTrue(phrase.hasPrefix("PRINT ET_8550 "))
            operations.append("confirm")
            return true
        }, 17)
        XCTAssertEqual(operations, ["discover", "validate", "confirm", "print"])
    }

    func testSubstitutionStatusBlocksSubmissionBeforePrompt() throws {
        let input = try pdf("fictional.pdf", sizes: [Paper.envelope6x9.sizePoints])
        let job = try IPPJob(queue: CUPSQueue("ET_8550"), profile: profile(), pdf: input)
        let client = CUPSClient { _, argv in
            let ticket = try String(contentsOfFile: try XCTUnwrap(argv.last), encoding: .utf8)
            if ticket.contains("OPERATION Get-Printer-Attributes") { return try self.reply(self.simulatedAttributes()) }
            XCTAssertTrue(ticket.contains("OPERATION Validate-Job"))
            return try self.reply([:], status: "successful-ok-ignored-or-substituted-attributes")
        }
        XCTAssertThrowsError(try client.submit(job, scratch: scratch) { _ in XCTFail("Unexpected print prompt"); return true })
    }

    func testAdvertisedLimitsBlockJobEvenIfQueueWouldAcceptValidation() throws {
        let input = try pdf("fictional.pdf", sizes: [Paper.envelope6x9.sizePoints])
        let job = try IPPJob(queue: CUPSQueue("ET_8550"), profile: profile(), pdf: input)
        let client = CUPSClient { _, argv in
            let ticket = try String(contentsOfFile: try XCTUnwrap(argv.last), encoding: .utf8)
            XCTAssertTrue(ticket.contains("OPERATION Get-Printer-Attributes"))
            var attributes = self.simulatedAttributes()
            attributes["media-size-supported"] = ["x-dimension": 21590, "y-dimension": 27940]
            return try self.reply(attributes)
        }
        XCTAssertThrowsError(try client.submit(job, scratch: scratch) { _ in XCTFail("Unexpected print prompt"); return true })
        XCTAssertFalse(FileManager.default.fileExists(atPath: scratch.appendingPathComponent("validate.test").path))
    }

    func testPreparedPDFChangeDuringConfirmationBlocksSubmission() throws {
        let input = try pdf("fictional.pdf", sizes: [Paper.envelope6x9.sizePoints])
        let job = try IPPJob(queue: CUPSQueue("ET_8550"), profile: profile(), pdf: input)
        let client = CUPSClient { _, argv in
            let ticket = try String(contentsOfFile: try XCTUnwrap(argv.last), encoding: .utf8)
            if ticket.contains("OPERATION Get-Printer-Attributes") { return try self.reply(self.simulatedAttributes()) }
            XCTAssertTrue(ticket.contains("OPERATION Validate-Job"))
            return try self.reply([:])
        }
        XCTAssertThrowsError(try client.submit(job, scratch: scratch) { _ in
            try Data("changed PDF".utf8).write(to: input)
            return true
        })
        XCTAssertFalse(FileManager.default.fileExists(atPath: scratch.appendingPathComponent("print.test").path))
    }

    func testCalibrationPatternCasesUseOneSheetAndCheckProfile() throws {
        for pattern in CalibrationPattern.allCases {
            let url = scratch.appendingPathComponent("\(pattern.rawValue).pdf")
            try makeCalibrationPDF(url, pattern: pattern)
            XCTAssertEqual(try validatePreparedPDF(url, size: pattern.paper.sizePoints), 1)
        }
        XCTAssertThrowsError(try CalibrationPattern.letterPlain.check(profile(.letter)))
        XCTAssertThrowsError(try CalibrationPattern.envelopeBack.check(profile(.letter)))
        XCTAssertNoThrow(try CalibrationPattern.envelopeBack.check(profile()))
    }

    func testCalibrationRecordsMeasurementsAndRequiresAnOutcomeBeforeNextRun() throws {
        let input = scratch.appendingPathComponent("front.pdf")
        try makeCalibrationPDF(input, pattern: .envelopeFront)
        let job = try IPPJob(queue: CUPSQueue("ET_8550"), profile: profile(), pdf: input)
        let store = try CalibrationStore(directory: scratch.appendingPathComponent("results"))
        let run = try store.begin(pattern: .envelopeFront, job: job)
        XCTAssertThrowsError(try store.begin(pattern: .envelopeBack, job: job))
        try store.submitted(run, jobID: 41)
        let observation = CalibrationObservation(xOffsetMM: 0.5, yOffsetMM: -0.9, rotationDegreesClockwise: 0.2,
                                                 horizontalSpanMM: 99.8, verticalSpanMM: 100.1, smudging: .light,
                                                 feed: .skewed, suspectedPrintheadContact: false)
        let saved = try store.record(observation)
        let result = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: saved)) as? [String: Any])
        XCTAssertEqual(try XCTUnwrap(result["scaleXPercent"] as? Double), 99.8, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(result["scaleYPercent"] as? Double), 100.1, accuracy: 0.0001)
        XCTAssertEqual(result["stopTesting"] as? Bool, false)
        XCTAssertThrowsError(try store.record(observation))
        XCTAssertNoThrow(try store.requireReady())
    }

    func testLongCalibrationUsesTheReferenceLengthForEachAxis() throws {
        let pattern = CalibrationPattern.letterPlainLong
        XCTAssertEqual(pattern.horizontalSpanMM, 180)
        XCTAssertEqual(pattern.verticalSpanMM, 240)
        let input = scratch.appendingPathComponent("long.pdf")
        try makeCalibrationPDF(input, pattern: pattern)
        let plain = PrintProfile(schemaVersion: 1, id: "letter-plain", revision: 1, paper: .letter, feed: .rear,
                                 mediaType: "stationery", marginHundredthsMM: 300, thickPaper: false,
                                 rotation: 0, offsetXPoints: 0, offsetYPoints: 0)
        let job = try IPPJob(queue: CUPSQueue("ET_8550"), profile: plain, pdf: input)
        let store = try CalibrationStore(directory: scratch.appendingPathComponent("long-results"))
        let run = try store.begin(pattern: pattern, job: job)
        try store.submitted(run, jobID: 42)
        let observation = CalibrationObservation(xOffsetMM: nil, yOffsetMM: nil, rotationDegreesClockwise: nil,
                                                 horizontalSpanMM: 176.4, verticalSpanMM: 235.2,
                                                 smudging: .none, feed: .reliable, suspectedPrintheadContact: false,
                                                 measurementMethod: .photographicEstimate)
        let file = try store.record(observation)
        let result = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        XCTAssertEqual(try XCTUnwrap(result["scaleXPercent"] as? Double), 98, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(result["scaleYPercent"] as? Double), 98, accuracy: 0.0001)
        let savedObservation = try XCTUnwrap(result["observation"] as? [String: Any])
        XCTAssertEqual(savedObservation["measurementMethod"] as? String, "photographic-estimate")
    }

    func testJamAndSuspectedPrintheadContactStopCalibration() throws {
        let input = scratch.appendingPathComponent("front.pdf")
        try makeCalibrationPDF(input, pattern: .envelopeFront)
        let job = try IPPJob(queue: CUPSQueue("ET_8550"), profile: profile(), pdf: input)
        for (index, feed, contact) in [(1, CalibrationFeedOutcome.jam, false), (2, .reliable, true)] {
            let store = try CalibrationStore(directory: scratch.appendingPathComponent("results-\(index)"))
            let run = try store.begin(pattern: .envelopeFront, job: job)
            try store.submitted(run, jobID: index)
            let observation = CalibrationObservation(xOffsetMM: nil, yOffsetMM: nil, rotationDegreesClockwise: nil,
                                                     horizontalSpanMM: nil, verticalSpanMM: nil, smudging: .unobserved,
                                                     feed: feed, suspectedPrintheadContact: contact)
            _ = try store.record(observation)
            XCTAssertThrowsError(try store.requireReady())
        }
    }
}
