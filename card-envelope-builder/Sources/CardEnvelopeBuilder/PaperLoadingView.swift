import BuilderCore
import SwiftUI

struct PaperLoadingView: View {
    let guide: PaperLoadingGuide
    var title = "Load paper"

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var playback = 0
    @State private var offset: CGFloat = 0
    @State private var turn: Double = 0
    @State private var envelopeTurn: Double = 0
    @State private var showingEnvelopeStart = false
    @State private var showingInterior = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(WorkspaceType.label).accessibilityAddTraits(.isHeader)
                Spacer()
                if !reduceMotion {
                    Button { playback += 1 } label: {
                        Label("Play animation", systemImage: "play")
                    }
                    .help("Show how to turn and load the sheet")
                }
            }
            diagram.accessibilityHidden(true)
            Text(guide.faceLabel).font(WorkspaceType.label)
            ForEach(guide.instructions, id: \.self) { instruction in
                Text(instruction).font(WorkspaceType.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Text("\(guide.mediaLabel) · Thick Paper \(guide.thickPaper ? "On" : "Off")")
                .font(WorkspaceType.secondary)
                .foregroundStyle(WorkspaceColor.muted)
                .fixedSize(horizontal: false, vertical: true)
            if guide.thickPaper {
                Text("Check Thick Paper on the Epson after a restart.")
                    .font(WorkspaceType.secondary).foregroundStyle(WorkspaceColor.muted)
            }
        }
        .task(id: playback) { await play() }
        .onChange(of: reduceMotion) { enabled in
            if enabled {
                playback = 0
                reset()
            }
        }
    }

    private var diagram: some View {
        HStack(spacing: 16) {
            VStack(spacing: 4) {
                Capsule().fill(WorkspaceColor.muted).frame(width: 93, height: 3)
                sheet
                    .rotationEffect(.degrees(envelopeTurn))
                    .rotation3DEffect(.degrees(turn), axis: (x: 1, y: 0, z: 0), perspective: 0.28)
                    .offset(y: offset)
            }
            .frame(width: 94)
            VStack(alignment: .leading, spacing: 4) {
                Text(guide.sourceName).font(WorkspaceType.label)
                if showingInterior {
                    Text("Top of design on your right").font(WorkspaceType.secondary)
                    Text("Track the bottom edge").font(WorkspaceType.secondary)
                } else if showingEnvelopeStart {
                    Label("Track the left short edge", systemImage: "arrow.left").font(WorkspaceType.secondary)
                } else {
                    Label("Feed this edge first", systemImage: "arrow.up").font(WorkspaceType.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(height: 112)
        .background(WorkspaceColor.canvas, in: RoundedRectangle(cornerRadius: 6))
    }

    private var sheet: some View {
        let envelope = guide.layout == .envelopeFront || guide.layout == .envelopeBack
        return RoundedRectangle(cornerRadius: 3)
            .fill(WorkspaceColor.input)
            .overlay { RoundedRectangle(cornerRadius: 3).strokeBorder(WorkspaceColor.muted) }
            .overlay {
                if envelope {
                    if guide.faceDown || guide.layout == .envelopeBack {
                        flap(hingeOnLeft: guide.faceDown).stroke(WorkspaceColor.muted, lineWidth: 1.2)
                    } else {
                        lines.frame(width: 26).rotationEffect(.degrees(90))
                        Rectangle().fill(WorkspaceColor.muted)
                            .frame(width: 1, height: 47).padding(.trailing, 5)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                } else if showingInterior {
                    lines.frame(width: 31).rotationEffect(.degrees(90))
                    Rectangle().fill(WorkspaceColor.muted)
                        .frame(width: 2, height: 33).padding(.trailing, 5)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .overlay(alignment: showingInterior ? .bottom : .top) {
                Capsule().fill(WorkspaceColor.focus).frame(height: 4).padding(.horizontal, 1)
            }
            .frame(width: envelope ? 48 : 55, height: envelope ? 72 : 70)
    }

    private var lines: some View {
        VStack(alignment: .leading, spacing: 3) {
            Capsule().fill(WorkspaceColor.muted).frame(height: 2)
            Capsule().fill(WorkspaceColor.muted).frame(width: 18, height: 2)
        }
    }

    private func flap(hingeOnLeft: Bool) -> Path {
        Path { path in
            let hinge: CGFloat = hingeOnLeft ? 4 : 44
            let tip: CGFloat = hingeOnLeft ? 29 : 19
            path.move(to: CGPoint(x: hinge, y: 5))
            path.addLine(to: CGPoint(x: tip, y: 36))
            path.addLine(to: CGPoint(x: hinge, y: 67))
            path.closeSubpath()
        }
    }

    @MainActor private func play() async {
        guard playback > 0, !reduceMotion else { return }
        reset()
        offset = 16
        showingInterior = guide.layout == .cardReload
        do {
            if guide.turnsEnvelopeBeforeLoading {
                // The portrait diagram has its hinge on the right and leading edge at the top.
                // Rotate it back to the landscape starting position, then show the clockwise turn.
                envelopeTurn = -90
                showingEnvelopeStart = true
                try await Task.sleep(nanoseconds: 650_000_000)
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 0.45)) { envelopeTurn = 0 }
                try await Task.sleep(nanoseconds: 450_000_000)
                guard !reduceMotion else { return }
                showingEnvelopeStart = false
            } else if showingInterior {
                try await Task.sleep(nanoseconds: 750_000_000)
                guard !reduceMotion else { return }
                withAnimation(.easeIn(duration: 0.28)) { turn = 90 }
                try await Task.sleep(nanoseconds: 280_000_000)
                guard !reduceMotion else { return }
                showingInterior = false
                turn = -90
                withAnimation(.easeOut(duration: 0.28)) { turn = 0 }
            }
            try await Task.sleep(nanoseconds: 380_000_000)
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.65)) { offset = 0 }
        } catch { return }
    }

    private func reset() {
        offset = 0
        turn = 0
        envelopeTurn = 0
        showingEnvelopeStart = false
        showingInterior = false
    }
}
