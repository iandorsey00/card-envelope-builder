import BuilderCore
import SwiftUI

struct GuideInspector: View {
    @Binding var design: Design
    let surface: Surface
    let unit: RulerUnit
    let commit: ([SheetGuide], String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selectedID: UUID?
    @State private var position = ""
    @State private var scope = GuideScope.outside
    @State private var error: String?

    private var selected: SheetGuide? { design.guides.first { $0.id == selectedID } }
    private var format: FloatingPointFormatStyle<Double> { .number.precision(.fractionLength(0...6)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Guides for \(surface.title.lowercased())").font(.title2)
            HStack {
                Button("Add Horizontal Guide") { add(.horizontal) }
                Button("Add Vertical Guide") { add(.vertical) }
            }
            .disabled(design.guides.count >= SheetGuide.maximumCount)

            List(selection: $selectedID) {
                ForEach(design.guides(on: surface)) { guide in
                    HStack {
                        Text(guide.axis.title)
                        Spacer()
                        Text("\(unit.value(fromPoints: guide.position).formatted(format)) \(unit.symbol)")
                            .monospacedDigit()
                        if guide.isLocked {
                            Image(systemName: "lock").accessibilityLabel("Locked")
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .tag(guide.id)
                }
            }
            .accessibilityLabel("Sheet guides")
            .frame(height: 160)

            if let guide = selected {
                guideFields(guide)
            }
            if let error {
                Text(error).foregroundStyle(WorkspaceColor.warning)
            }
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 460)
        .onAppear { selectedID = design.guides(on: surface).first?.id }
        .onChange(of: selected) { guide in
            position = guide.map { unit.value(fromPoints: $0.position).formatted(format) } ?? ""
            scope = guide?.scope ?? GuideScope(surface)
            error = nil
        }
    }

    private func guideFields(_ guide: SheetGuide) -> some View {
        let distance = guide.axis == .horizontal ? "From top" : "From left"
        return VStack(alignment: .leading, spacing: 12) {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                GridRow {
                    Text("\(distance) (\(unit.symbol))")
                    TextField("\(distance) (\(unit.symbol))", text: $position)
                        .labelsHidden()
                        .onSubmit { apply(guide) }
                }
                GridRow {
                    Text("Applies to")
                    Picker("Applies to", selection: $scope) {
                        ForEach(surface.isEnvelope ? [GuideScope.bothEnvelopeSides, .envelope, .envelopeBack] : [.bothCardSides, .outside, .inside]) {
                            Text($0.title).tag($0)
                        }
                    }
                    .labelsHidden()
                }
            }
            .disabled(guide.isLocked)
            HStack {
                Button("Apply Changes") { apply(guide) }.disabled(guide.isLocked)
                Button(guide.isLocked ? "Unlock Guide" : "Lock Guide") {
                    var updated = guide
                    updated.isLocked.toggle()
                    replace(updated, action: updated.isLocked ? "Lock Guide" : "Unlock Guide")
                }
                Spacer()
                Button("Delete Guide", role: .destructive) {
                    let remaining = design.guides.filter { $0.id != guide.id }
                    selectedID = remaining.first { $0.scope.includes(surface) }?.id
                    commit(remaining, "Delete Guide")
                }
                .disabled(guide.isLocked)
            }
        }
    }

    private func add(_ axis: GuideAxis) {
        guard design.guides.count < SheetGuide.maximumCount else { return }
        let guide = SheetGuide(axis: axis, position: axis.limit(on: surface) / 2, scope: GuideScope(surface))
        commit(design.guides + [guide], "Add Guide")
        selectedID = guide.id
    }

    private func apply(_ guide: SheetGuide) {
        guard !guide.isLocked else { return }
        let upper = guide.axis.limit(on: surface)
        let shownPosition = unit.value(fromPoints: guide.position).formatted(format)
        let value = position == shownPosition ? guide.position
            : (try? format.parseStrategy.parse(position)).map { unit.points(from: $0) }
        guard let value, value.isFinite, value >= 0, value <= upper + 0.00001 else {
            let maximum = unit.value(fromPoints: upper).formatted(format)
            error = "Enter a position from 0 to \(maximum) \(unit.symbol)."
            return
        }
        var updated = guide
        updated.position = min(upper, value)
        updated.scope = scope
        replace(updated, action: "Edit Guide")
        if !scope.includes(surface) {
            selectedID = design.guides(on: surface).first?.id
        }
        error = nil
    }

    private func replace(_ guide: SheetGuide, action: String) {
        commit(design.guides.map { $0.id == guide.id ? guide : $0 }, action)
    }
}

struct CanvasMoveInspector: View {
    let objects: [CanvasObject]
    let surface: Surface
    let unit: RulerUnit
    let move: (CanvasObjectID, CanvasOffset) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selection: CanvasObjectID?
    @State private var left = ""
    @State private var verticalPosition = ""
    @State private var useBaseline = false
    @State private var error: String?

    private var selected: CanvasObject? { objects.first { $0.id == selection } }
    private var format: FloatingPointFormatStyle<Double> { .number.precision(.fractionLength(0...6)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Move Artwork").font(.title2)
            if objects.isEmpty {
                Text("Add artwork or text to this sheet first.")
            } else {
                Picker("Object", selection: $selection) {
                    ForEach(objects) { Text($0.id.title).tag(Optional($0.id)) }
                }
                TextField("Visible left (\(unit.symbol))", text: $left)
                if selected?.baselines.first != nil {
                    Picker("Vertical reference", selection: $useBaseline) {
                        Text("Visible top").tag(false)
                        Text("First baseline").tag(true)
                    }
                }
                TextField(useBaseline ? "First baseline (\(unit.symbol))" : "Visible top (\(unit.symbol))",
                          text: $verticalPosition)
                if let error { Text(error).foregroundStyle(WorkspaceColor.warning) }
            }
            HStack {
                Spacer()
                Button(objects.isEmpty ? "Done" : "Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                if let selected {
                    Button("Move") { apply(selected) }.keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(22)
        .frame(width: 360)
        .onAppear { selection = objects.first?.id }
        .onChange(of: selection) { _ in
            if let selected {
                left = formatted(selected.visibleBounds.minX)
                if selected.baselines.isEmpty { useBaseline = false }
                verticalPosition = formatted(verticalReference(selected))
            }
            error = nil
        }
        .onChange(of: useBaseline) { _ in
            if let selected { verticalPosition = formatted(verticalReference(selected)) }
        }
    }

    private func verticalReference(_ object: CanvasObject) -> Double {
        useBaseline ? object.baselines.first ?? object.visibleBounds.minY : object.visibleBounds.minY
    }

    private func formatted(_ points: Double) -> String {
        unit.value(fromPoints: points).formatted(format)
    }

    private func apply(_ object: CanvasObject) {
        let bounds = object.visibleBounds
        let x = left == formatted(bounds.minX) ? bounds.minX : parse(left)
        let reference = verticalReference(object)
        let y = verticalPosition == formatted(reference) ? reference : parse(verticalPosition)
        guard let x, let y, x.isFinite, y.isFinite else {
            error = "Enter a number for each position."
            return
        }
        let requested = CanvasOffset(x: x - bounds.minX, y: y - reference)
        let result = CanvasAlignment.move(object, by: requested, on: surface, scale: 1,
                                          snapping: false, targets: [], objects: [])
        guard abs(requested.x - result.offset.x) < 0.00001, abs(requested.y - result.offset.y) < 0.00001 else {
            error = "Enter a position that keeps the object within the sheet."
            return
        }
        move(object.id, result.offset)
        dismiss()
    }

    private func parse(_ text: String) -> Double? {
        (try? format.parseStrategy.parse(text)).map { unit.points(from: $0) }
    }
}
