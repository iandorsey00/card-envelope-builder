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
        if surface == .envelopeBack { return [.envelope] }
        return surface == .envelope ? [.envelope, .envelopeCassette] : [.letter, .cardstockRear, .cardstock]
    }

    public static func defaultPreset(for surface: Surface) -> Self {
        surface.isEnvelope ? .envelope : .letter
    }

    public var isPlainPaper: Bool { self == .letter }
}

public struct PrintPlan {
    public let proof: Data
    public var artwork: Data { source }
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
    private let style: PrintStyle

    public init(design: Design, surface: Surface, preset: PrintPreset, queueName: String, profiles: URL,
                reloadAfterInterior: Bool = false) throws {
        guard PrintPreset.available(for: surface).contains(preset) else {
            throw BuilderError("Choose a print profile for the selected sheet size.")
        }
        if EnvelopeArtwork.usesApprovedLayout(design, on: surface) {
            let required: PrintPreset = surface == .envelopeBack ? .envelope : .envelopeCassette
            guard preset == required, !reloadAfterInterior else {
                throw BuilderError("Use Cassette 2 for envelope fronts and the rear top feeder for backs.")
            }
            let batch = EnvelopeBatch(design: design)
            let sheet = EnvelopeBatch.Sheet(number: 1, isBack: surface == .envelopeBack)
            try self.init(envelope: batch, sheet: sheet, typeface: design.envelopeTypefaceChoice,
                          queueName: queueName, profiles: profiles)
            return
        }
        let profileURL = profiles.appendingPathComponent(preset.rawValue).appendingPathExtension("json")
        let profile = try PrintProfile.load(profileURL)
        let guide = try PaperLoadingGuide(surface: surface, profile: profile, reloadAfterInterior: reloadAfterInterior)
        let queue = try CUPSQueue(queueName)
        let source = try Artwork.pdf(design, surfaces: [surface])
        try self.init(source: source, profile: profile, profileURL: profileURL, guide: guide, queue: queue, style: .automatic)
    }

    public init(envelope batch: EnvelopeBatch, sheet: EnvelopeBatch.Sheet, typeface: EnvelopeTypeface,
                queueName: String, profiles: URL) throws {
        let preset: PrintPreset = sheet.isBack ? .envelope : .envelopeCassette
        let profileURL = profiles.appendingPathComponent(preset.rawValue).appendingPathExtension("json")
        let profile = try PrintProfile.load(profileURL)
        guard profile.paper == .envelope6x9, profile.feed == (sheet.isBack ? .rear : .cassette2),
              profile.mediaType == "envelope", profile.thickPaper, profile.offsetXPoints == 0, profile.offsetYPoints == 0,
              profile.scaleCompensation == nil else {
            throw BuilderError("Choose the validated 6 × 9 envelope profile for this feed.")
        }
        let guide = sheet.isBack ? .envelopeBack : try PaperLoadingGuide(surface: .envelope, profile: profile, reloadAfterInterior: false)
        let queue = try CUPSQueue(queueName)
        let source = try batch.pdf(for: sheet, typeface: typeface)
        try self.init(source: source, profile: profile, profileURL: profileURL, guide: guide, queue: queue, style: .highQualityMonochrome)
    }

    private init(source: Data, profile: PrintProfile, profileURL: URL, guide: PaperLoadingGuide, queue: CUPSQueue,
                 style: PrintStyle) throws {
        var profile = profile
        profile.rotation = guide.artworkRotation
        let directory = try Self.makeScratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let job = try Self.prepare(source: source, profile: profile, queue: queue, style: style, in: directory)

        self.source = source
        self.queue = queue
        self.profile = profile
        self.style = style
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
        let job = try Self.prepare(source: source, profile: profile, queue: queue, style: style, in: directory)
        let capabilities = try client.capabilities(queue, scratch: directory)
        try capabilities.check(profile, style: style)
        guard capabilities.acceptsJobs else { throw BuilderError("The ET-8550 queue is not accepting jobs.") }
        try client.validate(job, scratch: directory)
    }

    public struct SubmissionUnconfirmed: LocalizedError {
        public var errorDescription: String? { "Check the envelope and the printer queue before trying again." }
    }

    public func submitEnvelope(client: CUPSClient = CUPSClient(), confirm: () -> Bool) throws -> Int {
        guard style == .highQualityMonochrome else { throw BuilderError("Choose an envelope side to print.") }
        let directory = try Self.makeScratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let pdf = directory.appendingPathComponent("prepared.pdf")
        try proof.write(to: pdf, options: .withoutOverwriting)
        let job = try IPPJob(queue: queue, profile: profile, pdf: pdf, style: style)
        var confirmed = false
        do {
            return try client.submit(job, scratch: directory) { _ in
                confirmed = confirm()
                return confirmed
            }
        } catch {
            if confirmed { throw SubmissionUnconfirmed() }
            throw error
        }
    }

    public static func localQueueNames(client: CUPSClient = CUPSClient()) throws -> [String] {
        try client.queues().split(separator: "\n").compactMap { line in
            let words = line.split(separator: " ", maxSplits: 2)
            guard words.count >= 2, words[0] == "printer", let queue = try? CUPSQueue(String(words[1])) else { return nil }
            return queue.name
        }
    }

    private static func prepare(source: Data, profile: PrintProfile, queue: CUPSQueue, style: PrintStyle, in directory: URL) throws -> IPPJob {
        let input = directory.appendingPathComponent("artwork.pdf")
        let output = directory.appendingPathComponent("prepared.pdf")
        try source.write(to: input, options: .withoutOverwriting)
        _ = try preparePDF(input: input, output: output, profile: profile, pages: "1")
        return try IPPJob(queue: queue, profile: profile, pdf: output, style: style)
    }

    private static func makeScratch() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("builder-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        return url
    }
}
