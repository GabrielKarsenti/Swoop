import SwiftUI

/// Controls over the full screen. They leave by themselves.
struct Stage: View {
  let mac: Mac
  @Binding var isExpanded: Bool
  @Binding var showsControls: Bool
  let canClose: Bool
  var body: some View {
    ZStack {
      if showsControls || mac.screen.phase != .live {
        VStack {
          HStack {
            if canClose {
              RoundToggle(title: "Close", symbol: "xmark", isOn: false) { isExpanded = false }
            }
            Spacer()
          }
          Spacer()
          HStack(spacing: 18) {
            Spacer()
            if mac.isCalling {
              RoundToggle(title: "Mute", symbol: mac.isMuted ? "mic.slash.fill" : "mic.fill", isOn: mac.isMuted, action: mac.toggleMute)
              HangUpButton(action: mac.hangUp)
            } else {
              RoundButton(title: "Call Mac", symbol: "phone.fill", color: .green, action: mac.startCall)
            }
          }
        }
        .transition(.opacity)
      }
      VStack {
        Spacer()
        if let question = mac.question, !question.yes.isEmpty {
          // To the side, so the Mac stays in view.
          QuestionCard(question: question) { mac.answer(question, $0) }.frame(maxWidth: 330)
            .frame(maxWidth: .infinity, alignment: .trailing)
        } else {
          StageCaption(heard: mac.heard, status: mac.isBusy ? mac.turns.last?.status ?? "" : "")
        }
      }
    }
    .padding(20)
    .environment(\.colorScheme, .dark)
    .task(id: showsControls) {
      guard showsControls else { return }
      try? await Task.sleep(for: .seconds(4))
      if !Task.isCancelled { withAnimation(.smooth) { showsControls = false } }
    }
  }
}
private struct StageCaption: View {
  let heard: String
  let status: String
  var body: some View {
    let text = heard.isEmpty ? status : heard
    if !text.isEmpty {
      Text(text).font(.callout).lineLimit(2).truncationMode(.head).multilineTextAlignment(.center)
        .padding(.horizontal, 18).padding(.vertical, 10)
        .glassEffect(.regular, in: .capsule)
        .frame(maxWidth: 480)
        .allowsHitTesting(false)
    }
  }
}
