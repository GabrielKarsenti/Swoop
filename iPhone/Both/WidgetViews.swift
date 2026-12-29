import AppIntents
import SwiftUI
import WidgetKit

// What the widgets show. The data is small and may be old, so each one says from when it is once that matters.

/// How the Mac was at the time of one entry.
struct Look {
  var glance: Glance?
  var now = Date.now
  /// The last try didn't reach it.
  var isLost = false

  /// The rule, unless its time is over by now.
  var rule: AwakeRule? { glance?.rule.flatMap { $0.until.map { $0 > now } ?? true ? $0 : nil } }
  var isAwake: Bool { rule != nil }
  var name: String { glance?.mac ?? String(localized: "Your Mac") }
  var isOld: Bool { glance.map { now.timeIntervalSince($0.at) > 45 * 60 } ?? false }
  var working: Int { glance?.jobs.count { $0.state == .working } ?? 0 }
  var waiting: Int { glance?.jobs.count { $0.state == .waiting } ?? 0 }
  /// The one with the least left, of a plan or of all.
  func tightest(_ plan: AwakeRule.Plan? = nil) -> UsageReport.Window? {
    glance?.windows.filter { plan == nil || $0.plan == plan }.min { $0.left(at: now) < $1.left(at: now) }
  }
}

private struct AsOf: View {
  let look: Look
  var body: some View {
    if let glance = look.glance, look.isOld || look.isLost {
      Text("As of \(glance.at, format: .dateTime.hour().minute())").font(.caption2).foregroundStyle(Color.onSky).lineLimit(1)
    }
  }
}
/// Before a Mac is paired, or before it said anything.
private struct Nothing: View {
  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      MoodBadge(mood: .searching, side: 32)
      Spacer(minLength: 0)
      Text("Open Swoop to connect your Mac").font(.footnote.weight(.medium))
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
  }
}

// MARK: The Mac

struct MacGlance: View {
  let look: Look
  let family: WidgetFamily
  private var story: String {
    if let rule = look.rule {
      if let until = rule.until { return String(localized: "Awake until \(until, format: .dateTime.hour().minute())") }
      return rule.whenDone ? String(localized: "Awake until chats are done") : String(localized: "Awake")
    }
    return look.glance?.isAsleep == true ? String(localized: "Asleep") : String(localized: "May sleep")
  }
  var body: some View {
    switch family {
    case .accessoryInline: Label(story, systemImage: look.isAwake ? "sun.max.fill" : "moon.fill")
    case .accessoryCircular: circle
    case .accessoryRectangular:
      HStack(spacing: 8) {
        Moon(isOn: look.isAwake, size: 26, tint: .primary)
        VStack(alignment: .leading, spacing: 0) {
          Text(look.name).font(.headline).lineLimit(1)
          Text(story).lineLimit(1).minimumScaleFactor(0.8)
          if let battery = look.glance?.battery { Text("Battery \(battery)%").foregroundStyle(.secondary) }
        }
        .font(.footnote)
        .frame(maxWidth: .infinity, alignment: .leading)
      }
    default:
      if look.glance == nil {
        Nothing()
      } else if family == .systemMedium {
        HStack(alignment: .top, spacing: 16) {
          card
          VStack(alignment: .leading, spacing: 10) {
            battery
            if let tight = look.tightest() { LabeledLine(symbol: "gauge.with.dots.needle.33percent", text: String(localized: "\(tight.plan.title): \(Int(tight.left(at: look.now)))% left")) }
            LabeledLine(symbol: "bubble.left.and.bubble.right", text: ChatsGlance.story(look))
            Spacer(minLength: 0)
            AsOf(look: look)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
      } else {
        card
      }
    }
  }
  private var card: some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack(alignment: .top) {
        Moon(isOn: look.isAwake, size: 30)
        Spacer()
        if family == .systemSmall { battery }
      }
      Spacer(minLength: 0)
      Text(look.name).font(.caption).foregroundStyle(Color.onSky).lineLimit(1)
      Text(story).font(.subheadline.weight(.semibold)).lineLimit(2).minimumScaleFactor(0.85)
      if family == .systemSmall { AsOf(look: look) }
      Button(intent: SetNoctal(!look.isAwake)) {
        Text(look.isAwake ? "Let It Sleep" : "Keep Awake").font(.footnote.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity)
      }
      .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).tint(look.isAwake ? .nightFill : .swoopFill)
      .padding(.top, 4)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
  }
  @ViewBuilder private var battery: some View {
    if let level = look.glance?.battery {
      let isCharging = look.glance?.isCharging == true
      HStack(spacing: 3) {
        Image(systemName: isCharging ? "battery.100percent.bolt" : level <= 20 ? "battery.25percent" : level < 70 ? "battery.50percent" : "battery.100percent")
        Text("\(level)%").monospacedDigit()
      }
      .font(.caption.weight(.medium)).foregroundStyle(level <= 20 && !isCharging ? Color.wrong : .onSky)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(isCharging ? "Battery \(level)%, charging" : "Battery \(level)%")
    }
  }
  private var circle: some View {
    Gauge(value: Double(look.glance?.battery ?? 0), in: 0...100) {
      Text("Mac battery")
    } currentValueLabel: {
      Moon(isOn: look.isAwake, size: 22, tint: .primary)
    }
    .gaugeStyle(.accessoryCircularCapacity)
    .accessibilityLabel(story)
    .accessibilityValue(look.glance?.battery.map { "Battery \($0)%" } ?? "")
  }
}
private struct LabeledLine: View {
  let symbol: String
  let text: String
  var body: some View {
    HStack(spacing: 6) {
      Image(systemName: symbol).foregroundStyle(Color.swoop).frame(width: 18).accessibilityHidden(true)
      Text(text).lineLimit(1).minimumScaleFactor(0.8)
    }
    .font(.caption)
  }
}

