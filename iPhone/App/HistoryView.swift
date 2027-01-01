import Charts
import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers

/// Every token and tool of one plan, as on Noctal's usage page on the Mac.
struct HistoryView: View {
  let mac: Mac
  @State var plan: AwakeRule.Plan
  @State private var span = UsageHistory.Span.week
  /// Which export is being chosen.
  @State private var choosing: AwakeRule.Plan?

  var body: some View {
    SkyForm {
      if let history = mac.history, history.problem == nil {
        let sums = history.sums(plan, span)
        Section {
          Picker("Plan", selection: $plan) { ForEach(AwakeRule.Plan.allCases, id: \.self) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
          SpentChart(sums: sums, span: span, tint: plan.tint)
          Picker("Show", selection: $span) { ForEach(UsageHistory.Span.allCases, id: \.self) { Text($0.title).tag($0) } }
        } footer: {
          Text("Counted \(Words.age(history.at, at: .now)) on your Mac" + (TimeZone.current.identifier == history.zone ? "." : ", by the days in New York.")).foregroundStyle(Color.onSky)
        }
        Section {
          count("Read for the first time", sums.tokens.fresh)
          count("Read again", sums.tokens.cached)
          count("Written", sums.tokens.output)
          if sums.tokens.reasoning > 0 { count("Of that, thinking", sums.tokens.reasoning) }
        } header: {
          Text("Tokens").foregroundStyle(Color.onSky)
        }
        Section {
          ForEach(UsageHistory.Sums.Table.allCases, id: \.self) { table in
            NavigationLink(value: CareView.Page.table(table, plan, span)) { LabeledContent(table.title) { Text(sums.count(of: table), format: .number) } }
          }
          count("Answers", sums.tokens.responses)
          count("Uses of tools", sums.calls)
        } header: {
          Text("What used them").foregroundStyle(Color.onSky)
        }
        if sums.hours.contains(where: { $0 > 0 }) {
          Section { HourChart(hours: sums.hours, tint: plan.tint) } header: { Text("Time of day").foregroundStyle(Color.onSky) }
        }
        if let account = history.accounts.first(where: { $0.plan == plan }) { AccountRows(account: account, sums: sums, span: span) }
        ExportRows(mac: mac, choose: { choosing = $0 })
        if !history.notes.isEmpty {
          Section { ForEach(history.notes, id: \.self) { Text($0).font(.footnote).foregroundStyle(Color.onCard) } } header: { Text("Not counted").foregroundStyle(Color.onSky) }
        }
      } else if let problem = mac.history?.problem {
        Section {
          Text(problem)
          Button("Try Again") { Task { await mac.readHistory() } }
        }
      } else {
        ProgressView("Your Mac is adding it up").frame(maxWidth: .infinity)
      }
    }
    .navigationTitle("All usage")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      if mac.isReadingHistory, mac.history != nil {
        ProgressView().accessibilityLabel("Adding it up")
      } else {
        Button("Refresh", systemImage: "arrow.clockwise") { Task { await mac.readHistory() } }.disabled(mac.isReadingHistory)
      }
    }
    .refreshable { await mac.readHistory() }
    .task { if mac.history == nil { await mac.readHistory() } }
    .fileImporter(isPresented: Binding(get: { choosing != nil }, set: { if !$0 { choosing = nil } }), allowedContentTypes: [.zip, .json]) { [choosing] found in
      if let choosing, let file = try? found.get() { mac.sendExport(file, choosing) }
    }
  }
  private func count(_ title: LocalizedStringKey, _ number: Int) -> some View {
    LabeledContent(title) { Text(number, format: .number).monospacedDigit() }
  }
}

