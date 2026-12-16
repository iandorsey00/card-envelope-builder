import ET8550Printing
import Foundation

public enum PrintPreset: String, CaseIterable, Identifiable {
    case letter = "letter-plain.v1"
    case cardstock = "letter-cardstock.v1", envelope = "envelope-6x9.v1"
    case cardstockRear = "letter-cardstock-rear.v1", envelopeCassette = "envelope-6x9-cassette2.v1"

    public var id: Self { self }

    public var title: String {
        switch self {
        case .letter: return "Plain paper · uncompensated"
        case .cardstock: return "Card Stock 1 · manual slot"
        case .cardstockRear: return "Cardstock · Plain Paper, rear feeder"
        case .envelope: return "6 × 9 envelope · rear feeder"
        case .envelopeCassette: return "6 × 9 envelope · Cassette 2"
        }
    }

    public static func available(for surface: Surface) -> [Self] {
        surface == .envelope ? [.envelope, .envelopeCassette] : [.letter, .cardstockRear, .cardstock]
    }

    public static func defaultPreset(for surface: Surface) -> Self {
        surface == .envelope ? .envelope : .letter
    }

    public var isPlainPaper: Bool { self == .letter }
}

public struct PrintPlan {
    public let proof: Data
    public let command: String
    public let ticket: String
    public let feedInstruction: String
    public let mediaType: String
    public let thickPaper: Bool
    public let scaleX: Double
    public let scaleY: Double
    public let profileURL: URL
    public let loadingGuide: PaperLoadingGuide
    private let source: Data
    private let queue: CUPSQueue
    private let profile: PrintProfile

    public init(design: Design, surface: Surface, preset: PrintPreset, queueName: String, profiles: URL,
                reloadAfterInterior: Bool = false) throws {
        guard PrintPreset.available(for: surface).contains(preset) else {
            throw BuilderError("Choose a print profile for the selected sheet size.")
        }
        let profileURL = profiles.appendingPathComponent(preset.rawValue).appendingPathExtension("json")
        var profile = try PrintProfile.load(profileURL)
        let guide = try PaperLoadingGuide(surface: surface, profile: profile, reloadAfterInterior: reloadAfterInterior)
        profile.rotation = guide.artworkRotation
        let queue = try CUPSQueue(queueName)
        let source = try Artwork.pdf(design, surfaces: [surface])
        let directory = try Self.makeScratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let job = try Self.prepare(source: source, profile: profile, queue: queue, in: directory)

        self.source = source
        self.queue = queue
        self.profile = profile
        self.profileURL = profileURL
        self.loadingGuide = guide
        self.proof = try Data(contentsOf: job.pdf)
        // These prospective paths describe the files the printing module supplies for a real run.
        self.command = shellCommand(job.command(.print, ticketFile: directory.appendingPathComponent("print.test")))
        self.ticket = job.ticket(.print)
        self.feedInstruction = profile.feed.loadingInstruction
        self.mediaType = profile.mediaType
        self.thickPaper = profile.thickPaper
        self.scaleX = profile.scaleCompensation?.x ?? 1
        self.scaleY = profile.scaleCompensation?.y ?? 1
    }

    public func validate(client: CUPSClient = CUPSClient()) throws {
        let directory = try Self.makeScratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let job = try Self.prepare(source: source, profile: profile, queue: queue, in: directory)
        let capabilities = try client.capabilities(queue, scratch: directory)
        try capabilities.check(profile)
        guard capabilities.acceptsJobs else { throw BuilderError("The ET-8550 queue is not accepting jobs.") }
        try client.validate(job, scratch: directory)
    }

    public static func localQueueNames(client: CUPSClient = CUPSClient()) throws -> [String] {
        try client.queues().split(separator: "\n").compactMap { line in
            let words = line.split(separator: " ", maxSplits: 2)
            guard words.count >= 2, words[0] == "printer", let queue = try? CUPSQueue(String(words[1])) else { return nil }
            return queue.name
        }
    }

    private static func prepare(source: Data, profile: PrintProfile, queue: CUPSQueue, in directory: URL) throws -> IPPJob {
        let input = directory.appendingPathComponent("artwork.pdf")
        let output = directory.appendingPathComponent("prepared.pdf")
        try source.write(to: input, options: .withoutOverwriting)
        _ = try preparePDF(input: input, output: output, profile: profile, pages: "1")
        return try IPPJob(queue: queue, profile: profile, pdf: output)
    }

    private static func makeScratch() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("builder-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        return url
    }
}
