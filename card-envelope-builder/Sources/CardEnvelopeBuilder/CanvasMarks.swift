import BuilderCore
import SwiftUI

struct CanvasRuler: View {
    let horizontal: Bool
    let unit: RulerUnit
    let scale: Double

    var body: some View {
        Canvas { context, size in
            let length = horizontal ? size.width : size.height
            let thickness = horizontal ? size.height : size.width
            let major = unit.majorStep(at: scale)
            let divisions = unit == .inches ? 4 : 5
            let step = unit.points(from: major) * scale / Double(divisions)
            var ticks = Path()
            for index in 0...Int(length / step) {
                let position = Double(index) * step
                let majorTick = index.isMultiple(of: divisions)
                let tick = majorTick ? 8.0 : 4.0
                ticks.move(to: horizontal ? CGPoint(x: position, y: thickness) : CGPoint(x: thickness, y: position))
                ticks.addLine(to: horizontal ? CGPoint(x: position, y: thickness - tick)
                    : CGPoint(x: thickness - tick, y: position))
                if majorTick {
                    let label = (Double(index / divisions) * major).formatted(.number.precision(.fractionLength(0...2)))
                    let text = Text(label).font(.system(size: 9, design: .monospaced)).foregroundColor(WorkspaceColor.ink)
                    let labelPoint = horizontal ? CGPoint(x: position + 3, y: 8)
                        : CGPoint(x: thickness - 11, y: position + 2)
                    context.draw(text, at: labelPoint, anchor: horizontal ? .leading : .topTrailing)
                }
            }
            ticks.move(to: horizontal ? CGPoint(x: 0, y: thickness - 0.5) : CGPoint(x: thickness - 0.5, y: 0))
            ticks.addLine(to: horizontal ? CGPoint(x: length, y: thickness - 0.5)
                : CGPoint(x: thickness - 0.5, y: length))
            context.stroke(ticks, with: .color(WorkspaceColor.muted), lineWidth: 1)
        }
        .background(WorkspaceColor.panel)
        .contentShape(Rectangle())
        .accessibilityHidden(true)
    }
}

struct CanvasMarks: View {
    let scale: Double
    let showGuides: Bool
    let sheetLines: [CanvasSnapLine]
    let guides: [SheetGuide]
    let movingGuide: SheetGuide?
    let movement: CanvasSnapResult?

    // The paper is white in either appearance. Use the same high-contrast strokes on it.
    private let sheetInk = Color(red: 0.27, green: 0.35, blue: 0.32)
    private let guideInk = Color(red: 0.05, green: 0.32, blue: 0.70)
    private let snapInk = Color(red: 0.57, green: 0.12, blue: 0.30)

    var body: some View {
        Canvas { context, size in
            if showGuides {
                for line in sheetLines where line.kind == .fold || line.kind == .margin {
                    stroke(path(line.axis, line.position, size), in: context, color: sheetInk,
                           style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                }
                for guide in guides {
                    let style = StrokeStyle(lineWidth: 1.25, dash: guide.isLocked ? [5, 3] : [])
                    stroke(path(guide.axis, guide.position, size), in: context, color: guideInk, style: style)
                }
            }
            if let movingGuide {
                stroke(path(movingGuide.axis, movingGuide.position, size), in: context, color: guideInk,
                       style: StrokeStyle(lineWidth: 2))
            }
            if let movement {
                for line in movement.lines {
                    let style = StrokeStyle(lineWidth: 1.5, dash: line.kind == .baseline ? [2, 3] : [7, 3])
                    stroke(path(line.axis, line.position, size), in: context, color: snapInk, style: style)
                }
                for gap in movement.gaps {
                    stroke(gapPath(gap), in: context, color: snapInk, style: StrokeStyle(lineWidth: 1.5))
                }
            }
        }
    }

    private func stroke(_ path: Path, in context: GraphicsContext, color: Color, style: StrokeStyle) {
        var outline = style
        outline.lineWidth += 1.5
        context.stroke(path, with: .color(.white.opacity(0.85)), style: outline)
        context.stroke(path, with: .color(color), style: style)
    }

    private func path(_ axis: GuideAxis, _ position: Double, _ size: CGSize) -> Path {
        let limit = axis == .vertical ? size.width : size.height
        let position = min(limit - 0.75, max(0.75, position * scale))
        return Path { path in
            path.move(to: axis == .vertical ? CGPoint(x: position, y: 0) : CGPoint(x: 0, y: position))
            path.addLine(to: axis == .vertical ? CGPoint(x: position, y: size.height) : CGPoint(x: size.width, y: position))
        }
    }

    private func gapPath(_ gap: CanvasGap) -> Path {
        func point(_ along: Double, _ cross: Double) -> CGPoint {
            gap.axis == .vertical ? CGPoint(x: along, y: cross) : CGPoint(x: cross, y: along)
        }
        let start = gap.start * scale
        let end = gap.end * scale
        let cross = gap.cross * scale
        return Path { path in
            path.move(to: point(start, cross))
            path.addLine(to: point(end, cross))
            for endpoint in [start, end] {
                path.move(to: point(endpoint, cross - 4))
                path.addLine(to: point(endpoint, cross + 4))
            }
        }
    }
}
