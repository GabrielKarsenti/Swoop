import SwiftUI

#if canImport(Policy)
  import Policy
#endif

// How Swoop looks, in one place for the Mac, the iPhone and the iPad. The icon is a white paper plane
// in a blue sky, and so is the app: the sky behind everything says what Swoop is doing, words sit on
// plain cards, and glass is only for what can be pressed.

// MARK: Colors

extension Color {
  /// One color for each appearance, written like 0x1473E6.
  init(light: UInt32, dark: UInt32, opacity: (light: Double, dark: Double) = (1, 1)) {
    #if canImport(UIKit)
      self.init(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: dark, opacity.dark) : UIColor(hex: light, opacity.light) })
    #else
      self.init(
        nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(hex: dark, opacity.dark) : NSColor(hex: light, opacity.light) })
    #endif
  }

  /// Swoop's blue, for data, links and small signs. Lighter in the dark.
  static let swoop = Color(light: 0x1473E6, dark: 0x4AA6FA)
  // Under white signs and words, so these stay deep in both appearances.
  static let swoopFill = Color(light: 0x1473E6, dark: 0x1E76E4)
  static let talkFill = Color(light: 0x1C944C, dark: 0x1F9A50)
  static let askFill = Color(light: 0xC26604, dark: 0xCF7008)
  static let restFill = Color(light: 0x6B7686, dark: 0x667182)
  static let nightFill = Color(light: 0x5A5BC4, dark: 0x6263CC)
  /// Less important words that stand on the sky itself. Gray would look dirty there.
  static let onSky = Color(light: 0x34506E, dark: 0xFFFFFF, opacity: (1, 0.76))
  /// The same on a card.
  static let onCard = Color(light: 0x0B1420, dark: 0xFFFFFF, opacity: (0.68, 0.72))
  /// Something isn't right. Darker than the system's red, which is too weak on a light sky.
  static let wrong = Color(light: 0xB3261E, dark: 0xFFA199)
  /// Words about something that waits for the person.
  static let ask = Color(light: 0x964B00, dark: 0xFFB868)
  /// Under words. A little of the sky comes through.
  static let card = Color(light: 0xFFFFFF, dark: 0xFFFFFF, opacity: (0.74, 0.09))
}
#if canImport(UIKit)
  private typealias SystemColor = UIColor
#else
  private typealias SystemColor = NSColor
#endif
extension SystemColor {
  fileprivate convenience init(hex: UInt32, _ alpha: Double) {
    self.init(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255, alpha: alpha)
  }
}
extension CGFloat {
  /// How round a card is, in both apps.
  static let cardCorner: CGFloat = 20
}

// MARK: What is going on

/// What Swoop is doing, as something to see: a color of the sky, a sign and its fill.
enum Mood: CaseIterable, Hashable {
  case ready, listening, working, asking, watching, paused, asleep, searching

  init(_ doing: Doing) {
    switch doing {
    case .working: self = .working
    case .asking: self = .asking
    case .watching: self = .watching
    case .paused: self = .paused
    case .idle, .closed: self = .ready
    }
  }
  var symbol: String {
    switch self {
    case .ready: return "paperplane.fill"
    case .listening: return "waveform"
    case .working: return "ellipsis"
    case .asking: return "exclamationmark"
    case .watching: return "eye.fill"
    case .paused: return "pause.fill"
    case .asleep: return "moon.fill"
    case .searching: return "wifi"
    }
  }
  var fill: Color {
    switch self {
    case .ready, .working: return .swoopFill
    case .listening, .watching: return .talkFill
    case .asking: return .askFill
    case .paused, .searching: return .restFill
    case .asleep: return .nightFill
    }
  }
  /// From the top of the sky down to the horizon.
  fileprivate var sky: [Color] {
    switch self {
    case .ready, .watching: return Self.clear
    case .working: return Self.deep
    case .listening: return Self.lagoon
    case .asking: return Self.sunrise
    case .paused, .searching: return Self.overcast
    case .asleep: return Self.night
    }
  }
  private static let clear = [Color(light: 0xA9D3FB, dark: 0x0F3A66), Color(light: 0xD6EAFD, dark: 0x0B2340), Color(light: 0xF4F9FE, dark: 0x060D17)]
  private static let deep = [Color(light: 0x86BFFA, dark: 0x124A86), Color(light: 0xC2DEFC, dark: 0x0C2C52), Color(light: 0xF1F7FE, dark: 0x060E1A)]
  private static let lagoon = [Color(light: 0x93DFD6, dark: 0x0B5650), Color(light: 0xCDF1EC, dark: 0x08312F), Color(light: 0xF3FBFA, dark: 0x051312)]
  private static let sunrise = [Color(light: 0xFFCF99, dark: 0x8A4F22), Color(light: 0xFFE6CB, dark: 0x3A2838), Color(light: 0xFFF8EF, dark: 0x0C0E1A)]
  private static let overcast = [Color(light: 0xC6CDDA, dark: 0x2C3442), Color(light: 0xE2E6ED, dark: 0x1A1F28), Color(light: 0xF6F7F9, dark: 0x0B0D11)]
  private static let night = [Color(light: 0xB0B1E4, dark: 0x25265E), Color(light: 0xD6D5F1, dark: 0x151638), Color(light: 0xF5F4FC, dark: 0x080815)]
}