extension Int {
  /// “1.2B”, where all the digits would say less.
  var short: String { formatted(.number.notation(.compactName).precision(.fractionLength(0...1))) }
}
extension UsageHistory.Sums.Table {
  var title: String {
    switch self {
    case .chats: String(localized: "Chats")
    case .tools: String(localized: "Tools")
    case .models: String(localized: "Models")
    case .projects: String(localized: "Projects")
    }
  }
}
extension UsageHistory.Sums {
  func count(of table: Table) -> Int {
    switch table {
    case .chats: chats.count
    case .tools: tools.count
    case .models: models.count
    case .projects: projects.count
    }
  }
}

/// All tokens, and how many on each day or month. A finger on it shows one of them.
private struct SpentChart: View {
  let sums: UsageHistory.Sums
  let span: UsageHistory.Span
  let tint: Color
  @State private var picked: Date?
  private struct Bar: Identifiable {
    let id: Date
    let tokens: Int
  }
  private var isMonths: Bool { sums.days.first?.day.count == 7 }
  private var unit: Calendar.Component { isMonths ? .month : .day }
  private var bars: [Bar] {
    sums.days.compactMap { day in
      let parts = day.day.split(separator: "-").compactMap { Int($0) }
      guard parts.count >= 2 else { return nil }
      return Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts.count > 2 ? parts[2] : 1)).map { Bar(id: $0, tokens: day.tokens.total) }
    }
  }
  private var when: String {
    switch span {
    case .today: String(localized: "tokens today")
    case .week: String(localized: "tokens in 7 days")
    case .month: String(localized: "tokens in 30 days")
    case .all: String(localized: "tokens in all")
    }
  }
  var body: some View {
    let bars = bars
    let one = picked.flatMap { date in bars.first { Calendar.current.isDate($0.id, equalTo: date, toGranularity: unit) } }
    VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .firstTextBaseline, spacing: 6) {
        Text((one?.tokens ?? sums.tokens.total).short).font(.largeTitle.bold()).monospacedDigit().foregroundStyle(tint).contentTransition(.numericText())
        Text(one.map { $0.id.formatted(isMonths ? .dateTime.month(.wide).year() : .dateTime.weekday(.wide).month().day()) } ?? when).foregroundStyle(Color.onCard)
      }
      .accessibilityElement(children: .combine)
      if bars.count > 1 {
        Chart(bars) { bar in
          BarMark(x: .value("Day", bar.id, unit: unit), y: .value("Tokens", bar.tokens)).cornerRadius(3)
            .foregroundStyle(tint.opacity(one == nil || one?.id == bar.id ? 1 : 0.4))
        }
        .chartXSelection(value: $picked)
        .chartYAxis {
          AxisMarks(values: .automatic(desiredCount: 3)) { mark in
            AxisGridLine().foregroundStyle(Color.primary.opacity(0.12))
            AxisValueLabel { Text((mark.as(Int.self) ?? 0).short).foregroundStyle(Color.onCard) }
          }
        }
        .chartXAxis {
          AxisMarks(values: .automatic(desiredCount: 4)) { _ in
            AxisValueLabel(format: isMonths ? .dateTime.month(.abbreviated) : span == .week ? .dateTime.weekday(.abbreviated) : .dateTime.month(.abbreviated).day()).foregroundStyle(Color.onCard)
          }
        }
        .frame(height: 170)
        .accessibilityLabel(isMonths ? "Tokens in each month" : "Tokens on each day")
      }
    }
    .padding(.vertical, 4)
  }
}

