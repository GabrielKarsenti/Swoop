import SwiftUI

/// The Mac's screen, what was said, and the controls at the thumb. On an iPhone they are stacked. On its
/// side it has the Mac left and the conversation right, and the Mac's screen takes all of it once it shows.
/// A wide iPad always shows the screen beside the conversation.
struct HomeView: View {
  let mac: Mac
  @Environment(\.verticalSizeClass) private var height
  @Environment(\.horizontalSizeClass) private var width
  @State private var isWide = false
  @State private var isExpanded = false
  @State private var showsControls = true
  @State private var showsSettings = false
  @State private var showsMac = false
  @State private var draft = ""
  @State private var zoom = ScreenZoom()
  @AppStorage("fillsScreen") private var fillsScreen = false
  /// Taps press the Mac. Off again each time the screen is, so nobody presses something by accident.
  @State private var touches = false
  /// The keyboard is up and types on the Mac.
  @State private var isKeying = false
  /// A request is being typed over the full screen.
  @State private var isAsking = false
  /// How much what is typed in takes at the bottom, and notices at the top.
  @State private var typing = 62.0
  @State private var notices = 0.0
  private var isStage: Bool { height == .compact ? mac.screen.phase == .live : isExpanded }
  /// An iPhone on its side, before the Mac's screen is there to fill it.
  private var isFlat: Bool { height == .compact && !isStage }
  /// Upright, a filled iPhone would show only a slice of the Mac.
  private var canFill: Bool { isStage && (height == .compact || width == .regular) }
  /// Where the buttons are over the screen.
  private var margin: UIEdgeInsets {
    guard isStage else { return .zero }
    // Then only what is typed in is over the screen.
    if isKeying, isWide { return UIEdgeInsets(top: 0, left: 0, bottom: typing + 10, right: 0) }
    if isLifted { return UIEdgeInsets(top: notices > 0 ? notices + 28 : 8, left: 0, bottom: typing + 24, right: 0) }
    return height == .compact ? UIEdgeInsets(top: 0, left: 64, bottom: 0, right: 64) : UIEdgeInsets(top: 84, left: 0, bottom: 84, right: 0)
  }
  /// Something is being typed, so the picture goes up, clear of the keyboard and of the field. Only
  /// upright: sideways there is no room above the keyboard, so it stays where it is.
  private var isLifted: Bool { isStage && !isWide && (isKeying || isAsking || mac.password != nil) }
  private var isSide: Bool { !isStage && !isFlat && isWide && width == .regular }
  private var corner: CGFloat {
    if isStage { return 0 }
    return mac.screen.phase == .live ? 10 : .cardCorner
  }
  private var shade: Color { Color.black.opacity(isStage ? 0 : 0.18) }
  var body: some View {
    // One layout that changes, so the picture goes on while the device turns.
    let layout = isSide || isFlat ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
    layout {
      if !isStage, !isSide, !isFlat { header }
      ScreenPane(
        screen: mac.screen, zoom: zoom, canShow: mac.isConnected, canZoom: isStage || isSide,
        fills: fillsScreen && canFill, touches: touches && (isStage || isSide), takesFingers: mac.takesFingers, margin: margin, isLifted: isLifted,
        show: mac.showScreen,
        tap: { withAnimation(.smooth) { if isStage { showsControls.toggle() } else { isExpanded = true } } },
        leave: isStage && height != .compact ? { isExpanded = false } : nil
      )
      .modifier(Shaped(ratio: isStage ? nil : mac.screen.size.width / mac.screen.size.height))
      // Small corners while the Mac is in there, so its own menus aren't cut.
      .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
      .shadow(color: shade, radius: 14, y: 8)
      .overlay(alignment: .topTrailing) {
        if !isStage, !isSide, mac.screen.phase == .live { HideButton(hide: mac.hideScreen) }
      }
      .safeAreaInset(edge: .top, spacing: 0) { if isFlat { header.padding(.horizontal, -16) } }
      .safeAreaInset(edge: .bottom, spacing: isSide ? 16 : 0) {
        if isSide, isKeying {
          KeyBar(mac: mac, isKeying: $isKeying)
        } else if isSide, mac.screen.phase == .live {
          HStack(spacing: 12) {
            TouchToggle(touches: $touches)
            if touches, mac.takesKeys { KeysToggle(isKeying: $isKeying) }
            if touches, mac.takesFingers { HeldKeys(screen: mac.screen) }
            ZoomButtons(zoom: zoom, isUpright: false)
            RoundToggle(title: "Full Screen", symbol: "arrow.up.left.and.arrow.down.right", isOn: false) { withAnimation(.smooth) { isExpanded = true } }
            RoundToggle(title: "Hide Mac Screen", symbol: "xmark", isOn: false, action: mac.hideScreen)
          }
        }
      }
      .padding(.horizontal, isStage ? 0 : 16)
      .frame(maxWidth: isFlat ? 360 : .infinity, maxHeight: isStage || isSide || isFlat ? .infinity : nil, alignment: isFlat ? .top : .center)
      // The keyboard only takes room from the conversation then.
      .ignoresSafeArea(.keyboard, edges: isFlat ? .bottom : [])
      .ignoresSafeArea(isWide && !isKeying ? .all : .container, edges: isStage ? .all : [])
      // Below the buttons at the top, which stay inside the safe area. Not while the picture is up there.
      .overlay(alignment: .top) {
        if mac.takesFingers {
          HandHint(isOn: touches && (isStage || isSide) && !isLifted, isCloser: zoom.isCloser).padding(.top, isStage && height != .compact ? 96 : 20)
        }
      }
      .layoutPriority(isSide || isFlat ? 0 : 1)
      if !isStage {
        VStack(spacing: 0) {
          if isSide { header }
          Conversation(mac: mac, draft: $draft)
          Dock(mac: mac, draft: $draft, isFlat: isFlat)
        }
        .frame(minWidth: isSide ? 360 : nil, maxWidth: isSide ? 400 : .infinity)
      }
    }
    .background {
      // Measured behind the keyboard too, which can leave an upright iPad wider than tall.
      Sky(mood: mood)
        .onGeometryChange(for: Bool.self) { $0.size.width > $0.size.height } action: { isWide = $0 }
        .ignoresSafeArea()
    }
    .overlay {
      if isStage {
        Stage(
          mac: mac, zoom: zoom, isExpanded: $isExpanded, showsControls: $showsControls, fills: $fillsScreen, touches: $touches, isKeying: $isKeying,
          isTyping: $isAsking, draft: $draft, typing: $typing, notices: $notices,
          isSideways: height == .compact, canFill: canFill)
      }
    }
    .statusBarHidden(isStage)
    .persistentSystemOverlays(isStage ? .hidden : .automatic)
    // A finger that starts at the edge is meant for the Mac first.
    .defersSystemGestures(on: isStage && touches ? .all : [])
    .animation(.smooth(duration: 0.35), value: isStage)
    .onChange(of: isStage) { if !isStage { (isAsking, showsControls) = (false, true) } }
    // Leaving the app ends the sharing too, so they come back to the page with Show Mac Screen.
    .onChange(of: mac.screen.phase == .off) { _, isOff in if isOff { (touches, isExpanded) = (false, false) } }
    .onChange(of: touches && mac.screen.phase == .live && (isStage || isSide)) { _, canKey in if !canKey { isKeying = false } }
    .onChange(of: touches && !isKeying) { _, canHold in if !canHold { mac.screen.keys = [] } }
    .onChange(of: mac.voice != .off || mac.screen.phase == .live, initial: true) { _, inUse in
      UIApplication.shared.isIdleTimerDisabled = inUse
    }
    .onChange(of: mac.goes, initial: true) { _, place in
      guard let place else { return }
      showsSettings = false
      showsMac = [.mac, .limits, .chats].contains(place)
      if place == .home { mac.goes = nil }
    }
    .sheet(isPresented: $showsSettings) { SettingsView(mac: mac) }
    .sheet(isPresented: $showsMac) { CareView(mac: mac) }
    .modifier(Feedback(mac: mac))
  }
  /// One sign, one color of the sky, for the Mac and the microphone together.
  private var mood: Mood {
    if mac.isListening { return .listening }
    if mac.question != nil { return .asking }
    switch mac.phase {
    case .asleep: return .asleep
    case .looking, .trouble, .unpaired: return .searching
    case .connected: return Mood(mac.doing)
    }
  }
  private var header: some View {
    MacHeader(
      name: mac.name, mood: mood, phase: mac.phase, voice: mac.voice, isPaused: mac.isPaused, doing: mac.doing, line: isFlat ? "" : mac.line, isAwake: mac.isAwake, wake: mac.connect,
      care: mac.takesCare && mac.isConnected || mac.last != nil ? { showsMac = true } : nil, settings: { showsSettings = true })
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
      // The buttons themselves. While they talk, nothing else is felt.
      .sensoryFeedback(.impact, trigger: mac.isListening)
      .sensoryFeedback(.warning, trigger: mac.question?.id) { $1 != nil && !mac.isListening }
      .sensoryFeedback(.impact(weight: .light), trigger: mac.isBusy) { $0 && !$1 && !mac.isListening }
  }
}

