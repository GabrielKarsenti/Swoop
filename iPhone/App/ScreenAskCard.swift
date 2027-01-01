import SwiftUI

/// What waits for a yes on the Mac's screen, with the two answers, so nobody has to move the picture closer to press them.
struct ScreenAskCard: View {
  let ask: ScreenAsk
  /// An iPhone on its side, where height is short.
  let isFlat: Bool
  let hide: () -> Void
  let answer: (Bool) -> Void
  /// A finger that was on its way to the picture must not land on an answer that just came up under it.
  @State private var isReady = false
  var body: some View {
    VStack(alignment: .leading, spacing: isFlat ? 10 : 14) {
      HStack(alignment: .top, spacing: 12) {
        MoodBadge(mood: .asking, side: 36)
        VStack(alignment: .leading, spacing: 2) {
          Text(ask.asker).font(.subheadline).foregroundStyle(Color.onCard)
          Text(ask.title).font(.headline).lineLimit(isFlat ? 2 : 4)
        }
        Spacer(minLength: 0)
        Button("Hide", systemImage: "xmark", action: hide)
          .labelStyle(.iconOnly).font(.subheadline.bold()).foregroundStyle(.secondary)
          .frame(width: 44, height: 44).contentShape(.rect).padding(.top, -8).padding(.trailing, -10)
          .accessibilityHint("Leaves the question open on your Mac")
      }
      if !ask.details.isEmpty {
        ScrollView { Text(ask.details).font(ask.asker == "macOS" ? .callout : .callout.monospaced()).frame(maxWidth: .infinity, alignment: .leading) }
          .frame(maxHeight: isFlat ? 72 : 150).fixedSize(horizontal: false, vertical: true)
      }
      if !ask.note.isEmpty { Label(ask.note, systemImage: "eye").font(.footnote).foregroundStyle(Color.onCard) }
      HStack(spacing: 12) {
        Button { press(false) } label: { Text("Deny").frame(maxWidth: .infinity) }.tint(.primary).buttonStyle(.glass)
        Button { press(true) } label: { Text(ask.yes).bold().lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity) }
          .buttonStyle(.glassProminent).tint(.swoopFill)
      }
      .controlSize(.large)
    }
    .padding(isFlat ? 14 : 18)
    .glassEffect(.regular, in: .rect(cornerRadius: 28, style: .continuous))
    .transition(.move(edge: .bottom).combined(with: .opacity))
    .task {
      try? await Task.sleep(for: .milliseconds(600))
      isReady = true
    }
  }
  private func press(_ yes: Bool) { if isReady { answer(yes) } }
}
