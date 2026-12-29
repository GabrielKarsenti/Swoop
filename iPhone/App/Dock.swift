import SwiftUI

/// Everything to press, within reach of a thumb.
struct Dock: View {
  let mac: Mac
  @Binding var draft: String
  /// Beside the Mac on an iPhone on its side, where height is short.
  let isFlat: Bool
  var body: some View {
    VStack(spacing: isFlat ? 10 : 14) {
      if let question = mac.question, !question.yes.isEmpty {
        QuestionCard(question: question) { mac.answer(question, $0) }
      }
      if let entry = mac.password { PasswordCard(mac: mac, entry: entry, isFlat: isFlat).id(entry.id) }
      if mac.isListening { ListeningBar(mac: mac) } else { AskBar(mac: mac, draft: $draft) }
    }
    .padding(.horizontal, 16).padding(.top, isFlat ? 6 : 12).padding(.bottom, isFlat ? 4 : 12)
    .animation(.smooth(duration: 0.25), value: mac.isListening)
    .animation(.smooth(duration: 0.3), value: mac.question)
    .animation(.smooth(duration: 0.3), value: mac.password?.id)
  }
}

struct AskBar: View {
  let mac: Mac
  @Binding var draft: String
  /// Opens the keyboard at once, and tells when there is nothing more to type.
  var onDone: (() -> Void)?
  @FocusState private var isFocused: Bool
  private var isEmpty: Bool { draft.allSatisfy(\.isWhitespace) }
  var body: some View {
    GlassEffectContainer(spacing: 10) {
      HStack(alignment: .bottom, spacing: 10) {
        HStack(alignment: .bottom, spacing: 0) {
          TextField(hint, text: $draft, prompt: Text(hint).foregroundStyle(Color.onSky), axis: .vertical)
            .lineLimit(1...5)
            .focused($isFocused)
            .submitLabel(.send)
            .onChange(of: draft) { if draft.last == "\n" { send() } }
            // A keyboard that is plugged in or paired only says this.
            .onSubmit { if !isEmpty { send() } }
            .padding(.leading, 20).padding(.trailing, isEmpty ? 0 : 20).padding(.vertical, 15)
          if isEmpty, mac.password == nil, mac.isConnected, mac.takesPasswords {
            Button("Password", systemImage: "key.fill", action: mac.askPassword)
              .labelStyle(.iconOnly).foregroundStyle(.secondary).frame(width: 52, height: 52).contentShape(.rect)
          }
        }
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 27, style: .continuous))
        if mac.isBusy || mac.isSpeaking, isEmpty {
          RoundButton(title: "Stop", symbol: "stop.fill", color: .red, action: mac.stop)
        } else if !isEmpty || onDone != nil {
          RoundButton(title: "Send", symbol: "arrow.up", color: .swoopFill, action: send).disabled(isEmpty)
        }
        if isEmpty, onDone == nil { VoiceButton(mac: mac) }
      }
    }
    .onAppear { if onDone != nil { isFocused = true } }
    // From a widget, Control Center or Siri. The field has to be there before it can take the keyboard.
    .task(id: mac.goes) {
      guard mac.goes == .ask else { return }
      try? await Task.sleep(for: .milliseconds(400))
      guard !Task.isCancelled else { return }
      isFocused = true
      mac.goes = nil
    }
  }
  private var hint: LocalizedStringKey { mac.question.map { $0.yes.isEmpty } == true ? "Answer your Mac" : "Ask your Mac" }
  private func send() {
    guard !isEmpty else { return onDone?() ?? () }
    let text = draft
    draft = ""
    isFocused = false
    mac.say(text)
    onDone?()
  }
}
struct RoundButton: View {
  let title: LocalizedStringKey
  let symbol: String
  let color: Color
  let action: () -> Void
  var body: some View {
    Button(action: action) {
      Image(systemName: symbol).font(.title3.bold()).foregroundStyle(.white).frame(width: 54, height: 54)
        .glassEffect(.regular.tint(color).interactive(), in: .circle)
    }
    .buttonStyle(.plain)
    .accessibilityLabel(title)
  }
}

/// Press it and talk.
struct VoiceButton: View {
  let mac: Mac
  var body: some View { RoundButton(title: "Talk", symbol: "mic.fill", color: .talkFill, action: mac.startTalking) }
}
/// While they talk nothing here moves or answers. Send Now sends it, and Stop, where the voice button was, throws it away.
private struct ListeningBar: View {
  let mac: Mac
  var body: some View {
    GlassEffectContainer(spacing: 10) {
      HStack(spacing: 10) {
        SendNowButton(mac: mac)
        StopTalkingButton(mac: mac)
      }
    }
  }
}
struct SendNowButton: View {
  let mac: Mac
  var body: some View {
    Button(action: mac.sendNow) {
      Label("Send Now", systemImage: "arrow.up")
        .font(.title3.bold()).foregroundStyle(.white).lineLimit(1).frame(maxWidth: .infinity).frame(height: 54)
        .glassEffect(.regular.tint(.talkFill).interactive(), in: .capsule)
    }
    .buttonStyle(.plain)
  }
}
struct StopTalkingButton: View {
  let mac: Mac
  var body: some View {
    RoundButton(title: "Stop", symbol: "stop.fill", color: .red, action: mac.stopTalking)
      .accessibilityHint("Stops listening and sends nothing")
  }
}
struct RoundToggle: View {
  let title: LocalizedStringKey
  let symbol: String
  let isOn: Bool
  let action: () -> Void
  var body: some View {
    Button(action: action) {
      Image(systemName: symbol).font(.title3).foregroundStyle(isOn ? Color(.systemBackground) : .primary).frame(width: 60, height: 60)
        .contentTransition(.symbolEffect(.replace))
        .glassEffect(isOn ? .regular.tint(.primary).interactive() : .regular.interactive(), in: .circle)
    }
    .buttonStyle(.plain)
    .accessibilityLabel(title)
    .accessibilityAddTraits(isOn ? .isSelected : [])
  }
}
/// Swoop waits for a yes before something that is hard to take back.
struct QuestionCard: View {
  let question: Question
  let answer: (Bool) -> Void
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(spacing: 12) {
        MoodBadge(mood: .asking, side: 36)
        VStack(alignment: .leading, spacing: 2) {
          Text(question.title).font(.headline)
          if !question.place.isEmpty { Text(question.place).font(.subheadline).foregroundStyle(Color.onCard) }
        }
      }
      if !question.details.isEmpty {
        ScrollView { Text(question.details).frame(maxWidth: .infinity, alignment: .leading) }
          .frame(maxHeight: 130).fixedSize(horizontal: false, vertical: true)
      }
      HStack(spacing: 12) {
        Button { answer(false) } label: { Text("Cancel").frame(maxWidth: .infinity) }.tint(.primary).buttonStyle(.glass)
        Button { answer(true) } label: { Text(question.yes).bold().frame(maxWidth: .infinity) }.buttonStyle(.glassProminent).tint(.swoopFill)
      }
      .controlSize(.large)
    }
    .padding(18)
    .glassEffect(.regular, in: .rect(cornerRadius: 28, style: .continuous))
    .transition(.move(edge: .bottom).combined(with: .opacity))
  }
}
