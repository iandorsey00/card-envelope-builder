import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

public enum Surface: String, CaseIterable, Identifiable {
    case outside, inside, envelope, envelopeBack

    public var id: Self { self }
    public var title: String {
        switch self {
        case .outside: return "Card outside"
        case .inside: return "Card inside"
        case .envelope: return "Envelope front"
        case .envelopeBack: return "Envelope back"
        }
    }

    public var isEnvelope: Bool { self == .envelope || self == .envelopeBack }

    public var size: CGSize {
        isEnvelope ? CGSize(width: 648, height: 432) : CGSize(width: 792, height: 612)
    }

    public var sizeLabel: String { isEnvelope ? "9 × 6 in" : "11 × 8½ in" }
}

public enum RulerUnit: String, CaseIterable, Identifiable {
    case inches, millimeters, points

    public var id: Self { self }
    public var title: String { rawValue.capitalized }

    public var symbol: String {
        switch self {
        case .inches: return "in"
        case .millimeters: return "mm"
        case .points: return "pt"
        }
    }

    private var pointsPerUnit: Double {
        switch self {
        case .inches: return 72
        case .millimeters: return 72 / 25.4
        case .points: return 1
        }
    }

    public func points(from value: Double) -> Double { value * pointsPerUnit }
    public func value(fromPoints points: Double) -> Double { points / pointsPerUnit }

    public func majorStep(at scale: Double) -> Double {
        let steps: [Double]
        switch self {
        case .inches: steps = [0.25, 0.5, 1, 2, 4]
        case .millimeters: steps = [5, 10, 20, 50, 100]
        case .points: steps = [20, 25, 50, 100, 200, 500]
        }
        return steps.first { points(from: $0) * scale >= 44 } ?? steps.last!
    }
}

public enum GuideAxis: String, Codable, CaseIterable, Identifiable {
    case horizontal, vertical

    public var id: Self { self }
    public var title: String { rawValue.capitalized }

    public func coordinate(of point: CGPoint) -> Double { self == .vertical ? point.x : point.y }
    public func limit(on surface: Surface) -> Double { self == .vertical ? surface.size.width : surface.size.height }
}

public enum GuideScope: String, Codable, CaseIterable, Identifiable {
    case bothCardSides, bothEnvelopeSides, outside, inside, envelope, envelopeBack

    public var id: Self { self }
    public var title: String {
        switch self {
        case .bothCardSides: return "Both card sides"
        case .bothEnvelopeSides: return "Both envelope sides"
        case .outside: return Surface.outside.title
        case .inside: return Surface.inside.title
        case .envelope: return Surface.envelope.title
        case .envelopeBack: return Surface.envelopeBack.title
        }
    }

    public init(_ surface: Surface) {
        switch surface {
        case .outside: self = .outside
        case .inside: self = .inside
        case .envelope: self = .envelope
        case .envelopeBack: self = .envelopeBack
        }
    }

    public func includes(_ surface: Surface) -> Bool {
        self == GuideScope(surface) || (self == .bothCardSides && !surface.isEnvelope)
            || (self == .bothEnvelopeSides && surface.isEnvelope)
    }

    public var surfaces: [Surface] { Surface.allCases.filter(includes) }
}

public struct SheetGuide: Codable, Equatable, Identifiable {
    public static let maximumCount = 200
    public let id: UUID
    public var axis: GuideAxis
    /// Sheet points, measured from the left edge for vertical guides and the top edge for horizontal guides.
    public var position: Double
    public var scope: GuideScope
    public var isLocked: Bool

    public init(id: UUID = UUID(), axis: GuideAxis, position: Double, scope: GuideScope, isLocked: Bool = false) {
        self.id = id
        self.axis = axis
        self.position = position
        self.scope = scope
        self.isLocked = isLocked
    }

    var isValid: Bool {
        position.isFinite && scope.surfaces.allSatisfy { (0...axis.limit(on: $0)).contains(position) }
    }
}

public enum CanvasObjectID: String, Codable, CaseIterable, Identifiable {
    case headline, subtitle, backNote, message, closing, sender, recipient, photo, insidePhoto
    case artwork, greeting, label, qr, inscription

    public var id: Self { self }
    public var title: String {
        switch self {
        case .headline: return "Cover title"
        case .subtitle: return "Cover subtitle"
        case .backNote: return "Back note"
        case .message: return "Message"
        case .closing: return "Closing"
        case .sender: return "Return address"
        case .recipient: return "Recipient"
        case .photo, .insidePhoto: return "Photo"
        case .artwork: return "Artwork"
        case .greeting: return "Greeting"
        case .label: return "Knockout label"
        case .qr: return "QR code"
        case .inscription: return "Back inscription"
        }
    }

    var usesLayoutOffset: Bool {
        switch self {
        case .artwork, .greeting, .label, .qr: return false
        default: return true
        }
    }
}

