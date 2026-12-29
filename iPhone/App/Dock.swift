import AVKit
import SwiftUI

/// Everything to press, within reach of a thumb.
struct Dock: View {
  let mac: Mac
  @Binding var draft: String
  /// Beside the Mac on an iPhone on its side, where height is short.
  let isFlat: Bool
  @State private var isTyping = false
  var body: some View {
    VStack(spacing: isFlat ? 10 : 14) {
      if let question = mac.question, !question.yes.isEmpty {
        QuestionCard(question: question) { mac.answer(question, $0) }
      }
      if let entry = mac.password { PasswordCard(mac: mac, entry: entry, isFlat: isFlat).id(entry.id) }
      if mac.isCalling {
        if isFlat {
          if mac.showsWords, mac.password == nil, !mac.heard.isEmpty {
            Text(mac.heard).font(.callout.weight(.medium)).lineLimit(2).truncationMode(.head).multilineTextAlignment(.center)
          }
        } else if mac.showsWords, mac.password == nil {
          VoiceLine(heard: mac.heard, isListening: mac.isListening, isMuted: mac.isMuted, loudness: { mac.loudness })
        }
        if isTyping { AskBar(mac: mac, draft: $draft) }
        if !isFlat || !isTyping { TalkButton(mac: mac, height: isFlat ? 52 : 68) }
        CallControls(mac: mac, isTyping: $isTyping)
      } else {
        AskBar(mac: mac, draft: $draft)
      }
    }
    .padding(.horizontal, 16).padding(.top, isFlat ? 6 : 12).padding(.bottom, isFlat ? 4 : 12)
    .animation(.smooth(duration: 0.3), value: mac.isCalling)
    .animation(.smooth(duration: 0.3), value: mac.question)
    .animation(.smooth(duration: 0.3), value: isTyping)
    .animation(.smooth(duration: 0.3), value: mac.password?.id)
    .onChange(of: mac.isCalling) { isTyping = false }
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
        if mac.isBusy, isEmpty {
          RoundButton(title: "Stop", symbol: "stop.fill", color: .red, action: mac.stop)
        } else if !isEmpty || mac.isCalling || onDone != nil {
          RoundButton(title: "Send", symbol: "arrow.up", color: .swoopFill, action: send).disabled(isEmpty)
        }
        if !mac.isCalling, isEmpty, onDone == nil {
          RoundButton(title: "Call Mac", symbol: "phone.fill", color: .talkFill, action: mac.startCall)
        }
      }
    }
    .onAppear { if onDone != nil { isFocused = true } }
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

/// What the Mac hears while it hears it.
private struct VoiceLine: View {
  let heard: String
  let isListening: Bool
  let isMuted: Bool
  let loudness: () -> Double
  var body: some View {
    VStack(spacing: 6) {
      Glide(loudness: loudness, isLive: isListening && !isMuted).frame(height: 64).accessibilityHidden(true)
      Text(heard.isEmpty ? hint : LocalizedStringKey(stringLiteral: heard))
        .font(heard.isEmpty ? .callout : .title3.weight(.medium))
        .foregroundStyle(heard.isEmpty ? Color.onSky : .primary)
        .lineLimit(3).truncationMode(.head)
        .multilineTextAlignment(.center)
    }
    .frame(maxWidth: .infinity)
  }
  private var hint: LocalizedStringKey { !isListening ? "Connecting…" : isMuted ? "Tap the button, then talk" : "Go ahead. Take your time." }
}

/// Without hands, it only shortens the wait. Otherwise press to talk, press again to send, and a pause sends nothing.
struct TalkButton: View {
  let mac: Mac
  var height = 68.0
  private var title: LocalizedStringKey {
    guard mac.isHandsFree, mac.isTalking else { return mac.isTalking ? "Tap to Send" : "Tap to Talk" }
    return mac.heard.isEmpty ? "Listening" : "Send Now"
  }
  private var symbol: String {
    guard mac.isTalking else { return "mic.fill" }
    return mac.isHandsFree && mac.heard.isEmpty ? "waveform" : "arrow.up"
  }
  /// It may go out just as the finger comes down, so then a tap does nothing.
  private func press() {
    guard mac.isHandsFree, mac.isTalking else { return mac.toggleTalk() }
    if !mac.heard.isEmpty { mac.sendNow() }
  }
  var body: some View {
    Button(action: press) {
      Label(title, systemImage: symbol)
        .font(.title3.bold()).foregroundStyle(.white).frame(maxWidth: .infinity).frame(height: height)
        .contentTransition(.symbolEffect(.replace))
        .glassEffect(.regular.tint(mac.isTalking ? .talkFill : .swoopFill).interactive(), in: .capsule)
    }
    .buttonStyle(.plain)
    .disabled(!mac.isLive).opacity(mac.isLive ? 1 : 0.5)
    .sensoryFeedback(.impact, trigger: mac.isTalking)
  }
}

struct CallControls: View {
  let mac: Mac
  @Binding var isTyping: Bool
  var body: some View {
    // Five fit next to each other on the narrowest iPhone, and there they mustn't melt together.
    GlassEffectContainer(spacing: mac.isHandsFree ? 4 : 18) {
      HStack(spacing: mac.isHandsFree ? 10 : 14) {
        WordsToggle(mac: mac)
        if mac.isHandsFree {
          RoundToggle(title: mac.isMuted ? "Unmute" : "Mute", symbol: mac.isMuted ? "mic.slash.fill" : "mic.fill", isOn: mac.isMuted, action: mac.toggleTalk)
        }
        RouteButton().frame(width: 60, height: 60).glassEffect(.regular.interactive(), in: .circle)
          .accessibilityLabel("Speaker")
        if mac.isBusy {
          RoundToggle(title: "Stop", symbol: "stop.fill", isOn: false, action: mac.stop)
        } else {
          RoundToggle(title: "Type", symbol: "keyboard", isOn: isTyping) { isTyping.toggle() }
        }
        HangUpButton(action: mac.hangUp)
      }
    }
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
struct HangUpButton: View {
  let action: () -> Void
  var body: some View {
    Button(action: action) {
      Image(systemName: "phone.down.fill").font(.title2).foregroundStyle(.white).frame(width: 60, height: 60)
        .glassEffect(.regular.tint(.red).interactive(), in: .circle)
    }
    .buttonStyle(.plain)
    .accessibilityLabel("End")
  }
}
/// The system's own list of speakers and headphones.
struct RouteButton: UIViewRepresentable {
  func makeUIView(context: Context) -> AVRoutePickerView {
    let view = AVRoutePickerView()
    view.tintColor = .label
    view.activeTintColor = .label
    view.prioritizesVideoDevices = false
    return view
  }
  func updateUIView(_ view: AVRoutePickerView, context: Context) {}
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
