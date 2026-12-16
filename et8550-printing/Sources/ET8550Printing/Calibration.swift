import Foundation

public enum CalibrationPattern: String, Codable, CaseIterable {
    case letterPlain = "letter-plain"
    case letterPlainLong = "letter-plain-long"
    case letterCardstock = "letter-cardstock"
    case envelopeFront = "envelope-front"
    case envelopeBack = "envelope-back"

    public static let originMM = 20.0
    public static let spanMM = 100.0
    public static let safeInsetMM = 12.7

    public var horizontalSpanMM: Double { self == .letterPlainLong ? 180 : Self.spanMM }
    public var verticalSpanMM: Double { self == .letterPlainLong ? 240 : Self.spanMM }

    public var paper: Paper {
        switch self {
        case .letterPlain, .letterPlainLong, .letterCardstock: return .letter
        case .envelopeFront, .envelopeBack: return .envelope6x9
        }
    }

    var topInsetMM: Double { self == .envelopeBack ? 40 : Self.safeInsetMM }

    var title: String {
        switch self {
        case .letterPlain: return "US LETTER  /  PLAIN PAPER"
        case .letterPlainLong: return "US LETTER  /  PLAIN PAPER  /  LONG GAUGES"
        case .letterCardstock: return "US LETTER  /  CARDSTOCK"
        case .envelopeFront: return "6 X 9 IN ENVELOPE  /  FRONT"
        case .envelopeBack: return "6 X 9 IN ENVELOPE  /  BACK"
        }
    }

    public func check(_ profile: PrintProfile) throws {
        try profile.validate()
        guard paper == profile.paper else { throw PrintingError("The calibration pattern and profile use different sheet sizes.") }
        switch self {
        case .letterPlain, .letterPlainLong:
            guard profile.mediaType == "stationery", !profile.thickPaper else {
                throw PrintingError("The plain-paper pattern requires stationery media with Thick Paper off.")
            }
        case .letterCardstock:
            guard profile.thickPaper else { throw PrintingError("Confirm Thick Paper for the cardstock calibration profile.") }
        case .envelopeFront, .envelopeBack:
            guard profile.thickPaper else { throw PrintingError("Confirm Thick Paper for the envelope calibration profile.") }
        }
    }
}

public enum CalibrationFeedOutcome: String, Codable {
    case reliable, skewed, misfeed, doubleFeed = "double-feed", noFeed = "no-feed", jam, unobserved
}

public enum CalibrationSmudging: String, Codable {
    case none, light, heavy, unobserved
}

public enum CalibrationMeasurementMethod: String, Codable {
    case photographicEstimate = "photographic-estimate"
    case directMeasurement = "direct-measurement"
}

public enum CalibrationDimensionalAssessment: String, Codable {
    case inconclusive
}

public struct CalibrationObservation: Codable {
    public let xOffsetMM: Double?
    public let yOffsetMM: Double?
    public let rotationDegreesClockwise: Double?
    public let horizontalSpanMM: Double?
    public let verticalSpanMM: Double?
    public let smudging: CalibrationSmudging
    public let feed: CalibrationFeedOutcome
    public let suspectedPrintheadContact: Bool
    public var measurementMethod: CalibrationMeasurementMethod? = nil
    public var dimensionalAssessment: CalibrationDimensionalAssessment? = nil

    var stopsTesting: Bool { feed == .jam || suspectedPrintheadContact }

    static func percent(_ span: Double?, expected: Double) -> Double? {
        span.map { $0 / expected * 100 }
    }

    func validate() throws {
        let signedValues = [xOffsetMM, yOffsetMM, rotationDegreesClockwise].compactMap { $0 }
        let spans = [horizontalSpanMM, verticalSpanMM].compactMap { $0 }
        guard signedValues.allSatisfy(\.isFinite), spans.allSatisfy({ $0.isFinite && $0 > 0 }) else {
            throw PrintingError("Supply finite measurements and positive measured spans, or null for unmeasured values.")
        }
    }
}

