import SwiftUI

/// How bright the Apple logo on the lid is, on the Keep Awake page and in Noctal's settings. Nothing on a Mac whose
/// logo has no light. Wattwind has the same two controls.
public struct LogoSection<Footer: View>: View {
    @ObservedObject private var logo = Kept.logo
    /// Where the slider is until it is let go.
    @State private var dragged: Double?
    @State private var isDragging = false
    private let footer: Footer

    public init(@ViewBuilder footer: () -> Footer) { self.footer = footer() }

    public var body: some View {
        if let percent = logo.percent {
            let shown = dragged ?? Double(percent)
            Section {
                LabeledContent("Brightness") {
                    HStack {
                        Slider(value: Binding(get: { shown }, set: { new in
                            dragged = new
                            // The arrow keys and VoiceOver change it without a drag.
                            if !isDragging { keep() }
                        }), in: 0...100) { editing in
                            isDragging = editing
                            if !editing { keep() }
                        }
                        .labelsHidden()
                        .accessibilityLabel("Apple logo brightness")
                        .accessibilityValue(words(shown))
                        Text(words(shown)).monospacedDigit().frame(width: 42, alignment: .trailing)
                    }
                }
                Toggle("Follow the screen and the room", isOn: Binding(get: { logo.isAutomatic }, set: { follows in
                    Task { if follows { await logo.followScreen() } else { await logo.set(percent) } }
                }))
                if let actual = logo.heldBackAt { Text("It is at \(actual)% now. macOS goes the rest of the way when the light in the room changes or the screen wakes up.").font(.caption).foregroundStyle(.secondary) }
                if let problem = logo.problem { Text(problem).font(.caption).foregroundStyle(.red) }
            } header: {
                Text("Apple logo on the lid")
            } footer: {
                footer
            }
            // It may change in Wattwind, or with the room, while this is open.
            .task {
                while !Task.isCancelled {
                    await logo.refresh()
                    try? await Task.sleep(for: .seconds(2))
                }
            }
        }
    }

    private func words(_ percent: Double) -> String { percent.rounded() == 0 ? "Off" : "\(Int(percent.rounded()))%" }
    private func keep() {
        guard let new = dragged else { return }
        Task {
            await logo.set(Int(new.rounded()))
            if !isDragging { dragged = nil }
        }
    }
}
