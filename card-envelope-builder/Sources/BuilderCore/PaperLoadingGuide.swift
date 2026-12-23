import ET8550Printing

public struct PaperLoadingGuide: Equatable {
    public enum Layout: Equatable {
        case card, cardReload, envelopeFront, envelopeBack
    }

    public let layout: Layout
    public let feed: Feed
    public let mediaLabel: String
    public let thickPaper: Bool

    init(surface: Surface, profile: PrintProfile, reloadAfterInterior: Bool) throws {
        if reloadAfterInterior && (surface != .outside || profile.feed != .rear) {
            throw BuilderError("Use the rear top feeder when reloading a printed card interior.")
        }
        let layout: Layout
        if surface.isEnvelope {
            layout = surface == .envelopeBack ? .envelopeBack : .envelopeFront
        } else {
            layout = reloadAfterInterior ? .cardReload : .card
        }
        let mediaLabel: String
        switch profile.mediaType {
        case "envelope": mediaLabel = "6 × 9 / Envelope"
        case "com.epson-thickpaper1": mediaLabel = "Letter / Card Stock 1"
        default: mediaLabel = "Letter / Plain Paper"
        }
        self.init(layout: layout, feed: profile.feed, mediaLabel: mediaLabel, thickPaper: profile.thickPaper)
    }

    private init(layout: Layout, feed: Feed, mediaLabel: String, thickPaper: Bool) {
        self.layout = layout
        self.feed = feed
        self.mediaLabel = mediaLabel
        self.thickPaper = thickPaper
    }

    public static let envelopeBack = Self(layout: .envelopeBack, feed: .rear,
                                         mediaLabel: "6 × 9 / Envelope", thickPaper: true)

    public var artworkRotation: Int { layout == .cardReload ? 270 : 90 }
    public var faceDown: Bool { feed == .cassette2 }

    public var turnsEnvelopeBeforeLoading: Bool {
        feed == .rear && (layout == .envelopeFront || layout == .envelopeBack)
    }

    public var sourceName: String {
        switch feed {
        case .rear: return "Rear top feeder"
        case .manual: return "Manual rear slot"
        case .cassette2: return "Cassette 2 · lower front"
        }
    }

    public var faceLabel: String {
        switch layout {
        case .card: return "Printable side up"
        case .cardReload: return "Blank exterior up"
        case .envelopeFront: return faceDown ? "Address side down" : "Address side up"
        case .envelopeBack: return "Flap side up"
        }
    }

    public var instructions: [String] {
        switch layout {
        case .card:
            if feed == .manual {
                return ["When the Epson asks for paper, place one sheet in the manual rear slot, printable side up, short edge first."]
            }
            return ["Load one sheet printable side up, short edge first. Set the guides so they just touch the sheet."]
        case .cardReload:
            return ["Let the interior dry. Turn the sheet clockwise from landscape to portrait, with the top of the printed design on your right.",
                    "Flip it end over end. Load it blank side up, with the short edge that was at the bottom going in first."]
        case .envelopeFront where faceDown:
            return ["Place one flat envelope address side down, flap hinge left. Fit it under the guides without bending it."]
        case .envelopeFront, .envelopeBack:
            return ["Close the flap. With the flap hinge along the far edge in landscape, turn the envelope clockwise so the left short edge feeds first.",
                    "Load it \(faceLabel.lowercased()). Set the guides so they just touch the edges."]
        }
    }
}
