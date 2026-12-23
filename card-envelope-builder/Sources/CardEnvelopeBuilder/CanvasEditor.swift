import BuilderCore
import SwiftUI

struct CanvasEditor: View {
    @Binding var design: Design
    let surface: Surface
    let previewText: String

    @Environment(\.undoManager) private var undoManager
    @State private var showRulers = true
    @State private var showGuides = true
    @State private var snapping = true
    @State private var unit = RulerUnit.inches
    @State private var zoom = CanvasZoom.fit
    @State private var showingGuides = false
    @State private var showingMove = false
    @State private var interaction: Interaction?
    @GestureState private var dragging = false

    private static let rulerWidth = 44.0
    private static let rulerHeight = 26.0
    private static let paperSpace = "Canvas sheet"

    private enum CanvasZoom: Int, CaseIterable, Identifiable {
        case fit = 0, half = 50, threeQuarters = 75, actual = 100, enlarged = 150, double = 200
        var id: Self { self }
        var title: String { self == .fit ? "Fit" : "\(rawValue)%" }
    }

    private enum DragTarget {
        case guide(SheetGuide, isNew: Bool)
        case object(CanvasObject)
    }

    private struct Interaction {
        let target: DragTarget
        let objects: [CanvasObject]
        var guidePosition: Double?
        var movement: CanvasSnapResult?
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Menu {
                    Toggle("Show rulers", isOn: $showRulers)
                    Toggle("Show guides", isOn: $showGuides)
                    Toggle("Snap to alignment", isOn: $snapping)
                    Picker("Ruler units", selection: $unit) {
                        ForEach(RulerUnit.allCases) { Text($0.title).tag($0) }
                    }
                    Divider()
                    Button("Manage Guides…") { showingGuides = true }
                    Button("Move Artwork…") { showingMove = true }
                } label: {
                    Label("Canvas", systemImage: "ruler")
                }
                TemplateControls(design: design)
                Spacer()
                Picker("Zoom", selection: $zoom) {
                    ForEach(CanvasZoom.allCases) { Text($0.title).tag($0) }
                }
                .fixedSize()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)

