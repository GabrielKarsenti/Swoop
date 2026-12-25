import SwiftUI

/// Controls over the full screen. They leave by themselves when they are in the way.
struct Stage: View {
  let mac: Mac
  let zoom: ScreenZoom
  @Binding var isExpanded: Bool
  @Binding var showsControls: Bool
  @Binding var fills: Bool
  @Binding var touches: Bool
  @Binding var draft: String
  /// An iPhone on its side. The Mac leaves room left and right, so the controls go there.
  let isSideways: Bool
  let canFill: Bool
  @State private var isTyping = false
  private var isLive: Bool { mac.screen.phase == .live }
  /// Beside the picture they are in nobody's way, and a tap that presses the Mac can't bring them back.
  private var stays: Bool { touches || mac.password != nil || isSideways && !zoom.isCloser }
  var body: some View {
    ZStack {
      if !isTyping, showsControls || !isLive {
        Group {
          if isSideways {
            HStack {
              VStack(spacing: 12) {
                if isLive {
                  if canFill { FillToggle(fills: $fills) }
                  Spacer()
                  if mac.takesPasswords { PasswordToggle(mac: mac) }
                  TouchToggle(touches: $touches)
                  ZoomButtons(zoom: zoom, isUpright: true)
                }
              }
              Spacer()
              VStack(spacing: 12) {
                Spacer()
                StageCall(mac: mac, isTyping: $isTyping)
              }
            }
            .padding(.horizontal, 2).padding(.vertical, 20)
          } else {
            VStack {
              HStack(spacing: 12) {
                RoundToggle(title: "Close", symbol: "xmark", isOn: false) { isExpanded = false }
                Spacer()
                if isLive {
                  if mac.takesPasswords { PasswordToggle(mac: mac) }
                  TouchToggle(touches: $touches)
                  if canFill { FillToggle(fills: $fills) }
                  ZoomButtons(zoom: zoom, isUpright: false)
                }
              }
              Spacer()
              HStack(spacing: 18) {
                Spacer()
                StageCall(mac: mac, isTyping: $isTyping)
              }
            }
            .padding(20)
          }
        }
        .transition(.opacity)
      }
      VStack(spacing: 10) {
        Notices(mac: mac).frame(maxWidth: 440).background(.black.opacity(0.7), in: .rect(cornerRadius: 16, style: .continuous))
        Spacer()
        if let entry = mac.password {
          PasswordCard(mac: mac, entry: entry, isFlat: isSideways).id(entry.id).frame(maxWidth: isSideways ? 540 : 440)
        } else if let question = mac.question, !question.yes.isEmpty {
          // To the side, so the Mac stays in view.
          QuestionCard(question: question) { mac.answer(question, $0) }.frame(maxWidth: 330)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.trailing, isSideways ? 54 : 0)
        } else if isTyping {
          HStack(alignment: .bottom, spacing: 10) {
            RoundToggle(title: "Close", symbol: "xmark", isOn: false) { isTyping = false }
            AskBar(mac: mac, draft: $draft) { isTyping = false }
          }
          .frame(maxWidth: 620)
        } else if mac.showsWords || !mac.isCalling {
          StageCaption(heard: mac.heard, turn: mac.turns.last)
        }
      }
      .padding(20)
    }
    .animation(.smooth(duration: 0.3), value: mac.password?.id)
    .environment(\.colorScheme, .dark)
    .task(id: Rest(isShown: showsControls, stays: stays, steps: zoom.steps)) {
      guard showsControls, !stays else { return }
      try? await Task.sleep(for: .seconds(4))
      if !Task.isCancelled { withAnimation(.smooth) { showsControls = false } }
    }
  }
  private struct Rest: Equatable {
    let isShown: Bool
    let stays: Bool
    let steps: Int
  }
}
private struct StageCall: View {
  let mac: Mac
  @Binding var isTyping: Bool
  var body: some View {
    if mac.isBusy {
      RoundToggle(title: "Stop", symbol: "stop.fill", isOn: false, action: mac.stop)
    } else {
      RoundToggle(title: "Type", symbol: "keyboard", isOn: false) { isTyping = true }
    }
    if mac.isCalling {
      WordsToggle(mac: mac)
      RoundToggle(title: "Mute", symbol: mac.isMuted ? "mic.slash.fill" : "mic.fill", isOn: mac.isMuted, action: mac.toggleMute)
      HangUpButton(action: mac.hangUp)
    } else {
      RoundButton(title: "Call Mac", symbol: "phone.fill", color: .green, action: mac.startCall)
    }
  }
}
/// Shows or hides the bar with what is being said, so nothing covers the Mac.
struct WordsToggle: View {
  let mac: Mac
  var body: some View {
    RoundToggle(
      title: mac.showsWords ? "Hide What I Say" : "Show What I Say", symbol: mac.showsWords ? "captions.bubble.fill" : "captions.bubble",
      isOn: false
    ) { withAnimation(.smooth(duration: 0.3)) { mac.showsWords.toggle() } }
  }
}
private struct FillToggle: View {
  @Binding var fills: Bool
  var body: some View {
    RoundToggle(
      title: fills ? "Show Whole Screen" : "Fill Screen",
      symbol: fills ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right", isOn: false
    ) { fills.toggle() }
  }
}
/// While it is on, a tap on the picture presses the Mac there.
struct TouchToggle: View {
  @Binding var touches: Bool
  var body: some View {
    RoundToggle(title: "Press the Mac", symbol: touches ? "hand.tap.fill" : "hand.tap", isOn: touches) { touches.toggle() }
      .accessibilityHint("Taps on the picture press your Mac. Hold for a right click.")
  }
}
struct ZoomButtons: View {
  let zoom: ScreenZoom
  let isUpright: Bool
  var body: some View {
    let layout = isUpright ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
    layout {
      button("Zoom In", "plus.magnifyingglass", closer: true)
      button("Zoom Out", "minus.magnifyingglass", closer: false).disabled(!zoom.isCloser)
    }
    .glassEffect(.regular.interactive(), in: .capsule)
  }
  private func button(_ title: LocalizedStringKey, _ symbol: String, closer: Bool) -> some View {
    Button { zoom.move(closer: closer) } label: {
      Image(systemName: symbol).font(.title3).frame(width: 60, height: 60).contentShape(.rect)
    }
    .buttonStyle(.plain)
    .accessibilityLabel(title)
  }
}
/// What is being said, what Swoop is doing, and then its answer for as long as it takes to read.
private struct StageCaption: View {
  let heard: String
  let turn: Turn?
  @State private var answer = ""
  private var text: String {
    if !heard.isEmpty { return heard }
    if let turn, turn.isBusy { return turn.status }
    return answer
  }
  var body: some View {
    ZStack {
      if !text.isEmpty {
        Text(text).font(.callout).lineLimit(3).truncationMode(heard.isEmpty ? .tail : .head).multilineTextAlignment(.center)
          .padding(.horizontal, 18).padding(.vertical, 10)
          .glassEffect(.regular, in: .rect(cornerRadius: 22, style: .continuous))
          .frame(maxWidth: 480)
      }
    }
    .allowsHitTesting(false)
    .onChange(of: turn) { old, new in
      guard let new, !new.isBusy, old?.id == new.id, old?.isBusy == true else { return }
      answer = new.answer.isEmpty || new.hasFailed ? new.status : new.answer
    }
    .task(id: answer) {
      guard !answer.isEmpty else { return }
      try? await Task.sleep(for: .seconds(min(14, 4 + Double(answer.count) / 18)))
      if !Task.isCancelled { withAnimation(.smooth) { answer = "" } }
    }
  }
}
