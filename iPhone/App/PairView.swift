import SwiftUI

/// The first thing to see: the sky from the icon, and how to pair.
struct PairView: View {
  let notice: String?
  let pair: (String) -> Void
  /// Your Mac's page with made-up data.
  let look: () -> Void
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        Swoosh().frame(height: 220).padding(.horizontal, -24)
        Text("Your Mac,\nin your pocket").font(.largeTitle.bold()).padding(.top, 12)
        Text("Tell Swoop what to do and watch it happen.").font(.title3).padding(.top, 8)
        VStack(alignment: .leading, spacing: 20) {
          PairStep(symbol: "macbook", text: "On your Mac, open Swoop and go to Settings.")
          PairStep(symbol: "qrcode", text: "Under iPhone and iPad, click Pair. A code appears.")
          PairStep(symbol: "camera", text: "Point the Camera app here at it and tap Open in Swoop.")
        }
        .padding(.top, 36)
        if let notice {
          Label(notice, systemImage: "exclamationmark.triangle.fill").font(.callout).padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.black.opacity(0.28), in: .rect(cornerRadius: .cardCorner, style: .continuous))
            .padding(.top, 28)
        }
        ViewThatFits(in: .horizontal) {
          HStack { copied; Spacer(); paste }
          VStack(alignment: .leading, spacing: 10) { copied; paste }
        }
        .padding(.top, 36)
        Button("Look around without a Mac", action: look).buttonStyle(.glass).padding(.top, 16)
      }
      .padding(24)
      .frame(maxWidth: 560).frame(maxWidth: .infinity)
    }
    .defaultScrollAnchor(.center, for: .alignment)
    .scrollBounceBehavior(.basedOnSize)
    .foregroundStyle(.white)
    .background { IconSky().ignoresSafeArea() }
    // White on blue in both appearances, the status bar too.
    .preferredColorScheme(.dark)
  }
  private var copied: some View { Text("Copied the code instead?") }
  private var paste: some View {
    PasteButton(payloadType: String.self) { texts in
      Task { @MainActor in if let text = texts.first { pair(text) } }
    }
    .buttonBorderShape(.capsule).tint(.white)
  }
}
private struct PairStep: View {
  let symbol: String
  let text: LocalizedStringKey
  @ScaledMetric(relativeTo: .title2) private var side = 34.0
  var body: some View {
    HStack(spacing: 16) {
      Image(systemName: symbol).font(.title2).frame(width: side)
      Text(text)
    }
    .accessibilityElement(children: .combine)
  }
}