/// Behind everything. It turns to what Swoop is doing, so that can be seen from across a room.
struct Sky: View {
  var mood = Mood.ready
  @Environment(\.colorSchemeContrast) private var contrast
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  var body: some View {
    let colors = mood.sky
    ZStack {
      Color(light: 0xFFFFFF, dark: 0x000000)
      ZStack {
        LinearGradient(
          stops: [.init(color: colors[0], location: 0), .init(color: colors[1], location: 0.4), .init(color: colors[2], location: 0.85)], startPoint: .top, endPoint: .bottom)
        // Where the light comes from, as on the icon.
        RadialGradient(colors: [.white.opacity(0.5), .white.opacity(0)], center: UnitPoint(x: 0.92, y: 0), startRadius: 0, endRadius: 380)
          .blendMode(.softLight)
      }
      // Asked for more contrast, the words matter more than the weather.
      .opacity(contrast == .increased ? 0.3 : 1)
    }
    .animation(reduceMotion ? nil : .smooth(duration: 0.6), value: mood)
    .accessibilityHidden(true)
  }
}
/// The sky of the icon itself, for the few places where the plane flies.
struct IconSky: View {
  var body: some View {
    LinearGradient(colors: [Color(light: 0x1138B4, dark: 0x0D2C8E), Color(light: 0x1C9DF0, dark: 0x1682CC)], startPoint: .bottomLeading, endPoint: .topTrailing)
      .accessibilityHidden(true)
  }
}

// MARK: Pieces

/// The sign for what Swoop is doing.
struct MoodBadge: View {
  let mood: Mood
  var side = 40.0
  var body: some View {
    Image(systemName: mood.symbol)
      .font(.system(size: side * 0.42, weight: .bold))
      .contentTransition(.symbolEffect(.replace))
      .foregroundStyle(.white)
      // The plane points up and to the right, so its middle isn't where it looks to be.
      .offset(x: mood == .ready ? -side * 0.02 : 0, y: mood == .ready ? side * 0.02 : 0)
      .frame(width: side, height: side)
      .background(mood.fill.gradient, in: .circle)
      .animation(.smooth(duration: 0.25), value: mood)
      .accessibilityHidden(true)
  }
}

/// Which Mac it is and what Swoop is doing there, at the top of the first screen.
struct MoodHeader<Status: View>: View {
  let mood: Mood
  let name: String
  /// What it is about, in a few words.
  var line = ""
  /// Off where the badge stands somewhere else.
  var hasBadge = true
  @ViewBuilder let status: Status
  var body: some View {
    HStack(spacing: 12) {
      if hasBadge { MoodBadge(mood: mood, side: 44) }
      VStack(alignment: .leading, spacing: 2) {
        Text(name).font(.title3.bold()).lineLimit(1).minimumScaleFactor(0.8)
        status.font(.subheadline).foregroundStyle(Color.onSky)
        if !line.isEmpty { Text(line).font(.footnote).foregroundStyle(Color.onSky).lineLimit(2) }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }
}

/// Before anything was asked: what it could be.
struct Examples: View {
  let title: LocalizedStringKey
  /// From what they work on.
  var ideas = [Idea]()
  /// Nil where they are only to read.
  var use: ((String) -> Void)?
  private static let usual = [
    Idea(symbol: "calendar", text: String(localized: "What’s on my calendar today?")),
    Idea(symbol: "arrow.down.circle", text: String(localized: "Open my newest download")),
    Idea(symbol: "message", text: String(localized: "Is anything waiting for me in Messages?")),
  ]
  /// Their own first. The usual ones fill up to three.
  private var all: [Idea] { Array((ideas + Self.usual).prefix(3)) }
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(title).font(.subheadline).foregroundStyle(Color.onSky).padding(.horizontal, 4)
      VStack(spacing: 0) {
        ForEach(all) { example in
          if let use {
            Button { use(example.text) } label: { row(example) }.buttonStyle(.plain)
          } else {
            row(example)
          }
          if example.id != all.last?.id { Divider().padding(.leading, 58) }
        }
      }
      .card()
    }
  }
  private func row(_ example: Idea) -> some View {
    HStack(spacing: 14) {
      Image(systemName: example.symbol).font(.title3).foregroundStyle(Color.swoop).frame(width: 28).accessibilityHidden(true)
      Text(example.text).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(.horizontal, 16).padding(.vertical, 12).frame(minHeight: 50).contentShape(.rect)
  }
}

/// What came of a request, under it. The sign says at a glance whether it worked.
struct ReplyCard<Content: View>: View {
  enum State { case working, answered, failed }
  let state: State
  @ViewBuilder let content: Content
  @ScaledMetric(relativeTo: .callout) private var side = 20.0
  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 10) {
      Group {
        switch state {
        // It has no baseline of its own, so it is lined up with the middle of the first line.
        case .working: ProgressView().controlSize(.small).alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + side * 0.3 }
        case .answered: Image(systemName: "paperplane.fill").foregroundStyle(Color.swoop).accessibilityLabel("Swoop answered")
        case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.askFill).accessibilityLabel("Swoop couldn’t do it")
        }
      }
      .font(.callout).frame(width: side)
      content.frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(14).card()
  }
}

