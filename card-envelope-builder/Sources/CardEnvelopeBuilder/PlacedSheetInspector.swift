import BuilderCore
import SwiftUI

struct PlacedSheetInspector: View {
    @Binding var sheet: PlacedCardSheet
    @Binding var foldX: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if let greeting = Binding($sheet.greeting) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Greeting").font(WorkspaceType.label)
                    TextField("Greeting", text: greeting.text).textFieldStyle(.roundedBorder)
                    Text("Helvetica Now Display Bold").font(WorkspaceType.secondary).foregroundStyle(WorkspaceColor.muted)
                }
                DisclosureGroup("Greeting position and type") {
                    number("Center X (pt)", greeting.centerX)
                    number("Visible top (pt)", greeting.inkTop)
                    number("Type size (pt)", greeting.size)
                    number("Tracking (pt)", greeting.tracking)
                }
            }
            if let label = Binding($sheet.label) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Knockout label").font(WorkspaceType.label)
                    TextField("Knockout label", text: label.text).textFieldStyle(.roundedBorder)
                }
                DisclosureGroup("Label position and size") {
                    frame(label.frame)
                    number("Corner radius (pt)", label.radius)
                    number("Baseline (pt)", label.baseline)
                    number("Type size (pt)", label.size)
                }
            }
            DisclosureGroup("Horse artwork placement") { frame($sheet.artwork.frame) }
            if let qr = Binding($sheet.qr) {
                DisclosureGroup("QR position and size") {
                    number("Left (pt)", qr.frame.x)
                    number("Top (pt)", qr.frame.top)
                    number("Side (pt)", Binding(get: { qr.frame.width.wrappedValue }, set: { value in
                        qr.frame.width.wrappedValue = value
                        qr.frame.height.wrappedValue = value
                    }))
                    if let url = qr.wrappedValue.sourceURL {
                        Text(url).font(WorkspaceType.secondary).textSelection(.enabled)
                    }
                }
            }
            DisclosureGroup("Fold guide") { number("Fold X (pt)", $foldX) }
        }
        .font(WorkspaceType.body)
    }

    private func frame(_ rect: Binding<SheetRect>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            number("Left (pt)", rect.x)
            number("Top (pt)", rect.top)
            number("Width (pt)", rect.width)
            number("Height (pt)", rect.height)
        }
        .padding(.top, 6)
    }

    private func number(_ title: String, _ value: Binding<Double>) -> some View {
        HStack {
            Text(title)
            Spacer()
            TextField(title, value: value, format: .number.precision(.fractionLength(0...5)))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .frame(width: 92)
        }
        .font(WorkspaceType.secondary)
    }
}
