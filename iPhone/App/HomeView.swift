import SwiftUI

/// The Mac's screen, what was said, and the controls at the thumb. On an iPhone they are stacked, and
/// sideways the screen takes all of it. A wide iPad shows the screen beside the conversation.
struct HomeView: View {
  let mac: Mac
  @Environment(\.verticalSizeClass) private var height
  @Environment(\.horizontalSizeClass) private var width
  @State private var isWide = false
  @State private var isExpanded = false
  @State private var showsControls = true
  @State private var showsSettings = false
  @State private var draft = ""
  private var isStage: Bool { isExpanded || height == .compact }
  private var isSide: Bool { !isStage && isWide && width == .regular }
  var body: some View {
    // One layout that changes, so the picture goes on while the device turns.
    let layout = isSide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
    layout {
      if !isStage, !isSide {
        MacHeader(name: mac.name, phase: mac.phase, call: mac.call) { showsSettings = true }
      }
      ScreenPane(
        screen: mac.screen, canShow: mac.isConnected, canZoom: isStage || isSide, show: mac.showScreen,
        tap: { withAnimation(.smooth) { if isStage { showsControls.toggle() } else { isExpanded = true } } }
      )
      .aspectRatio(isStage ? nil : mac.screen.size.width / mac.screen.size.height, contentMode: .fit)
      // Small corners, so the Mac's own menus aren't cut.
      .clipShape(.rect(cornerRadius: isStage ? 0 : 10, style: .continuous))
      .overlay(alignment: .topTrailing) {
        if !isStage, mac.screen.phase == .live { HideButton(hide: mac.hideScreen) }
      }
      .padding(.horizontal, isStage ? 0 : 16)
      .frame(maxWidth: .infinity, maxHeight: isStage || isSide ? .infinity : nil)
      .ignoresSafeArea(edges: isStage ? .all : [])
      .layoutPriority(isSide ? 0 : 1)
      if !isStage {
        VStack(spacing: 0) {
          if isSide {
            MacHeader(name: mac.name, phase: mac.phase, call: mac.call) { showsSettings = true }
          }
          Conversation(mac: mac, draft: $draft)
          Dock(mac: mac, draft: $draft)
        }
        .frame(minWidth: isSide ? 360 : nil, maxWidth: isSide ? 400 : .infinity)
      }
    }
    .onGeometryChange(for: Bool.self) { $0.size.width > $0.size.height } action: { isWide = $0 }
    .overlay { if isStage { Stage(mac: mac, isExpanded: $isExpanded, showsControls: $showsControls, canClose: height != .compact) } }
    .background(isStage ? Color.black : Color(.systemBackground), ignoresSafeAreaEdges: .all)
    .statusBarHidden(isStage)
    .persistentSystemOverlays(isStage ? .hidden : .automatic)
    .animation(.smooth(duration: 0.35), value: isStage)
    .sheet(isPresented: $showsSettings) { SettingsView(mac: mac) }
    .modifier(Feedback(mac: mac))
  }
}

/// Small taps for what matters without looking.
private struct Feedback: ViewModifier {
  let mac: Mac
  func body(content: Content) -> some View {
    content
      .sensoryFeedback(.success, trigger: mac.isListening) { !$0 && $1 }
      .sensoryFeedback(.warning, trigger: mac.question?.id) { $1 != nil }
      .sensoryFeedback(.impact(weight: .light), trigger: mac.isBusy) { $0 && !$1 }
  }
}

