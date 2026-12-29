import AppIntents
import SwiftUI
import WidgetKit

@main
struct SwoopWidgets: WidgetBundle {
  var body: some Widget {
    MacWidget()
    LimitsWidget()
    ChatsWidget()
    AskWidget()
    RequestLive()
    AwakeLive()
    NoctalControl()
    CallControl()
    AskControl()
  }
}

/// Asks the Mac when iOS says it is time, and tells what is new, because the app may not run for hours.
enum Watch {
  struct Entry: TimelineEntry {
    let date: Date
    var look: Look
    var plans = AwakeRule.Plan.allCases
  }
  static var sample: Look {
    var new = Glance()
    (new.mac, new.battery, new.rule) = ("Mac", 82, AwakeRule(until: .now.addingTimeInterval(5400)))
    new.windows = [
      .init(.claude, minutes: 300, used: 38, measured: .now, resets: .now.addingTimeInterval(7200)),
      .init(.claude, minutes: 10_080, used: 62, measured: .now, resets: .now.addingTimeInterval(200_000)),
      .init(.codex, minutes: 10_080, used: 21, measured: .now, resets: .now.addingTimeInterval(300_000)),
    ]
    new.jobs = [.init(id: "1", plan: .claude, title: "", state: .working, updated: .now), .init(id: "2", plan: .codex, title: "", state: .waiting, updated: .now)]
    return Look(glance: new)
  }
  static func now(isPreview: Bool) -> Look {
    let kept = Shelf.load()
    return isPreview && kept == nil ? sample : Look(glance: kept, isLost: Shelf.misses > 0)
  }
  static func timeline(_ plans: [AwakeRule.Plan] = AwakeRule.Plan.allCases) async -> Timeline<Entry> {
    var glance = Shelf.load()
    // Another widget or the app just asked.
    if glance.map({ Date.now.timeIntervalSince($0.at) > 60 }) ?? true, Shelf.glances, let new = try? await Courier.shared.look() {
      Shelf.save(new)
      await Herald.take(new)
      glance = new
    }
    let isLost = Shelf.misses > 0 && glance?.isAsleep != true
    // It changes by itself when Noctal ends, when a limit starts over and when this gets old.
    var times: Set<Date> = [.now]
    if let glance {
      times.formUnion(([glance.ends, glance.at.addingTimeInterval(46 * 60)] + glance.windows.map(\.resets)).compactMap(\.self).filter { $0 > .now && $0 < .now + 86_400 })
    }
    let entries = times.sorted().map { Entry(date: $0, look: Look(glance: glance, now: $0, isLost: isLost), plans: plans) }
    // Asking a Mac that sleeps is no use, and every look costs some of what iOS allows in a day.
    let pause: TimeInterval = Shelf.misses > 1 ? 2 * 3600 : 30 * 60
    return Timeline(entries: entries, policy: .after(.now + pause))
  }
}
struct Watcher: TimelineProvider {
  func placeholder(in context: Context) -> Watch.Entry { .init(date: .now, look: Watch.sample) }
  func getSnapshot(in context: Context, completion: @escaping (Watch.Entry) -> Void) { completion(.init(date: .now, look: Watch.now(isPreview: context.isPreview))) }
  func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<Watch.Entry>) -> Void) { Task { completion(await Watch.timeline()) } }
}

struct MacWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "Mac", provider: Watcher()) { entry in
      Frame(entry: entry, mood: entry.look.isAwake ? .ready : .asleep, place: .mac) { MacGlance(look: entry.look, family: $0) }
    }
    .configurationDisplayName("Mac")
    .description("Whether your Mac stays awake, with a button to change it.")
    .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
  }
}
struct ChatsWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "Chats", provider: Watcher()) { entry in
      Frame(entry: entry, mood: entry.look.waiting > 0 ? .asking : .ready, place: .chats) { ChatsGlance(look: entry.look, family: $0) }
    }
    .configurationDisplayName("Chats")
    .description("How many chats with Claude and Codex are working, and how many need you.")
    .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
  }
}