// MARK: Limits

struct LimitsGlance: View {
  let look: Look
  let family: WidgetFamily
  let plans: [AwakeRule.Plan]
  private var windows: [UsageReport.Window] { plans.flatMap { look.glance?.windows(of: $0) ?? [] } }
  private var tightest: UsageReport.Window? { plans.compactMap { look.tightest($0) }.min { $0.left(at: look.now) < $1.left(at: look.now) } }
  var body: some View {
    switch family {
    case .accessoryInline:
      if let tightest { Text("\(tightest.plan.title) \(left(tightest))% left") } else { Text("No limits yet") }
    case .accessoryCircular:
      if let tightest {
        Gauge(value: tightest.left(at: look.now), in: 0...100) {
          Text(tightest.plan.title)
        } currentValueLabel: {
          Text("\(left(tightest))")
        }
        .gaugeStyle(.accessoryCircular)
        .accessibilityLabel("\(tightest.plan.title), \(tightest.title)")
        .accessibilityValue("\(left(tightest))% left")
      } else {
        Image(systemName: "gauge.with.dots.needle.33percent")
      }
    case .accessoryRectangular:
      VStack(alignment: .leading, spacing: 3) {
        if windows.isEmpty { Text("No limits yet") }
        // The tightest two matter, in the order of the plans.
        ForEach(tight(2)) { window in
          HStack {
            Text("\(window.plan.title), \(window.title)").lineLimit(1)
            Spacer(minLength: 4)
            Text("\(left(window))%").monospacedDigit().fontWeight(.semibold)
          }
          .font(.caption)
          ProgressView(value: window.left(at: look.now), total: 100)
        }
      }
    default:
      if look.glance == nil {
        Nothing()
      } else if windows.isEmpty {
        Text("No limits yet. Use Claude or Codex on your Mac first.").font(.footnote).foregroundStyle(Color.onSky)
      } else if family == .systemMedium, plans.count > 1 {
        VStack(alignment: .leading, spacing: 6) {
          HStack(alignment: .top, spacing: 20) { ForEach(plans, id: \.self) { plan in column(plan) } }
          Spacer(minLength: 0)
          AsOf(look: look)
        }
      } else if plans.count > 1 {
        VStack(alignment: .leading, spacing: 8) {
          ForEach(plans, id: \.self) { plan in if let window = look.tightest(plan) { Bar(window: window, now: look.now, name: plan.title, showsReset: true) } }
          Spacer(minLength: 0)
          AsOf(look: look)
        }
      } else {
        VStack(alignment: .leading, spacing: 6) {
          column(plans[0])
          Spacer(minLength: 0)
          AsOf(look: look)
        }
      }
    }
  }
  private func left(_ window: UsageReport.Window) -> Int { Int(window.left(at: look.now).rounded()) }
  private func tight(_ count: Int) -> [UsageReport.Window] {
    let few = Set(windows.sorted { $0.left(at: look.now) < $1.left(at: look.now) }.prefix(count).map(\.id))
    return windows.filter { few.contains($0.id) }
  }
  private func column(_ plan: AwakeRule.Plan) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(plan.title).font(.subheadline.weight(.semibold))
      ForEach((look.glance?.windows(of: plan) ?? []).prefix(2)) { Bar(window: $0, now: look.now, name: $0.title, showsReset: true) }
      if look.glance?.windows(of: plan).isEmpty != false { Text("Nothing read yet").font(.caption).foregroundStyle(Color.onSky) }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}