private struct MacHeader: View {
  let name: String
  let phase: Mac.Phase
  let call: Mac.Call
  let settings: () -> Void
  var body: some View {
    HStack(alignment: .center) {
      VStack(alignment: .leading, spacing: 2) {
        Text(name).font(.title2.bold()).lineLimit(1)
        MacStatus(phase: phase, call: call).font(.subheadline).foregroundStyle(.secondary)
      }
      Spacer()
      Button("Settings", systemImage: "gearshape", action: settings)
        .labelStyle(.iconOnly).font(.title3).tint(.primary).buttonStyle(.glass).buttonBorderShape(.circle).controlSize(.large)
    }
    .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 14)
  }
}
private struct MacStatus: View {
  let phase: Mac.Phase
  let call: Mac.Call
  var body: some View {
    switch (phase, call) {
    case (_, .connecting): Text("Calling…")
    case (.connected, .live(let since)): Text("On a call, \(Text(since, style: .timer))").monospacedDigit()
    case (.connected, .none): Label("Ready", systemImage: "circle.fill").labelStyle(DotStyle(color: .green))
    case (.trouble(let text), _): Text(text).foregroundStyle(.red)
    case (.looking, _), (.unpaired, _): Text("Looking for your Mac…")
    }
  }
}
private struct DotStyle: LabelStyle {
  let color: Color
  func makeBody(configuration: Configuration) -> some View {
    HStack(spacing: 6) {
      configuration.icon.font(.system(size: 8)).foregroundStyle(color)
      configuration.title
    }
  }
}
private struct HideButton: View {
  let hide: () -> Void
  var body: some View {
    Button("Hide Mac Screen", systemImage: "xmark", action: hide)
      .labelStyle(.iconOnly).font(.footnote.bold()).tint(.primary).buttonStyle(.glass).buttonBorderShape(.circle)
      .padding(10)
  }
}

// MARK: The conversation

private struct Conversation: View {
  let mac: Mac
  @Binding var draft: String
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 22) {
        if let notice = mac.notice {
          Banner(text: Text(notice), symbol: "exclamationmark.circle") { mac.notice = nil }
        }
        if mac.isLocked, mac.isConnected {
          Banner(text: Text("Your Mac is locked. Swoop can answer, but it can’t click or type until you unlock it."), symbol: "lock")
        }
        if mac.turns.isEmpty {
          Examples { draft = $0 }
        } else {
          ForEach(mac.turns) { TurnView(turn: $0) }
        }
      }
      .frame(maxWidth: 720, alignment: .leading)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(20)
    }
    .defaultScrollAnchor(mac.turns.isEmpty ? .top : .bottom)
    .scrollDismissesKeyboard(.interactively)
    .scrollEdgeEffectStyle(.soft, for: .all)
  }
}
private struct Banner: View {
  let text: Text
  let symbol: String
  var close: (() -> Void)?
  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 10) {
      Image(systemName: symbol).foregroundStyle(.orange)
      text.font(.callout).frame(maxWidth: .infinity, alignment: .leading)
      if let close {
        Button("Dismiss", systemImage: "xmark", action: close).labelStyle(.iconOnly).font(.footnote.bold()).foregroundStyle(.secondary)
      }
    }
    .padding(14)
    .background(.orange.opacity(0.12), in: .rect(cornerRadius: 16, style: .continuous))
  }
}
private struct Examples: View {
  let use: (String) -> Void
  private static let all: [LocalizedStringResource] = [
    "What’s on my calendar today?", "Open my newest download", "Is anything waiting for me in Messages?",
  ]
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text("Call, or type something like").foregroundStyle(.secondary)
      ForEach(Self.all, id: \.key) { example in
        Button { use(String(localized: example)) } label: { Text(example).font(.title3) }
          .buttonStyle(.plain)
      }
    }
  }
}
private struct TurnView: View {
  let turn: Turn
  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(turn.request).font(.headline)
      if turn.isBusy {
        HStack(spacing: 10) {
          ProgressView()
          Text(turn.status).foregroundStyle(.secondary).contentTransition(.opacity)
        }
      } else if turn.hasFailed {
        Label(turn.status, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
      } else if !turn.answer.isEmpty {
        AnswerText(text: turn.answer)
      } else {
        Text(turn.status).foregroundStyle(.secondary)
      }
    }
    .animation(.smooth, value: turn.status)
  }
}
private struct AnswerText: View {
  let text: String
  var body: some View {
    Text((try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text))
      .textSelection(.enabled)
  }
}