public struct CanvasOffset: Codable, Equatable {
    public let x: Double
    public let y: Double
    public static let zero = Self(x: 0, y: 0)

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    var isValid: Bool { x.isFinite && y.isFinite && abs(x) <= 792 && abs(y) <= 612 }
}

public struct CanvasObject: Identifiable {
    public let id: CanvasObjectID
    /// Object frame in top-left sheet coordinates.
    public let frame: CGRect
    public let inkBounds: CGRect?
    public let baselines: [Double]

    public init(id: CanvasObjectID, frame: CGRect, inkBounds: CGRect? = nil, baselines: [Double] = []) {
        self.id = id
        self.frame = frame
        self.inkBounds = inkBounds
        self.baselines = baselines
    }

    public var visibleBounds: CGRect { inkBounds ?? frame }
    public var hitBounds: CGRect { id == .label ? frame : visibleBounds }

    func movement(in size: CGSize, on axis: GuideAxis) -> ClosedRange<Double> {
        let total = frame.union(visibleBounds)
        let lower = axis == .vertical ? -total.minX : -total.minY
        let upper = axis == .vertical ? size.width - total.maxX : size.height - total.maxY
        // Existing artwork can already cross a sheet edge. Permit motion back toward the sheet.
        return min(0, lower)...max(0, upper)
    }
}

public struct CanvasSnapLine: Equatable {
    public enum Kind: Equatable { case guide, margin, fold, center, object, baseline }

    public let axis: GuideAxis
    public let position: Double
    public let kind: Kind

    public init(axis: GuideAxis, position: Double, kind: Kind) {
        self.axis = axis
        self.position = position
        self.kind = kind
    }
}

public struct CanvasGap: Equatable {
    public let axis: GuideAxis
    public let start: Double
    public let end: Double
    public let cross: Double
}

public struct CanvasSnapResult {
    public let offset: CanvasOffset
    public let lines: [CanvasSnapLine]
    public let gaps: [CanvasGap]
}

public enum CanvasAlignment {
    private static let screenTolerance = 6.0

    public static func sheetLines(on surface: Surface, foldX: Double?, margin: Double = 24) -> [CanvasSnapLine] {
        let size = surface.size
        let fold = foldX.flatMap { (0...size.width).contains($0) ? $0 : nil }
        let centers: [Double] = fold.map { [$0 / 2, ($0 + Double(size.width)) / 2] } ?? [Double(size.width) / 2]
        var lines: [CanvasSnapLine] = [
            .init(axis: .vertical, position: margin, kind: .margin),
            .init(axis: .vertical, position: size.width - margin, kind: .margin),
            .init(axis: .horizontal, position: margin, kind: .margin),
            .init(axis: .horizontal, position: size.height - margin, kind: .margin),
            .init(axis: .horizontal, position: size.height / 2, kind: .center)
        ]
        if let fold { lines.append(.init(axis: .vertical, position: fold, kind: .fold)) }
        lines.append(contentsOf: centers.map { CanvasSnapLine(axis: .vertical, position: $0, kind: .center) })
        return lines
    }

    public static func targets(on surface: Surface, foldX: Double?, guides: [SheetGuide], margin: Double = 24) -> [CanvasSnapLine] {
        guides.filter { $0.scope.includes(surface) }.map {
            .init(axis: $0.axis, position: $0.position, kind: .guide)
        } + sheetLines(on: surface, foldX: foldX, margin: margin)
    }

    public static func guidePosition(_ proposed: Double, axis: GuideAxis, surface: Surface, scale: Double,
                                     snapping: Bool, targets: [CanvasSnapLine], objects: [CanvasObject]) -> Double {
        let range = 0...axis.limit(on: surface)
        let position = clamp(proposed, to: range)
        guard snapping, scale > 0 else { return position }
        let distances = (targets + objects.flatMap { objectLines($0, axis: axis) })
            .filter { $0.axis == axis && range.contains($0.position) }
            .map(\.position)
        guard let nearest = distances.min(by: { abs($0 - position) < abs($1 - position) }),
              abs(nearest - position) <= screenTolerance / scale else { return position }
        return nearest
    }

    public static func move(_ object: CanvasObject, by proposed: CanvasOffset, on surface: Surface,
                            scale: Double, snapping: Bool, targets: [CanvasSnapLine],
                            objects: [CanvasObject]) -> CanvasSnapResult {
        let boundsX = object.movement(in: surface.size, on: .vertical)
        let boundsY = object.movement(in: surface.size, on: .horizontal)
        let raw = CanvasOffset(x: clamp(proposed.x, to: boundsX), y: clamp(proposed.y, to: boundsY))
        guard snapping, scale > 0 else { return CanvasSnapResult(offset: raw, lines: [], gaps: []) }
        let others = objects.filter { $0.id != object.id }
        let candidateX = nearestMove(axis: .vertical, raw: raw, object: object, others: others,
                                     targets: targets, range: boundsX, tolerance: screenTolerance / scale)
        let candidateY = nearestMove(axis: .horizontal, raw: raw, object: object, others: others,
                                     targets: targets, range: boundsY, tolerance: screenTolerance / scale)
        let offset = CanvasOffset(x: candidateX?.delta ?? raw.x, y: candidateY?.delta ?? raw.y)
        let matches = [candidateX, candidateY].compactMap { $0 }
        return CanvasSnapResult(offset: offset, lines: matches.compactMap(\.line), gaps: matches.flatMap(\.gaps))
    }