private struct HourChart: View {
  let hours: [Int]
  let tint: Color
  private func name(_ hour: Int) -> String {
    (Calendar.current.date(bySettingHour: hour % 24, minute: 0, second: 0, of: .now) ?? .now).formatted(.dateTime.hour())
  }
  var body: some View {
    let most = hours.indices.max { hours[$0] < hours[$1] } ?? 0
    VStack(alignment: .leading, spacing: 12) {
      Text("Most between \(name(most)) and \(name(most + 1))").font(.subheadline)
      Chart(Array(hours.enumerated()), id: \.offset) { hour, tokens in
        RectangleMark(
          xStart: .value("Hour", Double(hour) + 0.15), xEnd: .value("Hour", Double(hour) + 0.85), yStart: .value("Tokens", 0), yEnd: .value("Tokens", tokens)
        )
        .cornerRadius(2).foregroundStyle(tint.opacity(hour == most ? 1 : 0.55))
      }
      .chartXScale(domain: 0...24)
      .chartYAxis(.hidden)
      .chartXAxis { AxisMarks(values: [0, 6, 12, 18]) { mark in AxisValueLabel { Text(name(mark.as(Int.self) ?? 0)).foregroundStyle(Color.onCard) } } }
      .frame(height: 90)
      .accessibilityLabel("Tokens in each hour of the day")
    }
    .padding(.vertical, 4)
  }
}

/// What the plan's own records say.
private struct AccountRows: View {
  let account: UsageHistory.Account
  let sums: UsageHistory.Sums
  let span: UsageHistory.Span
  private var name: String { account.plan == .codex ? "OpenAI" : "Claude Code" }
  var body: some View {
    Section {
      if !sums.account.isEmpty, span != .all { LabeledContent(span == .today ? "Tokens today" : "Tokens in \(span.title)", value: sums.account.reduce(0) { $0 + $1.tokens.total }.short) }
      if let lifetime = account.lifetime { LabeledContent("Tokens in all", value: lifetime.short) }
      if let peak = account.peak { LabeledContent("Most on one day", value: peak.short) }
      if let streak = account.streak { LabeledContent("Days in a row", value: streak.formatted()) }
      if let messages = account.messages { LabeledContent("Messages", value: messages.formatted()) }
    } header: {
      Text("What \(name) counted").foregroundStyle(Color.onSky)
    } footer: {
      Text("It counts differently, and may know of chats that aren’t on your Mac any more.").foregroundStyle(Color.onSky)
    }
  }
}

/// Chats from the web only get to the Mac as an export.
private struct ExportRows: View {
  let mac: Mac
  let choose: (AwakeRule.Plan) -> Void
  var body: some View {
    Section {
      if let sending = mac.sending {
        if let chats = sending.chats {
          Label(chats == 1 ? "Your Mac has 1 chat from it" : "Your Mac has \(chats) chats from it", systemImage: "checkmark.circle.fill").foregroundStyle(Color.primary)
        } else if let problem = sending.problem {
          Text(problem).foregroundStyle(Color.wrong)
        } else {
          ProgressView(value: Double(sending.got), total: Double(max(1, sending.size))) {
            Text(sending.got < sending.size ? "Sending the export. Keep Swoop open." : "Your Mac is reading the export")
          }
          .padding(.vertical, 4)
          if sending.got < sending.size { Button("Cancel", role: .cancel, action: mac.stopExport) }
        }
      }
      if mac.sending?.isOver ?? true {
        Button("ChatGPT export…") { choose(.codex) }
        Button("Claude export…") { choose(.claude) }
      }
    } header: {
      Text("Chats from the web").foregroundStyle(Color.onSky)
    } footer: {
      Text("Ask for an export in the settings of ChatGPT or Claude, save the file, then choose it here. It goes only to your Mac, where the chats show up under Chats.").foregroundStyle(Color.onSky)
    }
    .disabled(!mac.isConnected)
  }
}

/// All models, projects, tools or chats, most first.
struct HistoryTable: View {
  let mac: Mac
  let table: UsageHistory.Sums.Table
  let plan: AwakeRule.Plan
  let span: UsageHistory.Span
  @State private var search = ""
  private func isFound(_ texts: String...) -> Bool { search.isEmpty || texts.contains { $0.localizedStandardContains(search) } }