enum PlanChoice: String, AppEnum {
  case both, claude, codex
  static let typeDisplayRepresentation: TypeDisplayRepresentation = "Plan"
  static let caseDisplayRepresentations: [PlanChoice: DisplayRepresentation] = [.both: "Claude and Codex", .claude: "Claude", .codex: "Codex"]
  var plans: [AwakeRule.Plan] {
    switch self {
    case .both: AwakeRule.Plan.allCases
    case .claude: [.claude]
    case .codex: [.codex]
    }
  }
}
struct ChooseLimits: WidgetConfigurationIntent {
  static let title: LocalizedStringResource = "Limits"
  static let description = IntentDescription("Shows what is left of your plans.")
  @Parameter(title: "Show", default: .both) var plan: PlanChoice
}
struct LimitsWatcher: AppIntentTimelineProvider {
  func placeholder(in context: Context) -> Watch.Entry { .init(date: .now, look: Watch.sample) }
  func snapshot(for choice: ChooseLimits, in context: Context) async -> Watch.Entry {
    .init(date: .now, look: Watch.now(isPreview: context.isPreview), plans: choice.plan.plans)
  }
  func timeline(for choice: ChooseLimits, in context: Context) async -> Timeline<Watch.Entry> { await Watch.timeline(choice.plan.plans) }
}
struct LimitsWidget: Widget {
  var body: some WidgetConfiguration {
    AppIntentConfiguration(kind: "Limits", intent: ChooseLimits.self, provider: LimitsWatcher()) { entry in
      Frame(entry: entry, mood: .ready, place: .limits) { LimitsGlance(look: entry.look, family: $0, plans: entry.plans) }
    }
    .configurationDisplayName("Limits")
    .description("What is left of Claude and Codex, and when it starts over.")
    .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
  }
}

struct AskWidget: Widget {
  struct Still: TimelineProvider {
    struct Entry: TimelineEntry { let date: Date }
    func placeholder(in context: Context) -> Entry { Entry(date: .now) }
    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) { completion(Entry(date: .now)) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) { completion(Timeline(entries: [Entry(date: .now)], policy: .never)) }
  }
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "Ask", provider: Still()) { _ in AskFrame() }
      .configurationDisplayName("Ask or Talk")
      .description("Opens Swoop to type a request, or to say it.")
      .supportedFamilies([.systemSmall, .accessoryCircular])
  }
}
private struct AskFrame: View {
  @Environment(\.widgetFamily) private var family
  var body: some View {
    AskGlance(family: family).widgetURL(Place.ask.link).containerBackground(for: .widget) { Sky() }
  }
}
/// The sky behind it, and the page it opens.
private struct Frame<Content: View>: View {
  let entry: Watch.Entry
  let mood: Mood
  let place: Place
  @ViewBuilder let content: (WidgetFamily) -> Content
  @Environment(\.widgetFamily) private var family
  var body: some View {
    content(family).widgetURL(place.link).containerBackground(for: .widget) { Sky(mood: mood) }
  }
}

// MARK: Control Center

struct NoctalControl: ControlWidget {
  struct State: ControlValueProvider {
    let previewValue = false
    func currentValue() async throws -> Bool { Look(glance: Shelf.load()).isAwake }
  }
  var body: some ControlWidgetConfiguration {
    StaticControlConfiguration(kind: "Noctal", provider: State()) { isOn in
      ControlWidgetToggle("Noctal", isOn: isOn, action: SetNoctal()) { isOn in
        Label(isOn ? "Mac Stays Awake" : "Mac May Sleep", systemImage: isOn ? "sun.max.fill" : "moon.fill")
      }
      .tint(.yellow)
    }
    .displayName("Noctal")
    .description("Keeps your Mac awake, or lets it sleep.")
  }
}
struct CallControl: ControlWidget {
  var body: some ControlWidgetConfiguration {
    StaticControlConfiguration(kind: "Call") { ControlWidgetButton(action: CallMac()) { Label("Talk to Swoop", systemImage: "mic.fill") } }
      .displayName("Talk to Swoop")
      .description("Opens Swoop and listens.")
  }
}
struct AskControl: ControlWidget {
  var body: some ControlWidgetConfiguration {
    StaticControlConfiguration(kind: "AskSwoop") { ControlWidgetButton(action: AskSwoop()) { Label("Ask Swoop", systemImage: "paperplane.fill") } }
      .displayName("Ask Swoop")
      .description("Opens Swoop, ready to type.")
  }
}
