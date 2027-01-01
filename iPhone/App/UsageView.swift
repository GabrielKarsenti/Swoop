import Charts
import SwiftUI

extension AwakeRule.Plan {
  /// The same two colors as in Noctal.
  var tint: Color { self == .codex ? Color(light: 0x1762CC, dark: 0x83C6FA) : Color(light: 0xC8501F, dark: 0xFFA374) }
}

/// Times and names, as short as they stay clear.
enum Words {
  static func length(from then: Date, to now: Date) -> String {
    let seconds = max(0, Int(now.timeIntervalSince(then)))
    if seconds < 60 { return "under 1 min" }
    if seconds < 3600 { return "\(seconds / 60) min" }
    if seconds < 86_400 {
      let minutes = seconds % 3600 / 60
      return minutes == 0 ? "\(seconds / 3600) hr" : "\(seconds / 3600) hr \(minutes) min"
    }
    return seconds < 172_800 ? "1 day" : "\(seconds / 86_400) days"
  }
  /// In the middle of a sentence.
  static func age(_ date: Date, at now: Date) -> String { now.timeIntervalSince(date) < 60 ? "just now" : length(from: date, to: now) + " ago" }
  /// Only the time when that is today.
  static func time(_ date: Date, at now: Date) -> String {
    Calendar.current.isDate(date, inSameDayAs: now)
      ? date.formatted(date: .omitted, time: .shortened)
      : date.formatted(abs(date.timeIntervalSince(now)) < 6 * 86_400 ? .dateTime.weekday(.wide).hour().minute() : .dateTime.month().day().hour().minute())
  }
  static func model(_ name: String) -> String {
    if name.hasPrefix("claude-") {
      let parts = name.dropFirst(7).split(separator: "-")
      if parts.count >= 3, let major = Int(parts[1]), let minor = Int(parts[2]), major < 100, minor < 100 { return "Claude \(parts[0].capitalized) \(major).\(minor)" }
      if parts.count == 2, let major = Int(parts[1]), major < 100 { return "Claude \(parts[0].capitalized) \(major)" }
    }
    return name.hasPrefix("gpt-") ? "GPT-" + name.dropFirst(4) : name
  }
}

extension AwakeRule {
  /// What has to be left of this limit before keeping the Mac awake ends.
  func stop(at window: UsageReport.Window) -> Int? {
    low.first { $0.plan == window.plan && ($0.isWeek ? window.isWeek : window.minutes == 300) }?.left
  }
}

/// How full something is, with a mark where keeping the Mac awake ends.
struct Level: View {
  let left: Double?
  let tint: Color
  var stop: Int?
  var height = 7.0
  var body: some View {
    Capsule().fill(Color.primary.opacity(0.12)).frame(height: height)
      .overlay(alignment: .leading) {
        GeometryReader { bar in
          if let left { Capsule().fill(tint).frame(width: max(height, bar.size.width * min(1, left / 100))) }
          if let stop {
            Capsule().fill(Color.primary).frame(width: 3, height: height + 8).offset(x: bar.size.width * Double(stop) / 100 - 1.5, y: -4)
          }
        }
      }
      .accessibilityHidden(true)
  }
}

/// What is left of Claude and Codex, how that went over the week, and what used it.
struct UsageView: View {
  let mac: Mac
  @State var plan: AwakeRule.Plan?
  @State private var days = 7
  private var report: UsageReport? { mac.usage ?? mac.last?.usage }

