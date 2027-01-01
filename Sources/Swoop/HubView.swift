import AppKit
import Charts
import Policy
import SwiftUI

extension Hub {
  /// The window's title. Home is Swoop itself.
  var heading: String { self == .home ? "Swoop" : title }
  /// Keep Awake has the moon instead, which is the sun while the Mac stays awake.
  fileprivate var symbol: String {
    switch self {
    case .now: return "paperplane"
    case .home: return "chart.bar"
    case .awake: return "moon"
    case .chats: return "bubble.left.and.text.bubble.right"
    case .computers: return "desktopcomputer"
    case .shared: return "square.and.arrow.down"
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
        if page == .awake {
          Label { Text(page.title) } icon: { AwakeMark(noctal: model.noctal) }
        } else {
          Label(page.title, systemImage: page.symbol)
        }
      }
      .safeAreaInset(edge: .bottom, spacing: 0) { NowLine(now: model.now) { model.page = .now } }
      .navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 240)
    } detail: {
      HubPage(model: model)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // The same sky as on the phone, and it turns with it.
        .onSky(Mood(model.now.doing))
        .navigationTitle((model.page ?? .home).heading)
    }
    .tint(.swoop)
  }
}
extension View {
  /// For a page with nothing to scroll. Without a scroll view, macOS paints a plain strip over the sky, behind the toolbar.
  func skyToTheTop() -> some View {
    GeometryReader { room in
      ScrollView { self.frame(maxWidth: .infinity, minHeight: room.size.height) }.scrollBounceBehavior(.basedOnSize)
    }
  }
}
private struct AwakeMark: View {
  @ObservedObject var noctal: Noctal
  var body: some View { Moon(isOn: noctal.state.isOn, size: 17, tint: .swoop) }
}
private struct HubPage: View {
  let model: HubModel
  var body: some View {
    switch model.page ?? .home {
    case .now: NowPage(model: model)
    case .home: HomePage(model: model)
    case .awake: AwakePage(noctal: model.noctal)
    case .chats: ChatsPage(plans: model.plans, book: model.chats)
    case .computers: ComputersPage(computers: model.computers)
    case .shared: SharedPage(inbox: model.inbox)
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
  /// As the phone calls it.
  private static let name = PhoneLink.name
  var body: some View {
    let stats = model.records.stats
    ScrollView {
      VStack(alignment: .leading, spacing: 24) {
        MoodHeader(mood: Mood(model.now.doing), name: Self.name, line: model.now.line) {
          Text(model.now.doing == .idle ? "Ready" : model.now.doing.title)
        }
        if stats.requests == 0 {
          Swoosh().frame(height: 200).frame(maxWidth: .infinity)
            .background { IconSky() }
            .clipShape(.rect(cornerRadius: .cardCorner, style: .continuous))
          Examples(title: "Press Control twice and type something like this. Or hold Control and Option and say it.")
        } else {
          VStack(spacing: 0) {
            Swoosh().frame(height: 112)
            Numbers(week: stats.weekRequests, streak: stats.streak, total: stats.requests).padding(.horizontal, 20).padding(.bottom, 18)
              // White words need a deeper blue than the sky has at its bright end.
              .background { LinearGradient(colors: [Color(light: 0x1138B4, dark: 0x0D2C8E).opacity(0), Color(light: 0x1138B4, dark: 0x0D2C8E).opacity(0.65)], startPoint: .top, endPoint: .bottom).padding(.top, -28) }
          }
          .background { IconSky() }
          .clipShape(.rect(cornerRadius: .cardCorner, style: .continuous))
          RequestsChart(points: stats.points).padding(20).card()
          RecentList(model: model, entries: model.recent)
        }
      }
      .padding(24)
      .frame(maxWidth: 820, alignment: .leading)
      .frame(maxWidth: .infinity)
    }
  }
}
private struct Numbers: View {
  let week: Int
  let streak: Int
  let total: Int
  var body: some View {
    HStack(alignment: .top, spacing: 24) {
      Number(value: week.formatted(), label: week == 1 ? "Request in 7 days" : "Requests in 7 days")
      Number(value: streak.formatted(), label: streak == 1 ? "Day in a row" : "Days in a row")
      Number(value: total.formatted(), label: "Since you started")
    }
  }
}
private struct Number: View {
  let value: String
  let label: String
  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(value).font(.title.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
      Text(label).font(.callout)
    }
    // On the icon’s blue, in both appearances.
    .foregroundStyle(.white)
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .combine)
  }
}
private struct RequestsChart: View {
  let points: [Journal.Point]
  @State private var over: Date?
  private var chosen: Journal.Point? {
    over.flatMap { date in points.first { Calendar.current.isDate($0.day, inSameDayAs: date) } }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .firstTextBaseline) {
        Text("Requests each day").font(.headline)
        Spacer()
        // The day under the pointer, in a place of its own so the chart never jumps.
        Text(chosen.map { "\($0.day.formatted(.dateTime.weekday(.wide).month().day())): \($0.requests.formatted()) " + ($0.requests == 1 ? "request" : "requests") } ?? "Last 14 days")
          .font(.callout).foregroundStyle(Color.onCard).monospacedDigit()
      }
      Chart(points) { point in
        BarMark(x: .value("Day", point.day, unit: .day), y: .value("Requests", point.requests), width: .fixed(20))
          .foregroundStyle(Color.swoop)
          .opacity(chosen == nil || chosen == point ? 1 : 0.4)
          .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4))
          .accessibilityLabel(point.day.formatted(.dateTime.weekday(.wide).month().day()))
          .accessibilityValue("\(point.requests) requests")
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
private struct RecentList: View {
  let model: HubModel
  let entries: [Journal.Entry]
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack {
        Text("Latest requests").font(.title3.bold())
        Spacer()
        Button("See all") { model.page = .history }.buttonStyle(.link)
      }
      if entries.isEmpty { Text("Your requests show up here once history is on.").foregroundStyle(Color.onSky) }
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
      Group {
        if searching {
          ContentUnavailableView(
            "No results", systemImage: "magnifyingglass", description: Text("Check the spelling or try other words.").foregroundStyle(Color.onSky))
        } else {
          ContentUnavailableView(
            "No history yet", systemImage: "clock", description: Text("What you ask shows up here, with what Swoop answered. It stays on this Mac.").foregroundStyle(Color.onSky))
        }
      }
      .skyToTheTop()
    } else {
      List {
        ForEach(days) { day in
          Section {
            ForEach(day.entries) { entry in
              EntryRow(entry: entry, lines: nil, copy: model.copy, delete: model.delete)
                .padding(.vertical, 6).listRowSeparator(.hidden)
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
    VStack(alignment: .leading, spacing: 3) {
      HStack(alignment: .top, spacing: 12) {
        if let text = entry.text {
          Text(lines == nil ? text : text.split(whereSeparator: \.isNewline).joined(separator: " ")).lineLimit(lines).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            // What was asked is a headline, as on the phone. What was dictated is only text.
            .font(entry.kind == .request ? .headline : .body)
        } else {
          Text("\(entry.words) words, not kept").foregroundStyle(Color.onSky)
        }
        Spacer(minLength: 0)
        if let text = entry.text { CopyButton(text: text, title: "Copy", over: over, copy: copy) }
      }
      Text(details).font(.callout).foregroundStyle(Color.onSky)
      // As wide as the other cards.
      if let reply = entry.reply { ReplyBox(reply: reply, over: over, copy: copy).padding(.top, 5) }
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
    ReplyCard(state: reply.failed ? .failed : .answered) {
      HStack(alignment: .top, spacing: 8) {
        VStack(alignment: .leading, spacing: 4) {
          if let text = reply.text {
            if !text.isEmpty {
              Text(text).lineLimit(whole ? nil : Self.short).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
          } else {
            Text("The answer looked private, so it wasn’t kept.").foregroundStyle(Color.onCard)
          }
          if !reply.steps.isEmpty {
            Text(reply.steps.joined(separator: "  →  ")).font(.callout).foregroundStyle(Color.onCard)
              .lineLimit(whole ? nil : 2).fixedSize(horizontal: false, vertical: true)
          }
          if isLong { Button(whole ? "Show Less" : "Show All") { whole.toggle() }.buttonStyle(.link).font(.callout) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        if let text = reply.text, !text.isEmpty { CopyButton(text: text, title: "Copy Answer", over: over, copy: copy) }
      }
    }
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
    Form {
      Section { AddWord(model: model, problem: model.problem) }
      Section("Your words") {
        ForEach(model.words) { word in
          WordRow(name: word.name, also: word.also, remove: model.remove)
        }
        if model.words.isEmpty { Text("No words yet. Add a name Swoop keeps getting wrong.").foregroundStyle(Color.onCard) }
      }
    }
    .cardForm()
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
        .foregroundStyle(Color.onCard)
      HStack {
        TextField("Word", text: $word, prompt: Text("Word, spelled right")).focused($typing).labelsHidden()
        TextField("Heard as", text: $heard, prompt: Text("Heard as, if it’s often wrong")).labelsHidden()
        Button("Add", action: add).disabled(word.trimmingCharacters(in: .whitespaces).isEmpty)
      }
      .textFieldStyle(.roundedBorder)
      .onSubmit(add)
      if !problem.isEmpty { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(Color.onCard) }
    }
    .padding(.vertical, 5)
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
        .foregroundStyle(Color.onCard).frame(maxWidth: .infinity, alignment: .leading)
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
    var id: String { keys + does }
  }
  private static let keys = AppDelegate.keys.map { Key(keys: $0.0, does: $0.1) }
  private static let words = [
    Key(keys: "“New line”", does: "Starts a new line. Say it twice, or “two shift enters”, for an empty line"),
    Key(keys: "“Press enter”", does: "At the end: sends it, after a short countdown"),
    Key(keys: "“Scratch that”", does: "Takes back the last thing you said"),
  ]
  private static let tasks = [
    Key(keys: "“After that, …”", does: "Does this once the running request is done"),
    Key(keys: "“Hold on”", does: "Pauses the running request. “Go on” continues it"),
    Key(keys: "“Stop”", does: "Ends the running request. What is in line waits, and what goes on by itself stays on"),
    Key(keys: "“Go on”, “Forget it”", does: "Does or drops what waits after “stop”, a restart or the Mac’s sleep"),
    Key(keys: "“Stop everything”", does: "Ends the running request and pauses all the rest until “go on”"),
    Key(keys: "“Pause everything”", does: "Everything rests until “go on”"),
    Key(keys: "“What are you doing?”", does: "Says what runs, what comes next and what Swoop watches"),
  ]
  private static let watching = [
    Key(keys: "“Tell me when …”", does: "Watches the window in front, for example “tell me when the export is done”"),
    Key(keys: "“Tell me every time …”", does: "Goes on watching after the first time, until “stop watching”"),
    Key(keys: "“Always approve what ChatGPT asks”", does: "Says yes to what Swoop knows is harmless, until “stop approving”"),
    Key(keys: "“Take me there”", does: "Opens what waits for you"),
    Key(keys: "“Remind me in 20 minutes to …”", does: "Says so then. “Cancel the reminder” ends it"),
    Key(keys: "“Keep my Mac awake”", does: "Add “for two hours”, “until 6 pm” or “until Claude is done”, and “then sleep”"),
  ]
  private static let finding = [
    Key(keys: "“Find that reel about …”", does: "Opens the note about something you shared from your iPhone"),
    Key(keys: "“What did I save about …?”", does: "Lists the notes that fit"),
    Key(keys: "“Open your settings”", does: "Opens this window. History, words and stats work too"),
  ]
  var body: some View {
    Form {
      Section("Keys") {
        ForEach(Self.keys) { ShortcutRow(keys: $0.keys, does: $0.does) }
      }
      ForEach([("After “type …”", Self.words), ("While Swoop works", Self.tasks), ("Next to everything else", Self.watching), ("Finding things", Self.finding)], id: \.0) { title, words in
        Section(title) { ForEach(words) { ShortcutRow(keys: $0.keys, does: $0.does) } }
      }
    }
    .cardForm()
  }
}
private struct ShortcutRow: View {
  let keys: String
  let does: String
  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 16) {
      Text(keys).fontWeight(.medium).frame(width: 210, alignment: .leading)
      Text(does).foregroundStyle(Color.onCard).frame(maxWidth: .infinity, alignment: .leading)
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
        LabeledContent {
          Button("Open Note…") { model.openControls() }
        } label: {
          Text(Controls.name)
          Text("Your note in Obsidian. Tick what Swoop may do, and which of your Mac’s pop-ups it presses Allow on.")
        }
        Picker("Type to Swoop with", selection: $model.opener) {
          ForEach(ShortcutFilter.Opener.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        LabeledContent {
          HStack {
            Slider(value: $model.loudness, in: 0...1, step: 0.05) { Text("Swoop’s volume") } onEditingChanged: { if !$0 { model.hearLoudness() } }
              .labelsHidden().frame(width: 180)
            Text(Loudness.words(model.loudness)).monospacedDigit().frame(width: 44, alignment: .trailing)
          }
        } label: {
          Text("Swoop’s volume")
          Text("How loud its sounds and voice are, compared with your Mac’s volume. Other apps stay as they are.")
        }
        LabeledContent {
          Button("Put It Back") { model.resetBox() }.disabled(!model.movedBox)
        } label: {
          Text("Where the box is")
          Text("Drag it anywhere, and it stays there. It starts at the bottom of the screen.")
        }
      }
      PasswordSection(model: model)
      PhoneSection(phone: model.phone, pair: model.pairPhone, forget: model.forgetPhone)
      ForEach(model.groups, id: \.group) { entry in
        Section(entry.group.rawValue) {
          ForEach(entry.switches) { SwitchRow(item: $0) }
          if entry.group == .voice {
            LabeledContent {
              Button("Edit…") { model.editPhrases() }
            } label: {
              Text("Phrases")
              Text("Short phrases that turn into longer text when you say “type …”.")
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
    .cardForm()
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
        Text("Talk to your Mac from your iPhone or iPad")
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
    VStack(spacing: 18) {
      Swoosh().frame(height: 84).padding(.horizontal, -24)
      Text("Pair your iPhone or iPad").font(.title2.bold())
      Image(nsImage: code.picture)
        .interpolation(.none).resizable().scaledToFit().frame(width: 260, height: 260)
        .padding(14).background(.white, in: .rect(cornerRadius: .cardCorner, style: .continuous))
        .accessibilityLabel("Pairing code")
      Text("Open the Camera app on it, point it at this code and tap “Open in Swoop”.")
        .multilineTextAlignment(.center)
      Text("Whoever scans this can control your Mac. It works once, for ten minutes.")
        .font(.callout).multilineTextAlignment(.center)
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
    // The first thing the phone shows looks like this too.
    .foregroundStyle(.white).background { IconSky() }.environment(\.colorScheme, .dark)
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
      Text("Swoop hears everyone again until it has learned your voice again.")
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
        Label("On", systemImage: "checkmark").foregroundStyle(Color.onCard)
      } else {
        Button("Allow…") { allow(permission.id) }
      }
    } label: {
      Text(permission.title)
      Text(permission.why)
    }
  }
}