            GeometryReader { geometry in
                let left = showRulers ? Self.rulerWidth : 0
                let top = showRulers ? Self.rulerHeight : 0
                let availableWidth = geometry.size.width - left - 40
                let panelLabelHeight = design.foldPosition(on: surface) == nil ? 0.0 : 22.0
                let availableHeight = geometry.size.height - top - 40 - panelLabelHeight
                let fit = max(0.1, min(availableWidth / surface.size.width, availableHeight / surface.size.height))
                let scale = zoom == .fit ? fit : Double(zoom.rawValue) / 100

                ScrollView([.horizontal, .vertical]) {
                    VStack(spacing: 4) {
                        if let fold = design.foldPosition(on: surface), (0...surface.size.width).contains(fold) {
                            panelLabels(fold: fold, scale: scale)
                                .padding(.leading, left)
                        }
                        sheetAndRulers(scale: scale, left: left, top: top)
                    }
                    .padding(20)
                    .frame(minWidth: geometry.size.width, minHeight: geometry.size.height)
                }
            }
        }
        .onChange(of: surface) { _ in interaction = nil }
        .onChange(of: zoom) { _ in interaction = nil }
        .onChange(of: dragging) { active in
            if !active { interaction = nil }
        }
        .sheet(isPresented: $showingGuides) {
            GuideInspector(design: $design, surface: surface, unit: unit) { guides, action in
                changeGuides(guides, action: action)
            }
        }
        .sheet(isPresented: $showingMove) {
            CanvasMoveInspector(objects: Artwork.canvasObjects(design, on: surface), surface: surface, unit: unit) {
                moveObject($0, by: $1)
            }
        }
    }

    private func panelLabels(fold: Double, scale: Double) -> some View {
        HStack(spacing: 0) {
            Text(surface == .outside ? "Back panel" : "Inside left")
                .frame(width: fold * scale)
            Text(surface == .outside ? "Front panel" : "Inside right")
                .frame(width: (surface.size.width - fold) * scale)
        }
        .lineLimit(1)
        .font(WorkspaceType.caption)
        .foregroundStyle(WorkspaceColor.muted)
        .frame(height: 18)
        .accessibilityHidden(true)
    }

    private func sheetAndRulers(scale: Double, left: Double, top: Double) -> some View {
        let width = surface.size.width * scale
        let height = surface.size.height * scale
        return VStack(spacing: 0) {
            if showRulers {
                HStack(spacing: 0) {
                    Text(unit.symbol)
                        .font(.caption2.weight(.medium))
                        .frame(width: left, height: top)
                        .background(WorkspaceColor.panel)
                        .accessibilityHidden(true)
                    CanvasRuler(horizontal: true, unit: unit, scale: scale)
                        .frame(width: width, height: top)
                        .gesture(drag(scale: scale, origin: CGPoint(x: left, y: top), ruler: .horizontal))
                }
            }
            HStack(spacing: 0) {
                if showRulers {
                    CanvasRuler(horizontal: false, unit: unit, scale: scale)
                        .frame(width: left, height: height)
                        .gesture(drag(scale: scale, origin: CGPoint(x: left, y: top), ruler: .vertical))
                }
                paper(scale: scale)
                    .frame(width: width, height: height)
                    .contentShape(Rectangle())
                    .gesture(drag(scale: scale, origin: CGPoint(x: left, y: top)))
            }
        }
        .coordinateSpace(name: Self.paperSpace)
    }

    private func paper(scale: Double) -> some View {
        let preview = previewDesign
        let currentSurface = surface
        return Canvas { context, canvasSize in
            context.withCGContext { cg in
                cg.translateBy(x: 0, y: canvasSize.height)
                cg.scaleBy(x: scale, y: -scale)
                Artwork.draw(preview, on: currentSurface, in: cg, guides: false)
            }
        }
        .background(.white)
        .overlay { Rectangle().strokeBorder(WorkspaceColor.separator).allowsHitTesting(false) }
        .overlay {
            CanvasMarks(scale: scale, showGuides: showGuides,
                        sheetLines: CanvasAlignment.sheetLines(on: surface, foldX: design.foldPosition(on: surface),
                                                              margin: design.guideMargin(on: surface)),
                        guides: displayedGuides, movingGuide: activeGuide, movement: interaction?.movement)
                .clipped()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Live preview of \(surface.title.lowercased())")
        .accessibilityValue(previewText)
        .accessibilityAction(named: Text("Manage Guides")) { showingGuides = true }
        .accessibilityAction(named: Text("Move Artwork")) { showingMove = true }
    }

    private var previewDesign: Design {
        guard let interaction, case .object(let object) = interaction.target,
              let movement = interaction.movement else { return design }
        var preview = design
        preview.move(object.id, on: surface, by: movement.offset)
        return preview
    }

    private var displayedGuides: [SheetGuide] {
        let visible = design.guides(on: surface)
        guard let activeGuide else { return visible }
        return visible.filter { $0.id != activeGuide.id }
    }

    private var activeGuide: SheetGuide? {
        guard let interaction, case .guide(var guide, _) = interaction.target,
              let position = interaction.guidePosition else { return nil }
        guide.position = position
        return guide
    }

    private func drag(scale: Double, origin: CGPoint, ruler: GuideAxis? = nil) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .named(Self.paperSpace))
            .updating($dragging) { _, active, _ in active = true }
            .onChanged { value in
                let start = sheetPoint(value.startLocation, origin: origin, scale: scale)
                let point = sheetPoint(value.location, origin: origin, scale: scale)
                guard var current = interaction ?? startInteraction(at: start, ruler: ruler, scale: scale) else { return }
                update(&current, at: point, translation: value.translation, scale: scale)
                interaction = current
            }
            .onEnded { value in
                guard var current = interaction else { return }
                defer { interaction = nil }
                let point = sheetPoint(value.location, origin: origin, scale: scale)
                update(&current, at: point, translation: value.translation, scale: scale)
                switch current.target {
                case .guide(let guide, let isNew):
                    guard !isNew || CGRect(origin: .zero, size: surface.size).contains(point),
                          let position = current.guidePosition else { return }
                    var guides = design.guides
                    if isNew, guides.count < SheetGuide.maximumCount {
                        guides.append(SheetGuide(id: guide.id, axis: guide.axis, position: position, scope: guide.scope))
                        changeGuides(guides, action: "Add Guide")
                        showGuides = true
                    } else if let index = guides.firstIndex(where: { $0.id == guide.id && !$0.isLocked }) {
                        guides[index].position = position
                        changeGuides(guides, action: "Move Guide")
                    }
                case .object(let object):
                    if let movement = current.movement { moveObject(object.id, by: movement.offset) }
                }
            }
    }

    private func sheetPoint(_ point: CGPoint, origin: CGPoint, scale: Double) -> CGPoint {
        CGPoint(x: (point.x - origin.x) / scale, y: (point.y - origin.y) / scale)
    }

    private func startInteraction(at point: CGPoint, ruler: GuideAxis?, scale: Double) -> Interaction? {
        let objects = Artwork.canvasObjects(design, on: surface)
        let target: DragTarget
        if let ruler {
            guard design.guides.count < SheetGuide.maximumCount else { return nil }
            target = .guide(SheetGuide(axis: ruler, position: ruler.coordinate(of: point), scope: GuideScope(surface)),
                            isNew: true)
        } else if showGuides, let guide = design.guides(on: surface).filter({ !$0.isLocked }).min(by: {
            abs($0.axis.coordinate(of: point) - $0.position) < abs($1.axis.coordinate(of: point) - $1.position)
        }), abs(guide.axis.coordinate(of: point) - guide.position) <= 4 / scale {
            target = .guide(guide, isNew: false)
        } else if let object = objects.reversed().first(where: {
            $0.hitBounds.insetBy(dx: -3 / scale, dy: -3 / scale).contains(point)
        }) {
            target = .object(object)
        } else {
            return nil
        }
        return Interaction(target: target, objects: objects)
    }

    private func update(_ current: inout Interaction, at point: CGPoint, translation: CGSize, scale: Double) {
        // Hidden guides remain alignment targets while snapping is enabled.
        var guides = design.guides(on: surface)
        if case .guide(let guide, _) = current.target { guides.removeAll { $0.id == guide.id } }
        let targets = CanvasAlignment.targets(on: surface, foldX: design.foldPosition(on: surface), guides: guides,
                                              margin: design.guideMargin(on: surface))
        let offset = CanvasOffset(x: translation.width / scale, y: translation.height / scale)
        switch current.target {
        case .guide(let guide, let isNew):
            let proposed = isNew ? guide.axis.coordinate(of: point)
                : guide.position + guide.axis.coordinate(of: CGPoint(x: offset.x, y: offset.y))
            current.guidePosition = CanvasAlignment.guidePosition(proposed, axis: guide.axis, surface: surface,
                                                                  scale: scale, snapping: snapping, targets: targets,
                                                                  objects: current.objects)
        case .object(let object):
            current.movement = CanvasAlignment.move(object, by: offset, on: surface, scale: scale, snapping: snapping,
                                                    targets: targets, objects: current.objects)
        }
    }

    private func changeGuides(_ guides: [SheetGuide], action: String) {
        guard guides != design.guides else { return }
        // One FileDocument binding write gives the document undo manager one action per edit.
        design.guides = guides
        undoManager?.setActionName(action)
    }

    private func moveObject(_ object: CanvasObjectID, by offset: CanvasOffset) {
        guard offset != .zero else { return }
        design.move(object, on: surface, by: offset)
        undoManager?.setActionName("Move \(object.title)")
    }
}