  var body: some View {
    let sums = mac.history?.sums(plan, span) ?? UsageHistory.Sums()
    List {
      Section { rows(sums).listRowBackground(Color.card) } footer: { Text("\(plan.title), \(span.title)").foregroundStyle(Color.onSky) }
    }
    .overlay {
      if mac.history == nil {
        ProgressView()
      } else if sums.count(of: table) == 0 {
        ContentUnavailableView("Nothing in this time", systemImage: "chart.bar")
      }
    }
    .task { if mac.history == nil { await mac.readHistory() } }
    .onSky()
    .searchable(text: $search)
    .navigationTitle(table.title)
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      let name = "\(plan.title) \(table.title), \(span.title)"
      ShareLink(item: TableFile(name: name, table: table, sums: sums), preview: SharePreview(name, image: Image(systemName: "tablecells"))).disabled(sums.count(of: table) == 0)
    }
  }
  @ViewBuilder private func rows(_ sums: UsageHistory.Sums) -> some View {
    let all = max(1, sums.tokens.total)
    switch table {
    case .models:
      ForEach(sums.models.filter { isFound($0.name, Words.model($0.name)) }) { one in
        row(Words.model(one.name), one.tokens.total.short, chats(one.chats) + ", " + (one.tokens.responses == 1 ? String(localized: "1 answer") : String(localized: "\(one.tokens.responses.formatted()) answers")), Double(one.tokens.total) / Double(all))
      }
    case .projects:
      ForEach(Array(sums.projects.enumerated()).filter { isFound(mac.showsTitles ? $0.element.name : "") }, id: \.element.id) { place, one in
        let name = one.name.isEmpty ? String(localized: "No project") : one.name
        row(mac.showsTitles ? name : String(localized: "Project \(place + 1)"), one.tokens.total.short, chats(one.chats), Double(one.tokens.total) / Double(all))
      }
    case .tools:
      ForEach(sums.tools.filter { isFound($0.name, $0.family) }) { one in
        row(
          one.name, one.calls.formatted(), [one.family, one.failed > 0 ? String(localized: "\(one.failed) failed") : nil].compactMap { $0 }.joined(separator: " · "),
          Double(one.calls) / Double(max(1, sums.calls)))
      }
    case .chats:
      ForEach(sums.chats.filter { isFound(mac.title($0.chat.title, plan), Words.model($0.chat.model ?? ""), mac.showsTitles ? $0.chat.project : "") }) { one in
        let isMissing = one.chat.isMissing == true
        NavigationLink(value: CareView.Page.chat(OpenChat(id: one.id, plan: plan, title: one.chat.title))) {
          row(
            mac.title(one.chat.title, plan), isMissing ? "—" : one.tokens.short,
            isMissing
              ? String(localized: "Its file isn’t on your Mac any more")
              : [one.chat.model.map(Words.model), one.calls > 0 ? one.calls == 1 ? String(localized: "1 use of a tool") : String(localized: "\(one.calls) uses of tools") : nil].compactMap { $0 }.joined(separator: " · "), nil)
        }
        .disabled(isMissing || !(mac.isConnected || mac.isExample))
      }
    }
  }
  private func chats(_ count: Int) -> String { count == 1 ? String(localized: "1 chat") : String(localized: "\(count) chats") }
  private func row(_ name: String, _ value: String, _ about: String, _ share: Double?) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      LabeledContent {
        Text(value).monospacedDigit().foregroundStyle(Color.primary)
      } label: {
        Text(name).lineLimit(2)
        if !about.isEmpty { Text(about).foregroundStyle(Color.onCard) }
      }
      if let share { Level(left: share * 100, tint: plan.tint, height: 5) }
    }
    .accessibilityElement(children: .combine)
  }
}
/// A table for Numbers or Excel. It is only written when somebody takes it.
private struct TableFile: Transferable {
  let name: String
  let table: UsageHistory.Sums.Table
  let sums: UsageHistory.Sums
  static var transferRepresentation: some TransferRepresentation {
    DataRepresentation(exportedContentType: .commaSeparatedText) { Data($0.sums.csv($0.table).utf8) }.suggestedFileName { $0.name + ".csv" }
  }
}
