import SwiftUI

/// The first thing to see: how to pair.
struct PairView: View {
  let notice: String?
  let pair: (String) -> Void
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Spacer()
      Glide(loudness: { 0.35 }, isLive: true)
        .frame(height: 120)
        .padding(.horizontal, -24)
        .accessibilityHidden(true)
      Text("Your Mac,\none call away")
        .font(.system(size: 44, weight: .bold))
        .padding(.top, 20)
      Text("Tell Swoop what to do and watch it happen.")
        .font(.title3).foregroundStyle(.secondary)
        .padding(.top, 10)
      Spacer()
      VStack(alignment: .leading, spacing: 18) {
        PairStep(symbol: "macbook", text: "On your Mac, open Swoop and go to Settings.")
        PairStep(symbol: "qrcode", text: "Under iPhone and iPad, click Pair. A code appears.")
        PairStep(symbol: "camera", text: "Point the Camera app here at it and tap Open in Swoop.")
      }
      Spacer()
      if let notice {
        Text(notice).font(.callout).foregroundStyle(.red).padding(.bottom, 12)
      }
      HStack {
        Text("Copied the code instead?").foregroundStyle(.secondary)
        Spacer()
        PasteButton(payloadType: String.self) { texts in
          Task { @MainActor in if let text = texts.first { pair(text) } }
        }
        .buttonBorderShape(.capsule)
      }
    }
    .padding(24)
    .frame(maxWidth: 560)
  }
}
private struct PairStep: View {
  let symbol: String
  let text: LocalizedStringKey
  var body: some View {
    HStack(spacing: 16) {
      Image(systemName: symbol).font(.title2).foregroundStyle(.tint).frame(width: 34)
      Text(text)
    }
    .accessibilityElement(children: .combine)
  }
}