  var body: some View {
    TimelineView(.periodic(from: .now, by: 30)) { time in
      SkyForm {
        if let report {
          let now = time.date
          let start = now.addingTimeInterval(-Double(days) * 86_400)
          Section {
            Picker("Plan", selection: $plan) {
              Text("Both").tag(AwakeRule.Plan?.none)
              ForEach(AwakeRule.Plan.allCases, id: \.self) { Text($0.title).tag(AwakeRule.Plan?.some($0)) }
            }
            .pickerStyle(.segmented)
            WeekChart(trail: report.trail.filter { isShown($0.plan) && $0.at >= start }, start: start, end: now)
            Picker("Show", selection: $days) {
              Text("7 days").tag(7)
              Text("24 hours").tag(1)
            }
          } header: {
            Text("Left of the week").foregroundStyle(Color.onSky)
          } footer: {
            if !report.trouble.isEmpty { Text(report.trouble).foregroundStyle(Color.wrong) }
          }
          let windows = report.windows.filter { isShown($0.plan) }.sorted { ($0.plan.title, $1.minutes) < ($1.plan.title, $0.minutes) }
          if windows.isEmpty {
            Section { Text("No limits read yet. Use Claude or Codex on your Mac, then refresh.").foregroundStyle(Color.onCard) }
          }
          ForEach(windows) { window in
            Section { WindowRows(window: window, stop: mac.care?.noctal?.rule.ends.stop(at: window), now: now) }
          }
          if mac.tellsHistory, mac.isConnected || mac.isExample {
            Section { NavigationLink("All usage", value: CareView.Page.history(plan ?? .claude)) } footer: {
              Text("Every day, chat, model and tool, for as long as your Mac has the files.").foregroundStyle(Color.onSky)
            }
          }
          let jobs = report.jobs.filter { isShown($0.plan) }
          if !jobs.isEmpty {
            ModelRows(jobs: jobs)
            JobRows(mac: mac, jobs: jobs)
          }
        } else {
          ProgressView().frame(maxWidth: .infinity)
        }
      }
    }
    .refreshable { await mac.checkUsage() }
    .navigationTitle("Usage")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      if mac.isConnected {
        if report?.isChecking == true {
          ProgressView().accessibilityLabel("Checking")
        } else {
          Button("Refresh", systemImage: "arrow.clockwise") { Task { await mac.checkUsage() } }
        }
      }
    }
  }
  private func isShown(_ one: AwakeRule.Plan) -> Bool { plan == nil || plan == one }
}

/// Both plans over time. A finger on it shows what was left then.
private struct WeekChart: View {
  let trail: [UsageReport.Point]
  let start: Date
  let end: Date
  @State private var picked: Date?
  @Environment(\.dynamicTypeSize) private var type
  private var plans: [AwakeRule.Plan] { AwakeRule.Plan.allCases.filter { plan in trail.contains { $0.plan == plan } } }
  /// While there is less to show, it begins with the first reading.
  private var first: Date { max(start, trail.map(\.at).min() ?? start) }
  private var length: Double { max(60, end.timeIntervalSince(first)) }
  /// The last one read by then.
  private func point(_ plan: AwakeRule.Plan) -> UsageReport.Point? {
    let mine = trail.filter { $0.plan == plan }
    return mine.last { $0.at <= picked ?? end } ?? mine.first
  }
  var body: some View {
    if trail.count >= 2 {
      VStack(alignment: .leading, spacing: 12) {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 14))
        layout {
          ForEach(plans, id: \.self) { plan in
            if let point = point(plan) {
              HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text("\(Int(point.left.rounded()))%").font(.title2.bold()).monospacedDigit().foregroundStyle(plan.tint).contentTransition(.numericText())
                Text(plan.title).font(.subheadline).foregroundStyle(Color.onCard)
              }
              .fixedSize().accessibilityElement(children: .combine)
            }
          }
          if !type.isAccessibilitySize { Spacer(minLength: 0) }
          Text(picked.map { Words.time($0, at: end) } ?? "Now").font(.subheadline).foregroundStyle(Color.onCard).lineLimit(1).minimumScaleFactor(0.7)
        }
        Chart {
          ForEach(trail, id: \.self) { point in
            LineMark(x: .value("Time", point.at), y: .value("Left", point.left), series: .value("Plan", point.plan.title))
              .foregroundStyle(point.plan.tint).interpolationMethod(.monotone).lineStyle(.init(lineWidth: 3, lineCap: .round, lineJoin: .round))
          }
          if let picked { RuleMark(x: .value("Time", picked)).foregroundStyle(Color.primary.opacity(0.3)).lineStyle(.init(lineWidth: 1)) }
          ForEach(plans, id: \.self) { plan in
            if let point = point(plan) { PointMark(x: .value("Time", point.at), y: .value("Left", point.left)).symbolSize(90).foregroundStyle(plan.tint) }
          }
        }
        .chartXSelection(value: $picked)
        .chartYScale(domain: 0...100)
        .chartXScale(domain: first...first.addingTimeInterval(length * 1.03))
        .chartYAxis {
          AxisMarks(values: [0, 50, 100]) { mark in
            AxisGridLine().foregroundStyle(Color.primary.opacity(0.12))
            AxisValueLabel { Text("\(mark.as(Int.self) ?? 0)%").foregroundStyle(Color.onCard) }
          }
        }
        .chartXAxis {
          AxisMarks(values: .automatic(desiredCount: 4)) { _ in
            AxisValueLabel(format: length > 172_800 ? .dateTime.weekday(.abbreviated) : length > 14400 ? .dateTime.hour() : .dateTime.hour().minute()).foregroundStyle(Color.onCard)
          }
        }
        .frame(height: 190)
        .accessibilityLabel("What was left of the week over time")
      }
      .padding(.vertical, 4)
    } else {
      Text("The chart starts after two readings at least 15 minutes apart.").foregroundStyle(Color.onCard)
    }
  }
}