private struct Bar: View {
  let window: UsageReport.Window
  let now: Date
  let name: String
  let showsReset: Bool
  private var left: Double { window.left(at: now) }
  var body: some View {
    VStack(alignment: .leading, spacing: 3) {
      HStack {
        Text(name).lineLimit(1)
        Spacer(minLength: 4)
        Text("\(Int(left.rounded()))%").monospacedDigit().fontWeight(.semibold)
      }
      .font(.caption)
      Capsule().fill(Color.primary.opacity(0.14)).frame(height: 5)
        .overlay(alignment: .leading) {
          GeometryReader { bar in
            Capsule().fill(left < 10 ? Color.orange : .swoop).frame(width: max(5, bar.size.width * left / 100)).widgetAccentable()
          }
        }
        .accessibilityHidden(true)
      if showsReset, let resets = window.resets, resets > now {
        let isToday = Calendar.current.isDate(resets, inSameDayAs: now)
        Text("Resets \(resets, format: isToday ? .dateTime.hour().minute() : .dateTime.weekday(.abbreviated).hour().minute())")
          .font(.caption2).foregroundStyle(Color.onSky).lineLimit(1).minimumScaleFactor(0.8)
      }
    }
    .accessibilityElement(children: .combine)
  }
}

// MARK: Chats