private struct MacHeader: View {
  let name: String
  let mood: Mood
  let phase: Mac.Phase
  let voice: Mac.Voice
  let isPaused: Bool
  let doing: Doing
  let line: String
  let isAwake: Bool
  let wake: () -> Void
  /// Nil while there is no Mac to look after.
  let care: (() -> Void)?
  let settings: () -> Void
  @Environment(\.dynamicTypeSize) private var type
  /// As tall as the signs next to it.
  @ScaledMetric(relativeTo: .title3) private var moon = 22.0
  var body: some View {
    Group {
      if type.isAccessibilitySize {
        // Large words get the whole width, under the buttons.
        VStack(alignment: .leading, spacing: 8) {
          HStack(spacing: 12) {
            MoodBadge(mood: mood, side: 44)
            Spacer(minLength: 0)
            buttons
          }
          words(hasBadge: false)
        }
      } else {
        HStack(spacing: 12) {
          words(hasBadge: true)
          buttons
        }
      }
    }
    .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 16)
  }
  private func words(hasBadge: Bool) -> some View {
    MoodHeader(mood: mood, name: name, line: phase == .connected ? line : "", hasBadge: hasBadge) { MacStatus(phase: phase, voice: voice, isPaused: isPaused, doing: doing) }
  }
  private var buttons: some View {
    HStack(spacing: 12) {
      if phase == .asleep { Button("Wake", action: wake).buttonStyle(.glassProminent).tint(.swoopFill).controlSize(.large) }
      GlassEffectContainer(spacing: 8) {
        HStack(spacing: 8) {
          if let care {
            Button(action: care) { Moon(isOn: isAwake, size: moon).animation(.smooth, value: isAwake) }
              .accessibilityLabel("Your Mac").accessibilityValue(isAwake ? "Kept awake" : "")
          }
          Button("Settings", systemImage: "gearshape", action: settings)
        }
      }
      .labelStyle(.iconOnly).font(.title3).tint(.primary).buttonStyle(.glass).buttonBorderShape(.circle).controlSize(.large)
    }
  }
}
private struct MacStatus: View {
  let phase: Mac.Phase
  let voice: Mac.Voice
  let isPaused: Bool
  let doing: Doing
  /// The badge has the color and the sign, so this is only words.
  var body: some View {
    switch phase {
    case .connected where isPaused: Text("Something else uses the microphone")
    case .connected where voice == .opening: Text("One moment…")
    case .connected where voice == .listening: Text("Listening")
    case .connected: Text(doing == .idle ? "Ready" : doing.title).contentTransition(.opacity)
    case .asleep: Text("Asleep")
    case .trouble(let text): Text(text).foregroundStyle(Color.wrong)
    case .looking, .unpaired: Text("Looking for your Mac…")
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
          Examples(title: "Talk, or type something like", ideas: mac.ideas) { draft = $0 }
        } else {
          ForEach(mac.turns) { TurnView(turn: $0) }
        }
      }
      .frame(maxWidth: 720, alignment: .leading)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 16).padding(.vertical, 20)
    }
    .defaultScrollAnchor(mac.turns.isEmpty ? .top : .bottom)
    // A few answers start under the picture, not at the far end.
    .defaultScrollAnchor(.top, for: .alignment)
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
      Banner(
        text: Text("Your Mac is locked. Swoop can answer, but it can’t click or type until you unlock it."), symbol: "lock",
        unlock: mac.takesCare && mac.password == nil ? { mac.askPassword() } : nil)
    }
  }
}
private struct Banner: View {
  let text: Text
  let symbol: String
  var close: (() -> Void)?
  var unlock: (() -> Void)?
  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 10) {
      Image(systemName: symbol).foregroundStyle(Color.askFill)
      text.font(.callout).frame(maxWidth: .infinity, alignment: .leading)
      if let unlock { Button("Unlock", action: unlock).font(.callout.bold()) }
      if let close {
        Button("Dismiss", systemImage: "xmark", action: close).labelStyle(.iconOnly).font(.footnote.bold()).foregroundStyle(Color.onCard)
      }
    }
    .padding(14)
    .card()
  }
}
private struct TurnView: View {
  let turn: Turn
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(turn.clean.isEmpty ? turn.request : turn.clean).font(.headline).contentTransition(.opacity).textSelection(.enabled).padding(.horizontal, 4)
      // Nothing came back yet, so there is nothing to put on a card.
      if turn.isBusy || !turn.answer.isEmpty || !turn.status.isEmpty {
        ReplyCard(state: turn.isBusy ? .working : turn.hasFailed ? .failed : .answered) {
          if !turn.isBusy, !turn.hasFailed, !turn.answer.isEmpty {
            AnswerText(text: turn.answer)
          } else {
            Text(turn.status).foregroundStyle(turn.isBusy ? Color.onCard : .primary).contentTransition(.opacity)
          }
        }
      }
    }
    .animation(.smooth, value: turn.status)
    .animation(.smooth, value: turn.clean)
  }
}
/// A form over the sky, with its rows on the same cards as the rest.
struct SkyForm<Content: View>: View {
  @ViewBuilder let content: Content
  var body: some View { Form { Group { content }.listRowBackground(Color.card) }.scrollDismissesKeyboard(.immediately).onSky() }
}
/// Closes a sheet.
struct DoneButton: View {
  @Environment(\.dismiss) private var dismiss
  var body: some View { Button("Done", systemImage: "checkmark") { dismiss() }.tint(.swoopFill) }
}
struct AnswerText: View {
  let text: String
  var body: some View {
    Text((try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text))
      .textSelection(.enabled)
  }
}
