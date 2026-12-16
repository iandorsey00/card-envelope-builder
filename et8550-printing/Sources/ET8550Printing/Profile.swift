import Foundation

public struct PrintingError: LocalizedError {
    public let errorDescription: String?
    public init(_ message: String) { errorDescription = message }
}

public enum Paper: String, Codable {
    case envelope6x9 = "envelope-6x9"
    case letter = "us-letter"

    public var sizePoints: CGSize {
        switch self {
        case .envelope6x9: return CGSize(width: 432, height: 648)
        case .letter: return CGSize(width: 612, height: 792)
        }
    }

    public var sizeIPP: (width: Int, height: Int) {
        switch self {
        case .envelope6x9: return (15240, 22860)
        case .letter: return (21590, 27940)
        }
    }
}

public enum Feed: String, Codable {
    case rear, manual
    case cassette2 = "main"

    public var loadingInstruction: String {
        switch self {
        case .rear: return "Load the Rear Paper Feeder (rear stack tray)."
        case .manual: return "Use the Rear Paper Feed Slot with its support. Feed one sheet when prompted."
        case .cassette2: return "Load Cassette 2, the lower front cassette."
        }
    }
}

public struct PrintScaleCompensation: Codable {
    public let x: Double
    public let y: Double
}

public struct PrintProfile: Codable {
    public let schemaVersion: Int
    public let id: String
    public let revision: Int
    public let paper: Paper
    public var feed: Feed
    public let mediaType: String
    public let marginHundredthsMM: Int
    public let thickPaper: Bool
    public var rotation: Int
    public var offsetXPoints: Double
    public var offsetYPoints: Double
    public var scaleCompensation: PrintScaleCompensation? = nil

    public static func load(_ url: URL) throws -> Self {
        let profile = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        try profile.validate()
        return profile
    }

    public func validate() throws {
        guard schemaVersion == 1, revision >= 1 else { throw PrintingError("Unsupported profile schema or revision.") }
        guard id.range(of: #"\A[a-z0-9][a-z0-9-]*\z"#, options: .regularExpression) != nil,
              mediaType.range(of: #"\A[a-z0-9][a-z0-9._-]*\z"#, options: .regularExpression) != nil,
              mediaType != "auto", mediaType != "any" else { throw PrintingError("Specify a profile ID and an explicit IPP media type.") }
        guard paper != .envelope6x9 || mediaType == "envelope" else {
            throw PrintingError("Use the envelope media type for 6 × 9 inch envelopes.")
        }
        if ["com.epson-thickpaper1", "com.epson-thickpaper2"].contains(mediaType), feed != .manual {
            throw PrintingError("Epson Card Stock 1/2 requires the manual rear paper feed slot.")
        }
        let size = paper.sizeIPP
        guard marginHundredthsMM > 0, marginHundredthsMM < min(size.width, size.height) / 2 else {
            throw PrintingError("The profile must specify a positive, non-borderless media margin.")
        }
        guard [0, 90, 180, 270].contains(rotation), offsetXPoints.isFinite, offsetYPoints.isFinite,
              abs(offsetXPoints) < paper.sizePoints.width, abs(offsetYPoints) < paper.sizePoints.height else {
            throw PrintingError("Use a quarter-turn rotation and finite calibration offsets smaller than the sheet.")
        }
        if let scale = scaleCompensation {
            guard scale.x.isFinite, scale.y.isFinite, scale.x > 0, scale.y > 0 else {
                throw PrintingError("Use positive, finite X and Y scale compensation factors.")
            }
            guard paper == .letter, mediaType == "stationery", feed == .rear, !thickPaper else {
                throw PrintingError("Scale compensation is restricted to Letter plain paper in the rear stack feeder with Thick Paper off.")
            }
        }
    }
}

public func selectedPages(_ specification: String?, count: Int) throws -> [Int] {
    guard count > 0 else { throw PrintingError("The PDF has no pages.") }
    guard let specification else { return Array(1...count) }
    var pages: [Int] = []
    var seen = Set<Int>()
    for item in specification.split(separator: ",", omittingEmptySubsequences: false) {
        let bounds = item.split(separator: "-", omittingEmptySubsequences: false)
        guard (1...2).contains(bounds.count), let start = Int(bounds[0]), let end = Int(bounds.last ?? ""),
              start >= 1, end >= start, end <= count else {
            throw PrintingError("Invalid page selection. Use 1-based pages or ascending ranges within the PDF.")
        }
        for page in start...end {
            guard seen.insert(page).inserted else { throw PrintingError("A page was selected more than once.") }
            pages.append(page)
        }
    }
    guard !pages.isEmpty else { throw PrintingError("Select at least one page.") }
    return pages
}
