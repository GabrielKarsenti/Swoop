import AppKit
import Charts
import Policy
import SwiftUI

extension Color {
  /// One blue for everything that is data, chosen for each appearance.
  static let swoop = Color(
    nsColor: NSColor(name: nil) { look in
      look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        ? NSColor(srgbRed: 0x33 / 255, green: 0x8c / 255, blue: 0xed / 255, alpha: 1)
        : NSColor(srgbRed: 0x25 / 255, green: 0x7d / 255, blue: 0xe0 / 255, alpha: 1)
    })
}
extension Hub {
  /// The window's title. Home is Swoop itself.
  var heading: String { self == .home ? "Swoop" : title }
  fileprivate var symbol: String {
    switch self {
    case .home: return "chart.bar"
    case .history: return "clock"
    case .words: return "character.book.closed"
    case .shortcuts: return "keyboard"
    case .settings: return "gearshape"
    }
  }
}

struct HubView: View {
  @Bindable var model: HubModel
  var body: some View {
    NavigationSplitView {
      List(Hub.allCases, id: \.self, selection: $model.page) { page in
        Label(page.title, systemImage: page.symbol)
      }
      .navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 240)
    } detail: {
      HubPage(model: model)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle((model.page ?? .home).heading)
    }
    .tint(.swoop)
  }
}
private struct HubPage: View {
  let model: HubModel
  var body: some View {
    switch model.page ?? .home {
    case .home: HomePage(model: model)
    case .history: HistoryPage(model: model)
    case .words: WordsPage(model: model)
    case .shortcuts: ShortcutsPage()
    case .settings: SettingsPage(model: model)
    }
  }
}

// MARK: Home