public struct CalibrationRun: Codable {
    public let id: UUID
    public let startedAt: Date
    public let queue: String
    public let pattern: CalibrationPattern
    public let profile: PrintProfile
    public let preparedPDFSHA256: String
    public let transport: String?
    public let submittedDataSHA256: String?
    public fileprivate(set) var cupsJobID: Int?
}

public struct CalibrationResult: Codable {
    public let schemaVersion: Int
    public let run: CalibrationRun
    public let recordedAt: Date
    public let observation: CalibrationObservation
    public let scaleXPercent: Double?
    public let scaleYPercent: Double?
    public let stopTesting: Bool
}

public struct CalibrationStore {
    private let directory: URL
    private var pending: URL { directory.appendingPathComponent("pending.json") }

    public init(directory: URL) throws {
        self.directory = directory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
    }

    public func requireReady() throws {
        let entries = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        for url in entries where url.lastPathComponent.hasPrefix("result-") && url.pathExtension == "json" {
            let result = try read(CalibrationResult.self, from: url)
            if result.stopTesting || result.observation.stopsTesting {
                throw PrintingError("Calibration stopped after a jam or suspected printhead contact. Keep the printer stopped and inspect it before planning more tests.")
            }
        }
        guard !entries.contains(where: { $0.lastPathComponent == pending.lastPathComponent }) else {
            throw PrintingError("One calibration test is pending. Verify the printer and record that test before starting another.")
        }
    }

    public func begin(pattern: CalibrationPattern, job: IPPJob) throws -> CalibrationRun {
        try requireReady()
        try pattern.check(job.profile)
        guard try validatePreparedPDF(job.pdf, size: pattern.paper.sizePoints) == 1 else {
            throw PrintingError("Each physical calibration test must contain exactly one prepared page.")
        }
        let digest = try pdfDigest(job.pdf)
        let run = CalibrationRun(id: UUID(), startedAt: Date(), queue: job.queue.name, pattern: pattern,
                                 profile: job.profile, preparedPDFSHA256: digest, transport: "cups-queue",
                                 submittedDataSHA256: digest, cupsJobID: nil)
        try write(run, to: pending, overwrite: false)
        return run
    }

    public func submitted(_ run: CalibrationRun, jobID: Int) throws {
        var current = try read(CalibrationRun.self, from: pending)
        guard current.id == run.id, current.cupsJobID == nil, jobID > 0 else {
            throw PrintingError("The pending calibration run does not match this CUPS job.")
        }
        current.cupsJobID = jobID
        try write(current, to: pending, overwrite: true)
    }

    public func record(_ observation: CalibrationObservation) throws -> URL {
        try observation.validate()
        let run = try read(CalibrationRun.self, from: pending)
        guard run.cupsJobID != nil || observation.stopsTesting else {
            throw PrintingError("The CUPS job ID is unconfirmed. Inspect the queue before recording a normal result or retrying.")
        }
        let result = CalibrationResult(schemaVersion: 1, run: run, recordedAt: Date(), observation: observation,
                                       scaleXPercent: CalibrationObservation.percent(observation.horizontalSpanMM,
                                                                                     expected: run.pattern.horizontalSpanMM),
                                       scaleYPercent: CalibrationObservation.percent(observation.verticalSpanMM,
                                                                                     expected: run.pattern.verticalSpanMM),
                                       stopTesting: observation.stopsTesting)
        let output = directory.appendingPathComponent("result-\(run.id.uuidString).json")
        try write(result, to: output, overwrite: false)
        try FileManager.default.removeItem(at: pending)
        return output
    }

    private func read<Value: Decodable>(_ type: Value.Type, from url: URL) throws -> Value {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(type, from: Data(contentsOf: url))
    }

    private func write<Value: Encodable>(_ value: Value, to url: URL, overwrite: Bool) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(value).write(to: url, options: overwrite ? .atomic : .withoutOverwriting)
    }
}