private struct WindowRows: View {
  let window: UsageReport.Window
  let stop: Int?
  let now: Date
  private var name: String { window.isWeek ? "week" : window.title.lowercased() }
  var body: some View {
    let isOld = window.isOld(at: now)
    VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        Text("\(Int(window.left.rounded()))%").font(.largeTitle.bold()).monospacedDigit().foregroundStyle(window.plan.tint)
        Text(window.isWeek ? "of \(window.plan.title)’s week left" : "of \(window.plan.title)’s \(name) left").foregroundStyle(Color.onCard)
      }
      .accessibilityElement(children: .combine)
      Level(left: window.left, tint: window.plan.tint, stop: stop, height: 10)
    }
    .padding(.vertical, 4)
    if let stop { LabeledContent("Stops keeping awake at", value: "\(stop)% left") }
    if let resets = window.resets { LabeledContent("Starts over", value: Words.time(resets, at: now)) }
    LabeledContent("Read") { Text(Words.age(window.measured, at: now)).foregroundStyle(isOld ? Color.ask : Color.onCard) }
    if !window.source.isEmpty { LabeledContent("From", value: window.source) }
    if isOld, stop != nil {
      Text("This was read more than 15 minutes ago, so your Mac won’t stop because of it.").font(.footnote).foregroundStyle(Color.onCard)
    }
  }
}

private struct ModelRows: View {
  let jobs: [UsageReport.Job]
  private struct Model: Hashable {
    let name: String
    let plan: AwakeRule.Plan
  }
  var body: some View {
    let counted = jobs.filter { $0.tokens != nil }
    let models = Dictionary(grouping: counted) { Model(name: $0.model.map(Words.model) ?? "Unknown model", plan: $0.plan) }
      .map { (model: $0.key, tokens: $0.value.reduce(0) { $0 + ($1.tokens ?? 0) }) }.sorted { $0.tokens > $1.tokens }
    let all = models.reduce(0) { $0 + $1.tokens }
    Section {
      if counted.isEmpty {
        Text("These chats don’t say how many tokens they used.").foregroundStyle(Color.onCard)
      } else {
        LabeledContent("All") { Text(all, format: .number).monospacedDigit().bold().foregroundStyle(Color.primary) }
        ForEach(models, id: \.model) { model, tokens in
          VStack(alignment: .leading, spacing: 6) {
            LabeledContent(model.name) { Text(tokens, format: .number).monospacedDigit().foregroundStyle(Color.onCard) }
            Level(left: Double(tokens) / Double(max(1, all)) * 100, tint: model.plan.tint, height: 5)
          }
        }
      }
    } header: {
      Text("Tokens").foregroundStyle(Color.onSky)
    } footer: {
      if !counted.isEmpty, jobs.contains(where: { $0.isPartial || $0.tokens == nil }) {
        Text("Counted in \(counted.count) of \(jobs.count) chats, and not all of the long ones.").foregroundStyle(Color.onSky)
      }
    }
  }
}

private struct JobRows: View {
  let mac: Mac
  let jobs: [UsageReport.Job]
  @State private var search = ""
  @State private var showsAll = false
  var body: some View {
    let found = jobs.filter {
      search.isEmpty || mac.title($0.title, $0.plan).localizedCaseInsensitiveContains(search) || Words.model($0.model ?? "").localizedCaseInsensitiveContains(search)
    }
    .sorted { ($0.tokens ?? -1) > ($1.tokens ?? -1) }
    Section {
      TextField("Search", text: $search, prompt: Text("Search chats or models")).autocorrectionDisabled()
      if found.isEmpty { Text("Nothing for “\(search)”.").foregroundStyle(Color.onCard) }
      ForEach(showsAll || !search.isEmpty ? found : Array(found.prefix(8))) { job in
        NavigationLink(value: CareView.Page.chat(OpenChat(job))) {
          LabeledContent {
            Text(job.tokens?.formatted() ?? "—").monospacedDigit().foregroundStyle(Color.onCard)
          } label: {
            Text(mac.title(job.title, job.plan)).lineLimit(2)
            Text(job.model.map(Words.model) ?? job.plan.title).foregroundStyle(job.plan.tint)
          }
        }
        .disabled(!mac.isConnected)
      }
      if search.isEmpty, found.count > 8 { Button(showsAll ? "Show fewer" : "Show all \(found.count)") { withAnimation { showsAll.toggle() } } }
    } header: {
      Text("Tokens in each chat").foregroundStyle(Color.onSky)
    }
  }
}