private struct HomePage: View {
  let model: HubModel
  var body: some View {
    let stats = model.records.stats
    if stats.dictations + stats.requests == 0 {
      ContentUnavailableView(
        "Nothing here yet", systemImage: "waveform",
        description: Text("Click into any text box, hold Fn and talk. Let go, and Swoop types it."))
    } else {
      ScrollView {
        VStack(alignment: .leading, spacing: 32) {
          Numbers(week: stats.week, pace: stats.pace, streak: stats.streak, saved: stats.savedMinutes)
          WordsChart(points: stats.points)
          HStack(alignment: .top, spacing: 40) {
            RecentList(model: model, entries: model.recent)
            AppList(apps: stats.apps).frame(width: 230)
          }
          Text("Since you started: \(stats.total.formatted()) words dictated, \(stats.requests.formatted()) requests. Time saved compares talking with typing at \(Int(Journal.typing)) words a minute.")
            .font(.callout).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(28)
        .frame(maxWidth: 860, alignment: .leading)
        .frame(maxWidth: .infinity)
      }
    }
  }
}
private struct Numbers: View {
  let week: Int
  let pace: Int?
  let streak: Int
  let saved: Int
  var body: some View {
    HStack(alignment: .top, spacing: 24) {
      Number(value: week.formatted(.number.notation(week < 10_000 ? .automatic : .compactName)), label: "Words in 7 days")
      Number(value: pace?.formatted() ?? "–", label: "Words a minute")
      Number(value: streak.formatted(), label: streak == 1 ? "Day in a row" : "Days in a row")
      Number(value: saved < 60 ? "\(saved) min" : "\((Double(saved) / 60).formatted(.number.precision(.fractionLength(0...1)))) h", label: "Saved over typing")
    }
  }
}
private struct Number: View {
  let value: String
  let label: String
  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(value).font(.system(size: 32, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.6)
      Text(label).font(.callout).foregroundStyle(.secondary)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .combine)
  }
}
private struct WordsChart: View {
  let points: [Journal.Point]
  @State private var over: Date?
  private var chosen: Journal.Point? {
    over.flatMap { date in points.first { Calendar.current.isDate($0.day, inSameDayAs: date) } }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .firstTextBaseline) {
        Text("Words each day").font(.headline)
        Spacer()
        // The day under the pointer, in a place of its own so the chart never jumps.
        Text(chosen.map { "\($0.day.formatted(.dateTime.weekday(.wide).month().day())): \($0.words.formatted()) words" } ?? "Last 14 days")
          .font(.callout).foregroundStyle(.secondary).monospacedDigit()
      }
      Chart(points) { point in
        BarMark(x: .value("Day", point.day, unit: .day), y: .value("Words", point.words), width: .fixed(20))
          .foregroundStyle(Color.swoop)
          .opacity(chosen == nil || chosen == point ? 1 : 0.4)
          .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4))
          .accessibilityLabel(point.day.formatted(.dateTime.weekday(.wide).month().day()))
          .accessibilityValue("\(point.words) words")
      }
      .chartXSelection(value: $over)
      .chartXAxis {
        AxisMarks(values: .stride(by: .day, count: 2)) { _ in
          AxisValueLabel(format: .dateTime.month(.abbreviated).day(), centered: true)
        }
      }
      .chartYAxis {
        AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { _ in
          AxisGridLine(stroke: StrokeStyle(lineWidth: 1)).foregroundStyle(Color.primary.opacity(0.08))
          AxisValueLabel()
        }
      }
      .frame(height: 190)
    }
  }
}
private struct AppList: View {
  let apps: [Journal.Share]
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("Where you dictate").font(.headline)
      if apps.isEmpty { Text("No dictation yet").foregroundStyle(.secondary) }
      Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
        ForEach(apps) { share in
          GridRow {
            Text(share.app).lineLimit(1)
            Spacer(minLength: 0)
            Text(share.words.formatted()).foregroundStyle(.secondary).monospacedDigit().gridColumnAlignment(.trailing)
          }
          .accessibilityElement(children: .combine)
        }
      }
      Text("Words in the last 30 days").font(.callout).foregroundStyle(.secondary)
    }
  }
}
private struct RecentList: View {
  let model: HubModel
  let entries: [Journal.Entry]
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text("Latest dictations").font(.headline)
        Spacer()
        Button("See all") { model.page = .history }.buttonStyle(.link)
      }
      if entries.isEmpty { Text("Your words show up here once history is on.").foregroundStyle(.secondary) }
      ForEach(entries) { entry in
        EntryRow(entry: entry, lines: 2, copy: model.copy, delete: model.delete)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

// MARK: History

private struct HistoryPage: View {
  @Bindable var model: HubModel
  @State private var asks = false
  var body: some View {
    HistoryList(model: model, days: model.days, searching: !model.search.isEmpty)
      .searchable(text: $model.search, placement: .toolbar, prompt: "Search your history")
      .toolbar {
        ToolbarItem {
          Picker("Show", selection: $model.filter) {
            ForEach(HubModel.Filter.allCases) { Text($0.rawValue).tag($0) }
          }
          .pickerStyle(.segmented)
        }
        ToolbarItem {
          Button("Delete All…", systemImage: "trash") { asks = true }
            .help("Delete everything in the history")
            .disabled(model.records.journal.entries.isEmpty)
        }
      }
      .confirmationDialog("Delete your whole history?", isPresented: $asks) {
        Button("Delete All", role: .destructive) { model.clearHistory() }
      } message: {
        Text("The words are gone for good. Your numbers on the Home page stay.")
      }
  }
}
private struct HistoryList: View {
  let model: HubModel
  let days: [HubDay]
  let searching: Bool
  var body: some View {
    if days.isEmpty {
      if searching {
        ContentUnavailableView.search
      } else {
        ContentUnavailableView(
          "No history yet", systemImage: "clock", description: Text("What you dictate and ask shows up here, with what Swoop answered. It stays on this Mac."))
      }
    } else {
      List {
        ForEach(days) { day in
          Section {
            ForEach(day.entries) { entry in
              EntryRow(entry: entry, lines: nil, copy: model.copy, delete: model.delete)
                .padding(.vertical, 4)
            }
          } header: {
            DayTitle(day: day.day)
          }
        }
      }
      .listStyle(.inset)
    }
  }
}
private struct DayTitle: View {
  let day: Date
  var body: some View {
    let calendar = Calendar.current
    Text(
      calendar.isDateInToday(day)
        ? "Today" : calendar.isDateInYesterday(day) ? "Yesterday" : day.formatted(.dateTime.weekday(.wide).month(.wide).day()))
  }
}
private struct EntryRow: View {
  let entry: Journal.Entry
  /// Nil shows all of it.
  let lines: Int?
  let copy: (String) -> Void
  let delete: (UUID) -> Void
  @State private var over = false
  var body: some View {
    HStack(alignment: .top, spacing: 12) {
      VStack(alignment: .leading, spacing: 3) {
        if let text = entry.text {
          Text(lines == nil ? text : text.split(whereSeparator: \.isNewline).joined(separator: " ")).lineLimit(lines).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        } else {
          Text("\(entry.words) words, not kept").foregroundStyle(.secondary)
        }
        Text(details).font(.callout).foregroundStyle(.secondary)
        if let reply = entry.reply { ReplyBox(reply: reply, over: over, copy: copy).padding(.top, 5) }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      if let text = entry.text { CopyButton(text: text, title: "Copy", over: over, copy: copy) }
    }
    .contentShape(.rect)
    .onHover { over = $0 }
    .contextMenu {
      if let text = entry.text { Button("Copy") { copy(text) } }
      if let answer = entry.reply?.text, !answer.isEmpty { Button("Copy Answer") { copy(answer) } }
      Button("Delete", role: .destructive) { delete(entry.id) }
    }
  }
  private var details: String {
    var parts = [entry.at.formatted(date: .omitted, time: .shortened)]
    if entry.kind == .request { parts.append("Asked Swoop") } else if !entry.app.isEmpty { parts.append(entry.app) }
    return parts.joined(separator: " · ")
  }
}

private struct CopyButton: View {
  let text: String
  let title: String
  /// The mouse is on the row.
  let over: Bool
  let copy: (String) -> Void
  @State private var copied = false
  var body: some View {
    Button(copied ? "Copied" : title, systemImage: copied ? "checkmark" : "doc.on.doc") {
      copy(text)
      copied = true
    }
    .labelStyle(.iconOnly).buttonStyle(.borderless).help(title)
    .opacity(over || copied ? 1 : 0)
    .task(id: copied) {
      guard copied else { return }
      try? await Task.sleep(for: .seconds(1.5))
      copied = false
    }
  }
}
/// What Swoop answered or did, under the request it belongs to.
private struct ReplyBox: View {
  let reply: Journal.Reply
  let over: Bool
  let copy: (String) -> Void
  @State private var whole = false
  var body: some View {
    HStack(alignment: .top, spacing: 8) {
      Image(systemName: reply.failed ? "exclamationmark.triangle.fill" : "paperplane.fill")
        .font(.callout).foregroundStyle(reply.failed ? AnyShapeStyle(.orange) : AnyShapeStyle(.tint)).frame(width: 16).padding(.top, 2)
        .accessibilityLabel(reply.failed ? "Swoop couldn’t do it" : "Swoop answered")
      VStack(alignment: .leading, spacing: 4) {
        if let text = reply.text {
          if !text.isEmpty {
            Text(text).lineLimit(whole ? nil : Self.short).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
          }
        } else {
          Text("The answer looked private, so it wasn’t kept.").foregroundStyle(.secondary)
        }
        if !reply.steps.isEmpty {
          Text(reply.steps.joined(separator: "  →  ")).font(.callout).foregroundStyle(.secondary)
            .lineLimit(whole ? nil : 2).fixedSize(horizontal: false, vertical: true)
        }
        if isLong { Button(whole ? "Show Less" : "Show All") { whole.toggle() }.buttonStyle(.link).font(.callout) }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      if let text = reply.text, !text.isEmpty { CopyButton(text: text, title: "Copy Answer", over: over, copy: copy) }
    }
    .padding(10)
    .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
  }
  private static let short = 6
  /// Whether some of it may be cut off.
  private var isLong: Bool {
    let text = reply.text ?? ""
    return text.count > 420 || text.split(separator: "\n", omittingEmptySubsequences: false).count > Self.short
      || reply.steps.joined(separator: "  →  ").count > 170
  }
}

// MARK: Words

private struct WordsPage: View {
  let model: HubModel
  var body: some View {
    List {
      ForEach(model.words) { word in
        WordRow(name: word.name, also: word.also, remove: model.remove)
      }
    }
    .listStyle(.inset)
    .overlay {
      if model.words.isEmpty {
        ContentUnavailableView("No words yet", systemImage: "character.book.closed", description: Text("Add a name Swoop keeps getting wrong."))
      }
    }
    .safeAreaInset(edge: .top, spacing: 0) {
      VStack(spacing: 0) {
        AddWord(model: model, problem: model.problem)
        Divider()
      }
      .background(.background)
    }
  }
}
private struct AddWord: View {
  let model: HubModel
  let problem: String
  @State private var word = ""
  @State private var heard = ""
  @FocusState private var typing: Bool
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("Names and words Swoop listens for and spells your way. You can also say “My last name is spelled K-A-R…” or “When I say slew, I mean Swoop.”")
        // Not fixedSize: at the narrowest width that is tried, it would stretch the window.
        .foregroundStyle(.secondary)
      HStack {
        TextField("Word", text: $word, prompt: Text("Word, spelled right")).focused($typing).labelsHidden()
        TextField("Heard as", text: $heard, prompt: Text("Heard as, if it’s often wrong")).labelsHidden()
        Button("Add", action: add).disabled(word.trimmingCharacters(in: .whitespaces).isEmpty)
      }
      .textFieldStyle(.roundedBorder)
      .onSubmit(add)
      if !problem.isEmpty { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary) }
    }
    .padding(20)
  }
  private func add() {
    guard model.add(word, heardAs: heard) else { return }
    (word, heard) = ("", "")
    typing = true
  }
}
private struct WordRow: View {
  let name: String
  let also: [String]
  let remove: (String) -> Void
  @State private var over = false
  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 12) {
      Text(name).fontWeight(.medium).frame(width: 170, alignment: .leading)
      Text(also.isEmpty ? "" : "Also heard as " + also.joined(separator: ", "))
        .foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
      Button("Remove \(name)", systemImage: "trash") { remove(name) }
        .labelStyle(.iconOnly).buttonStyle(.borderless).help("Remove")
        .opacity(over ? 1 : 0)
    }
    .padding(.vertical, 4)
    .contentShape(.rect)
    .onHover { over = $0 }
    .contextMenu { Button("Remove", role: .destructive) { remove(name) } }
  }
}