    private struct Match {
        let delta: Double
        var line: CanvasSnapLine? = nil
        var gaps: [CanvasGap] = []
    }

    private static func nearestMove(axis: GuideAxis, raw: CanvasOffset, object: CanvasObject, others: [CanvasObject],
                                    targets: [CanvasSnapLine], range: ClosedRange<Double>, tolerance: Double) -> Match? {
        let delta = axis == .vertical ? raw.x : raw.y
        let anchors = objectLines(object, axis: axis)
        let lines = targets.filter { $0.axis == axis } + others.flatMap { objectLines($0, axis: axis) }
        var best: Match?
        func consider(_ match: Match) {
            let distance = abs(match.delta - delta)
            if range.contains(match.delta), distance <= tolerance,
               best.map({ distance < abs($0.delta - delta) }) ?? true {
                best = match
            }
        }
        for line in lines {
            for anchor in anchors {
                if (line.kind == .baseline && anchor.kind != .baseline) ||
                   (anchor.kind == .baseline && line.kind != .baseline && line.kind != .guide) { continue }
                consider(Match(delta: line.position - anchor.position, line: line))
            }
        }
        for match in spacingMatches(axis: axis, raw: raw, object: object, others: others) {
            if let aligned = best, abs(aligned.delta - match.delta) < 0.000001, aligned.gaps.isEmpty {
                best = Match(delta: aligned.delta, line: aligned.line, gaps: match.gaps)
            } else {
                consider(match)
            }
        }
        return best
    }

    private static func objectLines(_ object: CanvasObject, axis: GuideAxis) -> [CanvasSnapLine] {
        let bounds = object.visibleBounds
        let frames = object.id == .label && bounds != object.frame ? [bounds, object.frame] : [bounds]
        let edges = frames.flatMap { rect in
            let interval = span(rect, on: axis)
            return [interval.lowerBound, (interval.lowerBound + interval.upperBound) / 2, interval.upperBound]
        }.map { CanvasSnapLine(axis: axis, position: $0, kind: .object) }
        return edges + (axis == .horizontal ? object.baselines.map {
            CanvasSnapLine(axis: axis, position: $0, kind: .baseline)
        } : [])
    }

    private static func spacingMatches(axis: GuideAxis, raw: CanvasOffset, object: CanvasObject,
                                       others: [CanvasObject]) -> [Match] {
        let range = span(object.visibleBounds, on: axis)
        let proposed = object.visibleBounds.offsetBy(dx: raw.x, dy: raw.y)
        let crossAxis: GuideAxis = axis == .vertical ? .horizontal : .vertical
        let crossRange = span(proposed, on: crossAxis)
        let cross = (crossRange.lowerBound + crossRange.upperBound) / 2
        let neighbors = others.map(\.visibleBounds)
            .filter { span($0, on: crossAxis).contains(cross) }
            .map { span($0, on: axis) }.sorted { $0.lowerBound < $1.lowerBound }
        let length = range.upperBound - range.lowerBound
        let current = span(proposed, on: axis)
        var matches: [Match] = []
        for (first, second) in zip(neighbors, neighbors.dropFirst()) where first.upperBound < second.lowerBound {
            let leading = first.upperBound
            let trailing = second.lowerBound
            let gap = trailing - leading
            func gapLine(_ start: Double, _ end: Double) -> CanvasGap {
                CanvasGap(axis: axis, start: start, end: end, cross: cross)
            }
            if gap > length, current.upperBound > leading, current.lowerBound < trailing {
                let start = leading + (gap - length) / 2
                matches.append(Match(delta: start - range.lowerBound,
                                     gaps: [gapLine(leading, start), gapLine(start + length, trailing)]))
            }
            if current.lowerBound >= second.upperBound {
                let start = second.upperBound + gap
                matches.append(Match(delta: start - range.lowerBound,
                                     gaps: [gapLine(leading, trailing), gapLine(second.upperBound, start)]))
            }
            if current.upperBound <= first.lowerBound {
                let end = first.lowerBound - gap
                matches.append(Match(delta: end - range.upperBound,
                                     gaps: [gapLine(end, first.lowerBound), gapLine(leading, trailing)]))
            }
        }
        return matches
    }

    private static func span(_ rect: CGRect, on axis: GuideAxis) -> ClosedRange<Double> {
        axis == .vertical ? rect.minX...rect.maxX : rect.minY...rect.maxY
    }

    private static func clamp(_ value: Double, to range: ClosedRange<Double>) -> Double {
        min(range.upperBound, max(range.lowerBound, value))
    }
}
