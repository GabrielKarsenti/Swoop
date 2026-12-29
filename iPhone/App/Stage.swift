import SwiftUI

/// Controls over the full screen. They leave by themselves when they are in the way.
struct Stage: View {
  let mac: Mac
  let zoom: ScreenZoom
  @Binding var isExpanded: Bool
  @Binding var showsControls: Bool
  @Binding var fills: Bool
  @Binding var touches: Bool
  @Binding var isKeying: Bool
  @Binding var isTyping: Bool
  @Binding var draft: String
  /// How tall what is typed in is, and the notices, so the picture can stay clear of them.
  @Binding var typing: Double
  @Binding var notices: Double
  /// An iPhone on its side. The Mac leaves room left and right, so the controls go there.
  let isSideways: Bool
  let canFill: Bool
  /// The caption is open, with all of its words.
  @State private var isReading = false
  @Environment(\.horizontalSizeClass) private var width
  private var isLive: Bool { mac.screen.phase == .live }
  /// Beside the picture they are in nobody's way, and a tap that presses the Mac can't bring them back.
  private var stays: Bool { touches || mac.password != nil || isSideways && !zoom.isCloser }
  var body: some View {
    ZStack {
      if !isTyping, !isKeying, !isReading, showsControls || !isLive {
        Group {
          if isSideways {
            HStack {
              VStack(spacing: 12) {
                if isLive {
                  // There is only so much height, and one is of no use while the other is.
                  if touches, mac.takesKeys { KeysToggle(isKeying: $isKeying) } else if canFill { FillToggle(fills: $fills) }
                  Spacer()
                  if mac.takesPasswords { PasswordToggle(mac: mac) }
                  TouchToggle(touches: $touches)
                  ZoomButtons(zoom: zoom, isUpright: true)
                }
              }
              Spacer()
              VStack(spacing: 12) {
                // Back to the Mac and the conversation next to each other.
                if isLive { RoundToggle(title: "Hide Mac Screen", symbol: "xmark", isOn: false, action: mac.hideScreen) }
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
              HStack(spacing: 10) {
                if isLive, touches, mac.takesKeys { KeysToggle(isKeying: $isKeying) }
                if isLive, touches, mac.takesFingers, width == .regular { HeldKeys(screen: mac.screen) }
                Spacer(minLength: 0)
                StageCall(mac: mac, isTyping: $isTyping)
              }
            }
            .padding(20)
          }
        }
        .transition(.opacity)
      }
      VStack(spacing: 10) {
        VStack(spacing: 10) { Notices(mac: mac) }
          .frame(maxWidth: 440).background(Color(.systemBackground).opacity(0.7), in: .rect(cornerRadius: 16, style: .continuous))
          .onGeometryChange(for: Double.self) { $0.size.height } action: { notices = $0 }
        Spacer(minLength: 0)
        if let entry = mac.password {
          PasswordCard(mac: mac, entry: entry, isFlat: isSideways).id(entry.id).frame(maxWidth: isSideways ? 540 : 440)
            .onGeometryChange(for: Double.self) { $0.size.height } action: { typing = $0 }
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
          .onGeometryChange(for: Double.self) { $0.size.height } action: { typing = $0 }
        } else if !isKeying, mac.showsWords || !mac.isCalling {
          StageCaption(heard: mac.heard, turn: mac.turns.last, isOpen: $isReading)
            .layoutPriority(1)
            // The buttons are below it, and it can be pressed too.
            .padding(.bottom, !isSideways && !isReading && (showsControls || !isLive) ? 72 : 0)
        }
        if isKeying, mac.password == nil {
          KeyBar(mac: mac, isKeying: $isKeying)
            .onGeometryChange(for: Double.self) { $0.size.height } action: { typing = $0 }
        }
      }
      .padding(isKeying ? 10 : 20)
    }
    .animation(.smooth(duration: 0.3), value: mac.password?.id)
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
      if mac.isHandsFree, mac.isTalking, !mac.heard.isEmpty {
        RoundButton(title: "Send Now", symbol: "arrow.up", color: .green, action: mac.sendNow).disabled(!mac.isLive)
      } else if mac.isHandsFree {
        RoundButton(
          title: mac.isTalking ? "Listening" : "Unmute", symbol: mac.isTalking ? "waveform" : "mic.slash.fill", color: mac.isTalking ? .green : .swoop,
          action: { if !mac.isTalking { mac.toggleTalk() } }
        ).disabled(!mac.isLive)
      } else {
        RoundButton(
          title: mac.isTalking ? "Tap to Send" : "Tap to Talk", symbol: mac.isTalking ? "arrow.up" : "mic.fill",
          color: mac.isTalking ? .talkFill : .swoopFill, action: mac.toggleTalk
        ).disabled(!mac.isLive)
      }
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
/// While it is on, fingers on the picture work the Mac.
struct TouchToggle: View {
  @Binding var touches: Bool
  var body: some View {
    RoundToggle(title: "Press the Mac", symbol: touches ? "hand.tap.fill" : "hand.tap", isOn: touches) { touches.toggle() }
      .accessibilityHint("Tap to click and drag to scroll. Hold for a right click, or hold and drag to move things.")
  }
}
/// Keys to hold with the other hand while a finger presses, like on Sidecar's sidebar. A tap keeps one
/// down until the next tap.
struct HeldKeys: View {
  let screen: ScreenFeed
  @State private var since = [HeldKey: Date]()
  private static let all: [(HeldKey, LocalizedStringKey, String)] = [
    (.command, "Command", "command"), (.option, "Option", "option"), (.control, "Control", "control"), (.shift, "Shift", "shift"),
  ]
  var body: some View {
    HStack(spacing: 0) {
      ForEach(Self.all, id: \.0) { key, title, symbol in
        let isOn = screen.keys.contains(key)
        Image(systemName: symbol).font(.title3)
          .foregroundStyle(isOn ? Color(.systemBackground) : .primary)
          .frame(width: 44, height: 44).background(isOn ? AnyShapeStyle(.primary) : AnyShapeStyle(.clear), in: .circle)
          .frame(width: 52, height: 60).contentShape(.rect)
          .gesture(
            DragGesture(minimumDistance: 0)
              .onChanged { _ in if since[key] == nil { press(key) } }
              .onEnded { _ in release(key) })
          .accessibilityLabel(title)
          .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
          .accessibilityAction { screen.keys.formSymmetricDifference([key]) }
      }
    }
    .padding(.horizontal, 6)
    .glassEffect(.regular, in: .capsule)
  }
  private func press(_ key: HeldKey) {
    // Already down from a tap, so this one lets go of it.
    since[key] = screen.keys.contains(key) ? .distantPast : .now
    screen.keys.insert(key)
  }
  private func release(_ key: HeldKey) {
    if let began = since.removeValue(forKey: key), -began.timeIntervalSinceNow > 0.35 { screen.keys.remove(key) }
  }
}
/// What fingers do now, said the first few times.
struct HandHint: View {
  let isOn: Bool
  /// The picture is bigger than the screen.
  let isCloser: Bool
  @AppStorage("handHints") private var shown = 0
  @State private var isShown = false
  var body: some View {
    ZStack {
      if isShown {
        Text(
          isCloser
            ? "One finger scrolls. Hold, then drag, to move things.\nTwo fingers move the picture."
            : "One finger scrolls. Hold, then drag, to move things.\nTap with two fingers to right-click.")
          .font(.callout).multilineTextAlignment(.center)
          .padding(.horizontal, 18).padding(.vertical, 10)
          .glassEffect(.regular, in: .rect(cornerRadius: 22, style: .continuous))
          .transition(.opacity)
      }
    }
    .allowsHitTesting(false)
    .task(id: isOn) {
      guard isOn, shown < 3 else { return isShown = false }
      shown += 1
      withAnimation(.smooth) { isShown = true }
      try? await Task.sleep(for: .seconds(5))
      withAnimation(.smooth) { isShown = false }
    }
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
/// What is being said, what Swoop is doing, and then its answer for as long as it takes to read. A tap
/// opens it with all of its words, and they stay until the next tap.
private struct StageCaption: View {
  let heard: String
  let turn: Turn?
  @Binding var isOpen: Bool
  @State private var answer = ""
  private var text: String {
    if !heard.isEmpty { return heard }
    if let turn, turn.isBusy { return turn.status }
    return answer
  }
  /// What was opened isn’t replaced by the next word somebody says.
  private var page: String { answer.isEmpty ? text : answer }
  var body: some View {
    ZStack {
      if isOpen {
        ViewThatFits(in: .vertical) {
          words
          ScrollView { words }
        }
        .overlay(alignment: .topTrailing) {
          Button("Close", systemImage: "xmark") { open(false) }
            .labelStyle(.iconOnly).font(.footnote.bold()).foregroundStyle(.secondary).frame(width: 52, height: 52).contentShape(.rect)
            .buttonStyle(.plain)
        }
        .contentShape(.rect)
        .onTapGesture { open(false) }
        .clipShape(.rect(cornerRadius: 26, style: .continuous))
        .glassEffect(.regular.tint(Color(.systemBackground).opacity(0.55)), in: .rect(cornerRadius: 26, style: .continuous))
        .frame(maxWidth: 640)
      } else if !text.isEmpty {
        Button { open(true) } label: {
          Text(text).font(.callout).lineLimit(3).truncationMode(heard.isEmpty ? .tail : .head).multilineTextAlignment(.center)
            .padding(.horizontal, 18).padding(.vertical, 10)
            .contentShape(.rect)
            .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityHint("Shows all of it")
        .frame(maxWidth: 480)
      }
    }
    .onChange(of: turn) { old, new in
      guard let new, !new.isBusy, old?.id == new.id, old?.isBusy == true else { return }
      answer = new.answer.isEmpty || new.hasFailed ? new.status : new.answer
    }
    .onChange(of: page.isEmpty) { if page.isEmpty { open(false) } }
    .onDisappear { isOpen = false }
    .task(id: Rest(answer: answer, isOpen: isOpen)) {
      guard !answer.isEmpty, !isOpen else { return }
      try? await Task.sleep(for: .seconds(min(14, 4 + Double(answer.count) / 18)))
      if !Task.isCancelled { withAnimation(.smooth) { answer = "" } }
    }
  }
  private var words: some View {
    AnswerText(text: page).frame(maxWidth: .infinity, alignment: .leading)
      .padding(.leading, 20).padding(.trailing, 52).padding(.vertical, 16)
  }
  private func open(_ opens: Bool) {
    // The bubble showed something newer than the last answer, so that is what opens.
    if opens, text != answer { answer = "" }
    withAnimation(.smooth(duration: 0.3)) { isOpen = opens }
  }
  private struct Rest: Equatable {
    let answer: String
    let isOpen: Bool
  }
}