// MARK: Shortcuts

private struct ShortcutsPage: View {
  private struct Key: Identifiable {
    let keys: String
    let does: String
    var id: String { keys }
  }
  private static let keys = AppDelegate.keys.map { Key(keys: $0.0, does: $0.1) }
  private static let words = [
    Key(keys: "“New line”", does: "Starts a new line. Say it twice, or “two shift enters”, for an empty line"),
    Key(keys: "“Press enter”", does: "At the end: sends it, after a short countdown"),
    Key(keys: "“Scratch that”", does: "Takes back the last thing you said"),
    Key(keys: "⌃⌘V", does: "Types your last dictation again"),
    Key(keys: "“Open your settings”", does: "Opens this window. History, words and stats work too"),
  ]
  var body: some View {
    Form {
      Section("Keys") {
        ForEach(Self.keys) { ShortcutRow(keys: $0.keys, does: $0.does) }
      }
      Section("While you talk") {
        ForEach(Self.words) { ShortcutRow(keys: $0.keys, does: $0.does) }
      }
    }
    .formStyle(.grouped)
  }
}
private struct ShortcutRow: View {
  let keys: String
  let does: String
  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 16) {
      Text(keys).fontWeight(.medium).frame(width: 210, alignment: .leading)
      Text(does).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
    }
    .accessibilityElement(children: .combine)
  }
}