struct ChatsGlance: View {
  let look: Look
  let family: WidgetFamily
  static func story(_ look: Look) -> String {
    if look.waiting > 0 { return look.waiting == 1 ? String(localized: "1 chat needs you") : String(localized: "\(look.waiting) chats need you") }
    if look.working > 0 { return look.working == 1 ? String(localized: "1 chat is working") : String(localized: "\(look.working) chats are working") }
    return String(localized: "No chats working")
  }
  private func count(_ plan: AwakeRule.Plan, _ state: UsageReport.Job.State) -> Int { look.glance?.jobs.count { $0.plan == plan && $0.state == state } ?? 0 }
  var body: some View {
    switch family {
    case .accessoryInline: Label(Self.story(look), systemImage: "bubble.left.and.bubble.right.fill")
    case .accessoryCircular:
      ZStack {
        AccessoryWidgetBackground()
        VStack(spacing: 0) {
          Image(systemName: look.waiting > 0 ? "exclamationmark.bubble.fill" : "bubble.left.and.bubble.right.fill").font(.caption)
          Text("\(look.waiting > 0 ? look.waiting : look.working)").font(.title3.bold()).monospacedDigit()
        }
      }
      .accessibilityElement(children: .ignore).accessibilityLabel(Self.story(look))
    case .accessoryRectangular:
      VStack(alignment: .leading, spacing: 1) {
        Label("Claude and Codex", systemImage: "bubble.left.and.bubble.right.fill").font(.headline).lineLimit(1).minimumScaleFactor(0.8)
        Text("\(look.working) working")
        Text("\(look.waiting) waiting for you").fontWeight(look.waiting > 0 ? .semibold : .regular)
      }
      .font(.footnote).frame(maxWidth: .infinity, alignment: .leading)
    default:
      if look.glance == nil {
        Nothing()
      } else if family == .systemMedium {
        VStack(alignment: .leading, spacing: 10) {
          Text(Self.story(look)).font(.headline)
          ForEach(AwakeRule.Plan.allCases, id: \.self) { plan in
            HStack(spacing: 14) {
              Text(plan.title).font(.subheadline.weight(.medium)).frame(maxWidth: .infinity, alignment: .leading)
              tally(count(plan, .working), "working", .swoop)
              tally(count(plan, .waiting), "waiting", .ask)
              tally(count(plan, .finished), "done", .talkFill)
            }
          }
          Spacer(minLength: 0)
          AsOf(look: look)
        }
      } else {
        VStack(alignment: .leading, spacing: 4) {
          MoodBadge(mood: look.waiting > 0 ? .asking : look.working > 0 ? .working : .ready, side: 32)
          Spacer(minLength: 0)
          Text(Self.story(look)).font(.headline).lineLimit(2)
          if look.waiting > 0, look.working > 0 { Text("\(look.working) working").font(.caption).foregroundStyle(Color.onSky) }
          AsOf(look: look)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
      }
    }
  }
  private func tally(_ count: Int, _ word: LocalizedStringKey, _ color: Color) -> some View {
    VStack(spacing: 0) {
      Text("\(count)").font(.title3.bold()).monospacedDigit().foregroundStyle(count > 0 ? color : .secondary)
      Text(word).font(.caption2).foregroundStyle(Color.onSky)
    }
    .frame(minWidth: 50)
    .accessibilityElement(children: .combine)
  }
}

// MARK: Ask and talk

struct AskGlance: View {
  let family: WidgetFamily
  var body: some View {
    if family == .accessoryCircular {
      ZStack {
        AccessoryWidgetBackground()
        Image(systemName: "paperplane.fill").font(.title2)
      }
      .accessibilityElement(children: .ignore).accessibilityLabel("Ask Swoop")
    } else {
      VStack(spacing: 8) {
        big("Ask", "paperplane.fill", .swoopFill, AskSwoop())
        big("Talk", "mic.fill", .talkFill, CallMac())
      }
    }
  }
  private func big(_ title: LocalizedStringKey, _ symbol: String, _ color: Color, _ intent: some AppIntent) -> some View {
    Button(intent: intent) {
      Label(title, systemImage: symbol).font(.headline).foregroundStyle(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(color.gradient, in: .rect(cornerRadius: 16, style: .continuous))
    }
    .buttonStyle(.plain)
  }
}

// MARK: Live Activities

struct RequestCard: View {
  let mac: String
  let started: Date
  let state: RequestActivity.ContentState
  let isStale: Bool
  static func mood(_ state: RequestActivity.ContentState) -> Mood { state.isOver ? .ready : Mood(state.doing) }
  /// Without a word of what was asked.
  static func title(_ state: RequestActivity.ContentState, isStale: Bool = false) -> LocalizedStringKey {
    if state.isOver { return state.hasFailed ? "That didn’t work" : "Done" }
    if state.question != nil { return "Swoop needs your answer" }
    return isStale ? "Swoop goes on with it on your Mac" : state.doing == .paused ? "Paused" : "Swoop is working"
  }
  var body: some View {
    HStack(spacing: 12) {
      MoodBadge(mood: Self.mood(state), side: 40)
      VStack(alignment: .leading, spacing: 2) {
        Text(Self.title(state, isStale: isStale)).font(.headline).lineLimit(1).minimumScaleFactor(0.8)
        Text(state.isOpen && !words.isEmpty ? words : mac).font(.subheadline).foregroundStyle(Color.onSky).lineLimit(2)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      if !state.isOver {
        if let question = state.question {
          if state.isOpen, state.isYesNo { YesNo(question: question) }
        } else if !isStale {
          Text(started, style: .timer).font(.subheadline.monospacedDigit()).foregroundStyle(Color.onSky).multilineTextAlignment(.trailing).frame(width: 52)
          Button(intent: StopRequest()) { Image(systemName: "stop.fill").accessibilityLabel("Stop") }.buttonBorderShape(.circle).tint(.wrong)
        }
      }
    }
    .padding(16)
  }
  private var words: String { state.question == nil ? state.line : state.asks }
}
struct YesNo: View {
  let question: UUID
  var body: some View {
    HStack(spacing: 8) {
      Button(intent: SayNo(question)) { Text("No").font(.subheadline.weight(.semibold)) }.tint(.restFill)
      Button(intent: SayYes(question)) { Text("Yes").font(.subheadline.weight(.semibold)) }.buttonStyle(.borderedProminent).tint(.swoopFill)
    }
    .buttonBorderShape(.capsule)
  }
}

struct AwakeCard: View {
  let mac: String
  let state: AwakeActivity.ContentState
  let isStale: Bool
  /// Its time is over, whoever could have said so.
  private var isOver: Bool { isStale && state.until != nil }
  var body: some View {
    VStack(spacing: 10) {
      HStack(spacing: 12) {
        Moon(isOn: !isOver, size: 34)
        VStack(alignment: .leading, spacing: 2) {
          Text(isOver ? "\(mac) can sleep again" : "\(mac) stays awake").font(.headline).lineLimit(1).minimumScaleFactor(0.8)
          if !isOver { Text(state.story).font(.subheadline).foregroundStyle(Color.onSky).lineLimit(2) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        if let until = state.until, !isOver {
          Text(timerInterval: state.since...max(until, state.since), countsDown: true).font(.title3.monospacedDigit().weight(.semibold))
            .multilineTextAlignment(.trailing).frame(width: 84)
        }
      }
      if !isOver {
        HStack(spacing: 8) {
          AwakeButtons(hasTime: state.until != nil)
        }
      }
    }
    .padding(16)
  }
}
struct AwakeButtons: View {
  let hasTime: Bool
  var body: some View {
    Button(intent: SetNoctal(false)) { Text("Let It Sleep").frame(maxWidth: .infinity) }.tint(.nightFill)
    if hasTime { Button(intent: StayAwakeLonger()) { Text("One More Hour").frame(maxWidth: .infinity) }.tint(.swoop) }
  }
}