/// How much is left of a plan.
struct LimitMeter: View {
  let limit: PlanLimit
  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      LabeledContent(limit.title) { Text("\(limit.left)% left").monospacedDigit().foregroundStyle(Color.onCard) }
      // Not a ProgressView: a Mac turns those gray in every window but the front one.
      Capsule().fill(Color.primary.opacity(0.12)).frame(height: 5)
        .overlay(alignment: .leading) {
          GeometryReader { bar in
            Capsule().fill(limit.left < 10 ? Color.orange : .swoop).frame(width: max(5, bar.size.width * min(1, Double(limit.left) / 100)))
          }
        }
        .accessibilityHidden(true)
      if let resets = limit.resets {
        Text("Starts over \(resets, format: .dateTime.weekday(.wide).hour().minute())").font(.footnote).foregroundStyle(Color.onCard)
      }
    }
  }
}

extension View {
  /// A plain surface for words, not for buttons that float.
  func card() -> some View { background(Color.card, in: .rect(cornerRadius: .cardCorner, style: .continuous)) }
  /// Lets the sky show behind a form, a list or a page.
  func onSky(_ mood: Mood = .ready) -> some View {
    scrollContentBackground(.hidden).background { Sky(mood: mood).ignoresSafeArea() }
  }
}

/// The plane at the end of its swoop. It flies in once and then stays.
struct Swoosh: View {
  var color = Color.white
  @State private var way = 0.0
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  var body: some View {
    Flight(way: reduceMotion ? 1 : way, color: color)
      .onAppear { withAnimation(.smooth(duration: 1.1)) { way = 1 } }
      .accessibilityHidden(true)
  }
}
private struct Flight: View, Animatable {
  /// How far it has come, from 0 to 1.
  nonisolated var way: Double
  let color: Color
  nonisolated var animatableData: Double {
    get { way }
    set { way = newValue }
  }
  var body: some View {
    Canvas { context, size in
      let points = [CGPoint(x: -0.02, y: 0.52), CGPoint(x: 0.26, y: 1.12), CGPoint(x: 0.52, y: 0.98), CGPoint(x: 0.72, y: 0.36)]
        .map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
      var line = Path()
      line.move(to: points[0])
      line.addCurve(to: points[3], control1: points[1], control2: points[2])
      let done = min(1, max(0.02, way))
      let flown = line.trimmedPath(from: 0, to: done)
      let end = flown.currentPoint ?? points[0]
      let before = line.trimmedPath(from: 0, to: max(0.01, done - 0.03)).currentPoint ?? points[0]
      context.stroke(
        flown, with: .linearGradient(Gradient(colors: [color.opacity(0), color.opacity(0.75)]), startPoint: points[0], endPoint: end),
        style: StrokeStyle(lineWidth: 3, lineCap: .round))
      let plane = min(size.height * 0.42, 56)
      let angle = atan2(end.y - before.y, end.x - before.x)
      context.translateBy(x: end.x + cos(angle) * plane * 0.42, y: end.y + sin(angle) * plane * 0.42)
      // The sign itself already points up and to the right.
      context.rotate(by: .radians(angle + .pi / 4))
      context.draw(context.resolve(Text(Image(systemName: "paperplane.fill")).font(.system(size: plane)).foregroundStyle(color)), at: .zero)
    }
  }
}