// MARK: Settings

private struct SettingsPage: View {
  @Bindable var model: HubModel
  var body: some View {
    Form {
      Section("Swoop") {
        Picker(selection: $model.reach) {
          ForEach(Reach.allCases.filter { $0 != .own || model.reach == .own }) { Text($0.title).tag($0) }
        } label: {
          Text("How much Swoop does without asking")
          Text("Careful asks before each step. Standard asks before steps that are hard to undo.")
        }
        Picker("Type to Swoop with", selection: $model.opener) {
          ForEach(ShortcutFilter.Opener.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        LabeledContent {
          Button("Put It Back") { model.resetBox() }.disabled(!model.movedBox)
        } label: {
          Text("Where the box is")
          Text("Drag it anywhere, and it stays there. It starts at the bottom of the screen.")
        }
      }
      PhoneSection(phone: model.phone, pair: model.pairPhone, forget: model.forgetPhone)
      ForEach(model.groups, id: \.group) { entry in
        Section(entry.group.rawValue) {
          ForEach(entry.switches) { SwitchRow(item: $0) }
          if entry.group == .dictation {
            LabeledContent {
              Button("Edit…") { model.editPhrases() }
            } label: {
              Text("Phrases and styles")
              Text("Short phrases that turn into longer text, and how to write in each app.")
            }
          }
          if entry.group == .voice, !model.ownVoice.isEmpty {
            VoiceRow(story: model.ownVoice, isKnown: model.knowsVoice, forget: model.forgetVoice)
          }
          if entry.group == .memory {
            LabeledContent("What Swoop remembers") {
              Button("Open Memory…") { model.openMemory() }
              Button("Open Lessons…") { model.openLessons() }
            }
          }
        }
      }
      Section("Permissions") {
        ForEach(model.permissions) { PermissionRow(permission: $0, allow: model.allow) }
      }
    }
    .formStyle(.grouped)
    .sheet(item: $model.code) { PairSheet(code: $0, copy: model.copy) }
  }
}
private struct PhoneSection: View {
  let phone: HubPhone
  let pair: () -> Void
  let forget: (String) -> Void
  var body: some View {
    Section("iPhone and iPad") {
      ForEach(phone.devices) { DeviceRow(device: $0, forget: forget) }
      LabeledContent {
        Button(phone.devices.isEmpty ? "Pair…" : "Pair Another…", action: pair)
      } label: {
        Text("Call your Mac from your iPhone or iPad")
        Text(phone.problem.isEmpty ? "Talk to Swoop, have it do things here, and watch the screen." : phone.problem)
      }
    }
  }
}
private struct DeviceRow: View {
  let device: HubPhone.Paired
  let forget: (String) -> Void
  @State private var isAsking = false
  var body: some View {
    LabeledContent {
      Button("Forget…") { isAsking = true }
    } label: {
      Text(device.name)
      Text(device.isConnected ? "Connected" : "Paired")
    }
    .confirmationDialog("Forget your \(device.name)?", isPresented: $isAsking) {
      Button("Forget", role: .destructive) { forget(device.id) }
    } message: {
      Text("It can’t reach this Mac until you pair it again.")
    }
  }
}
private struct PairSheet: View {
  let code: HubCode
  let copy: (String) -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var hasCopied = false
  var body: some View {
    VStack(spacing: 20) {
      Text("Pair your iPhone or iPad").font(.title2.bold())
      Image(nsImage: code.picture)
        .interpolation(.none).resizable().scaledToFit().frame(width: 260, height: 260)
        .padding(14).background(.white, in: .rect(cornerRadius: 14))
        .accessibilityLabel("Pairing code")
      Text("Open the Camera app on it, point it at this code and tap “Open in Swoop”.")
        .multilineTextAlignment(.center)
      Text("Whoever scans this can control your Mac. It works once, for ten minutes.")
        .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
      HStack {
        Button(hasCopied ? "Copied" : "Copy Code") {
          copy(code.link.absoluteString)
          hasCopied = true
        }
        .help("Paste it in Swoop on your iPhone or iPad")
        Spacer()
        Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
      }
    }
    .padding(24).frame(width: 380)
  }
}
private struct VoiceRow: View {
  let story: String
  let isKnown: Bool
  let forget: () -> Void
  @State private var isAsking = false
  var body: some View {
    LabeledContent {
      Button("Forget…") { isAsking = true }.disabled(!isKnown)
    } label: {
      Text("Your voice")
      Text(story)
    }
    .confirmationDialog("Forget how you sound?", isPresented: $isAsking) {
      Button("Forget", role: .destructive, action: forget)
    } message: {
      Text("Swoop hears everyone again until it has learned your voice from your next dictations.")
    }
  }
}
private struct SwitchRow: View {
  @Bindable var item: HubSwitch
  var body: some View {
    Toggle(isOn: $item.isOn) {
      Text(item.setting.title)
      Text(item.setting.note)
    }
    .disabled(!item.can)
  }
}
private struct PermissionRow: View {
  let permission: HubPermission
  let allow: (String) -> Void
  var body: some View {
    LabeledContent {
      if permission.isOn {
        Label("On", systemImage: "checkmark").foregroundStyle(.secondary)
      } else {
        Button("Allow…") { allow(permission.id) }
      }
    } label: {
      Text(permission.title)
      Text(permission.why)
    }
  }
}
