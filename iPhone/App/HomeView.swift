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
  @State private var zoom = ScreenZoom()
  @AppStorage("fillsScreen") private var fillsScreen = false
  /// Taps press the Mac. Off again each time the screen is, so nobody presses something by accident.
  @State private var touches = false
  private var isStage: Bool { isExpanded || height == .compact }
  /// Upright, a filled iPhone would show only a slice of the Mac.
  private var canFill: Bool { isStage && (height == .compact || width == .regular) }
  /// Where the buttons are over the screen.
  private var margin: UIEdgeInsets {
    guard isStage else { return .zero }
    return height == .compact ? UIEdgeInsets(top: 0, left: 64, bottom: 0, right: 64) : UIEdgeInsets(top: 84, left: 0, bottom: 84, right: 0)
  }
  private var isSide: Bool { !isStage && isWide && width == .regular }
  var body: some View {
    // One layout that changes, so the picture goes on while the device turns.
    let layout = isSide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
    layout {
      if !isStage, !isSide {
        MacHeader(name: mac.name, phase: mac.phase, call: mac.call) { showsSettings = true }
      }
      ScreenPane(
        screen: mac.screen, zoom: zoom, canShow: mac.isConnected, canZoom: isStage || isSide,
        fills: fillsScreen && canFill, touches: touches && (isStage || isSide), margin: margin, show: mac.showScreen,
        tap: { withAnimation(.smooth) { if isStage { showsControls.toggle() } else { isExpanded = true } } }
      )
      .modifier(Shaped(ratio: isStage ? nil : mac.screen.size.width / mac.screen.size.height))
      // Small corners, so the Mac's own menus aren't cut.
      .clipShape(.rect(cornerRadius: isStage ? 0 : 10, style: .continuous))
      .overlay(alignment: .topTrailing) {
        if !isStage, !isSide, mac.screen.phase == .live { HideButton(hide: mac.hideScreen) }
      }
      .safeAreaInset(edge: .bottom, spacing: 16) {
        if isSide, mac.screen.phase == .live {
          HStack(spacing: 12) {
            TouchToggle(touches: $touches)
            ZoomButtons(zoom: zoom, isUpright: false)
            RoundToggle(title: "Full Screen", symbol: "arrow.up.left.and.arrow.down.right", isOn: false) { withAnimation(.smooth) { isExpanded = true } }
            RoundToggle(title: "Hide Mac Screen", symbol: "xmark", isOn: false, action: mac.hideScreen)
          }
        }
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
    .overlay {
      if isStage {
        Stage(
          mac: mac, zoom: zoom, isExpanded: $isExpanded, showsControls: $showsControls, fills: $fillsScreen, touches: $touches, draft: $draft,
          isSideways: height == .compact, canFill: canFill)
      }
    }
    .background(isStage ? Color.black : Color(.systemBackground), ignoresSafeAreaEdges: .all)
    .statusBarHidden(isStage)
    .persistentSystemOverlays(isStage ? .hidden : .automatic)
    .animation(.smooth(duration: 0.35), value: isStage)
    // An iPhone is turned to look at the Mac.
    .onChange(of: height == .compact && mac.isConnected, initial: true) { _, looks in
      if looks, mac.screen.phase == .off { mac.showScreen() }
    }
    .onChange(of: mac.screen.phase == .off) { _, isOff in if isOff { touches = false } }
    .onChange(of: mac.isCalling || mac.screen.phase == .live, initial: true) { _, inUse in
      UIApplication.shared.isIdleTimerDisabled = inUse
    }
    .sheet(isPresented: $showsSettings) { SettingsView(mac: mac) }
    .modifier(Feedback(mac: mac))
  }
}

/// Keeps the shape of the Mac's screen, or takes all the room without one. `aspectRatio(nil)` isn't
/// that: it keeps the shape the view would have by itself.
private struct Shaped: ViewModifier {
  let ratio: CGFloat?
  func body(content: Content) -> some View { Frame(ratio: ratio) { content } }
  private struct Frame: Layout {
    let ratio: CGFloat?
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
      guard let ratio else { return proposal.replacingUnspecifiedDimensions(by: CGSize(width: 320, height: 200)) }
      let width = min(proposal.width ?? .infinity, (proposal.height ?? .infinity) * ratio)
      return width.isFinite ? CGSize(width: width, height: width / ratio) : CGSize(width: 320, height: 320 / ratio)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
      for view in subviews { view.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size)) }
    }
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
        Notices(mac: mac)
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
/// What the person should know before going on.
struct Notices: View {
  let mac: Mac
  var body: some View {
    if let notice = mac.notice {
      Banner(text: Text(notice), symbol: "exclamationmark.circle") { mac.notice = nil }
    }
    if mac.isLocked, mac.isConnected {
      Banner(text: Text("Your Mac is locked. Swoop can answer, but it can’t click or type until you unlock it."), symbol: "lock")
    }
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
