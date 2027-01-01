import SwiftUI

#if os(macOS)
  import NoctalKit
  import Policy
#endif

extension EnvironmentValues {
  /// Gets the apps on the Mac, to choose from. Nil with a Mac that can't tell.
  @Entry var findApps: (@MainActor () async -> [NoctalSetup.App])?
}

/// Everything in Noctal, the same on the Mac, the iPhone and the iPad.
struct NoctalForm: View {
  let state: NoctalState
  let tell: (NoctalWish) -> Void
  /// A Mac from before 4.4 has its own fixed time.
  var takesQuiet = true
  #if os(macOS)
    let open: (NoctalHost.Window) -> Void
  #endif
  /// What was just chosen, until Noctal has answered.
  @State private var mine: NoctalState?
  private var shown: NoctalState { mine ?? state }

  private func change(_ edit: (inout NoctalState) -> Void) {
    let old = shown
    var new = old
    edit(&new)
    mine = new
    if old.isOn != new.isOn { tell(new.isOn ? .on : .off) }
    if old.rule != new.rule { tell(.rule(from: old.rule, to: new.rule)) }
    if old.logo != new.logo, let logo = new.logo { tell(.logo(logo.follows ? nil : logo.percent)) }
    if let before = old.setup?.settings, let after = new.setup?.settings, before != after { tell(.options(from: before, to: after)) }
  }
  private func bind<Value>(_ path: WritableKeyPath<NoctalState, Value>) -> Binding<Value> {
    Binding(get: { shown[keyPath: path] }) { value in change { $0[keyPath: path] = value } }
  }
  var body: some View {
    Form {
      Section {
        Toggle("Keep the Mac awake", isOn: bind(\.isOn))
        RuleRows(rule: bind(\.rule), lengths: shown.setup?.settings.presets ?? [], takesQuiet: takesQuiet)
      } footer: {
        Under(shown.problem.isEmpty ? NoctalForm.story(shown) : shown.problem, isWrong: !shown.problem.isEmpty)
      }
      // The phone has both of these on the page before.
      #if os(macOS)
        NowRows(state: shown, tell: tell)
        Section("Its windows") {
          Button("Usage and tokens…") { open(.usage) }
          Button("Claude and Codex chats…") { open(.chats) }
          Button("Noctal for iPhone…") { open(.phone) }
          Button("Noctal settings…") { open(.settings) }
        }
      #endif
      if let setup = shown.setup {
        #if os(macOS)
          LogoSection { Under("It stays lit with the lid closed while “Keep the screen on too” is on. The screen itself goes dark. Wattwind shows the same setting.") }
        #else
          if let logo = shown.logo { LogoRows(logo: Binding(get: { logo }, set: { new in change { $0.logo = new } })) }
        #endif
        SetupRows(setup: setup, options: Binding(get: { shown.setup?.settings ?? setup.settings }) { new in change { $0.setup?.settings = new } }) { tell(.hotspot(name: $0, password: $1)) }
      } else {
        Section { ProgressView().frame(maxWidth: .infinity) }
      }
    }
    #if os(macOS)
      .cardForm()
    #else
      .formStyle(.grouped)
      // The keyboard would cover half of the rows.
      .scrollDismissesKeyboard(.immediately)
    #endif
    .onChange(of: state) { mine = nil }
  }
  static func story(_ state: NoctalState) -> String {
    state.isOn ? "Noctal keeps the Mac awake " + state.rule.story + (state.rule.ends.thenSleep ? ", then puts it to sleep." : ".") : "Noctal is off."
  }
}

#if os(macOS)
  /// What it is doing right now, and the browsers that slow it down.
  private struct NowRows: View {
    let state: NoctalState
    let tell: (NoctalWish) -> Void
    var body: some View {
      let (lines, slow) = (state.lines ?? [], state.throttled ?? [])
      if !lines.isEmpty || !slow.isEmpty {
        Section("Right now") {
          ForEach(lines, id: \.self) { Text($0) }
          ForEach(slow, id: \.self) { name in
            LabeledContent("\(name) slows down pages you don’t see") { Button("Open It Again") { tell(.relaunch(name)) } }
          }
        }
      }
    }
  }
#endif
#if !os(macOS)
  /// How bright the Apple logo on the Mac's lid is.
  private struct LogoRows: View {
    @Binding var logo: NoctalLogo
    /// Where the slider is until it is let go.
    @State private var dragged: Double?
    private func words(_ percent: Double) -> String { percent.rounded() == 0 ? "Off" : "\(Int(percent.rounded()))%" }
    var body: some View {
      let shown = dragged ?? Double(logo.percent)
      Section {
        VStack(alignment: .leading, spacing: 6) {
          LabeledContent("Brightness") { Text(words(shown)).monospacedDigit() }.accessibilityHidden(true)
          Slider(value: Binding(get: { shown }, set: { dragged = $0 }), in: 0...100, step: 1) { isDragging in
            guard !isDragging, let new = dragged else { return }
            logo = NoctalLogo(percent: Int(new.rounded()), follows: false)
            dragged = nil
          }
          .accessibilityLabel("Apple logo brightness").accessibilityValue(words(shown))
        }
        Toggle("Follow the screen and the room", isOn: Binding(get: { logo.follows }, set: { logo = NoctalLogo(percent: logo.percent, follows: $0) }))
      } header: {
        Text("Apple logo on the lid")
      } footer: {
        if let problem = logo.problem {
          Under(problem, isWrong: true)
        } else if let actual = logo.heldBackAt {
          Under("It is at \(actual)% now. macOS goes the rest of the way when the light in the room changes or the screen wakes up.")
        } else {
          Under("It stays lit with the lid closed while “Keep the screen on too” is on.")
        }
      }
    }
  }
#endif
private struct RuleRows: View {
  @Binding var rule: NoctalRule
  /// In seconds.
  let lengths: [Int]
  let takesQuiet: Bool
  private var quiet: Binding<Int> {
    Binding(get: { rule.quiet ?? NoctalRule.usualQuiet }, set: { rule.quiet = $0 == NoctalRule.usualQuiet ? nil : $0 })
  }
  private var time: String {
    if let minutes = rule.minutes { return NoctalRule.words(minutes) }
    guard let until = rule.ends.until else { return "I turn it off" }
    return Calendar.current.isDateInToday(until) ? until.formatted(date: .omitted, time: .shortened) : until.formatted(.dateTime.weekday().hour().minute())
  }
  private func set(_ until: Date?, _ minutes: Int?) {
    var new = rule
    (new.ends.until, new.minutes) = (until, minutes)
    rule = new
  }
  var body: some View {
    RowMenu(title: "Until", value: time) {
      Button("I turn it off") { set(nil, nil) }
      ForEach(lengths, id: \.self) { length in Button("For " + NoctalRule.words(length / 60)) { set(nil, length / 60) } }
      Button("A time") { set(Date().addingTimeInterval(3600), nil) }
    }
    if let until = rule.ends.until {
      DatePicker("Time", selection: Binding(get: { until }, set: { set($0, nil) }), in: Date()...)
    }
    Toggle("Until Claude and Codex are done", isOn: $rule.ends.whenDone)
    if rule.ends.whenDone, takesQuiet {
      Picker("Done when quiet for", selection: quiet) {
        ForEach(Set([10, 30, 60, 120, 300, 600, 1800, 3600, quiet.wrappedValue]).sorted(), id: \.self) { seconds in
          Text(seconds % 60 == 0 ? NoctalRule.words(seconds / 60) : "\(seconds) seconds").tag(seconds)
        }
      }
    }
    ForEach(AwakeRule.Plan.allCases, id: \.self) { plan in PlanRows(plan: plan, low: $rule.ends.low) }
    Toggle("Then put it to sleep", isOn: $rule.ends.thenSleep)
  }
}
private struct PlanRows: View {
  let plan: AwakeRule.Plan
  @Binding var low: [AwakeRule.Low]
  private var mine: AwakeRule.Low? { low.first { $0.plan == plan } }
  private func set(_ new: AwakeRule.Low?) { low = low.filter { $0.plan != plan } + [new].compactMap { $0 } }
  var body: some View {
    Picker("Until \(plan.title) runs low", selection: Binding(get: { mine?.isWeek }, set: { isWeek in set(isWeek.map { .init(plan, isWeek: $0, left: mine?.left ?? 10) }) })) {
      Text("Never").tag(Bool?.none)
      Text("5 hours").tag(Bool?.some(false))
      Text("This week").tag(Bool?.some(true))
    }
    if let mine {
      Picker("\(plan.title) has left", selection: Binding(get: { mine.left }, set: { set(.init(plan, isWeek: mine.isWeek, left: $0)) })) {
        ForEach(Set([1, 5, 10, 15, 20, 25, 30, 40, 50, mine.left]).sorted(), id: \.self) { Text("\($0)%").tag($0) }
      }
    }
  }
}

private struct SetupRows: View {
  let setup: NoctalSetup
  @Binding var options: NoctalOptions
  let join: (String, String) -> Void
  var body: some View {
    Section {
      Toggle("Turn off the screen and keyboard light", isOn: $options.darkenDisplay)
      Toggle("Mute the sound", isOn: $options.mute)
      Toggle("Use Low Power Mode", isOn: $options.lowPowerLidClosed)
      Toggle("Pause Docker", isOn: $options.pauseDocker)
      Toggle(isOn: $options.freezeOthers) {
        Text("Pause other apps")
        if !setup.wouldFreeze.isEmpty { Text("Right now: " + setup.wouldFreeze.formatted(.list(type: .and))) }
      }
      AppRows(title: "Always pause", options: $options, list: \.freezeList, other: \.agentList, setup: setup)
      AppRows(title: "Never pause", options: $options, list: \.agentList, other: \.freezeList, setup: setup)
    } header: {
      Text("With the lid closed")
    } footer: {
      if (options.freezeList + options.agentList).contains(NoctalOptions.allApps) { Under("“All Apps” leaves out the apps you picked in the other list. Apple’s own apps never pause.") }
    }
    Section("Battery and heat") {
      LevelRow(title: "Use Low Power Mode under", level: $options.lowPowerFloor)
      LevelRow(title: "Turn Noctal off under", level: $options.endFloor)
      Toggle("Protect the Mac from heat", isOn: $options.thermalRules)
    }
    Section {
      SpotRows(name: $options.hotspotName, lacksPassword: setup.lacksPassword == true, join: join)
    } header: {
      Text("When the Wi-Fi is gone")
    } footer: {
      Under("On the iPhone, turn on Allow Others to Join under Personal Hotspot, and keep that page open until the Mac has joined.")
    }
    Section("General") {
      Toggle("Keep the screen on too", isOn: $options.keepDisplayAwake)
      Toggle("Open Swoop when you log in to the Mac", isOn: $options.launchAtLogin)
    }
    Section("Timer lengths") {
      LengthRows(lengths: $options.presets, longest: setup.longest)
      Picker("Usual length", selection: $options.defaultPreset) {
        ForEach(Set(options.presets + [options.defaultPreset]).sorted(), id: \.self) { Text(NoctalRule.words($0 / 60)).tag($0) }
      }
    }
    Section("The old Noctal for iPhone") {
      Toggle("Show chat titles there", isOn: $options.includeTitles)
      Toggle("Reach the Mac from anywhere with it", isOn: $options.reachAway)
    }
    Section {
      PaneRows(panes: $options.tmuxTargets)
      Picker("After being offline for", selection: $options.nudgeSeconds) {
        ForEach(Set([30, 60, 90, 120, 300, 600, options.nudgeSeconds]).sorted(), id: \.self) { Text("\($0) seconds").tag($0) }
      }
    } header: {
      Text("tmux")
    } footer: {
      Under("Noctal types “continue” in these panes once the Mac is online again.")
    }
  }
}
private struct LevelRow: View {
  let title: String
  @Binding var level: Int
  var body: some View {
    Picker(title, selection: $level) {
      ForEach(Set(Array(stride(from: 0, through: 60, by: 5)) + [level]).sorted(), id: \.self) { Text($0 == 0 ? "Never" : "\($0)%").tag($0) }
    }
  }
}
/// A menu in a row of its own. On the iPhone all of the row opens it, not only its words.
private struct RowMenu<Choices: View>: View {
  let title: String
  var value: String?
  @ViewBuilder let choices: Choices
  var body: some View {
    #if os(iOS)
      Menu { choices } label: {
        HStack(spacing: 6) {
          if value == nil { Text(title) } else { Text(title).foregroundStyle(Color.primary) }
          Spacer(minLength: 8)
          if let value {
            Text(value)
            Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.medium)).accessibilityHidden(true)
          }
        }
        .frame(minHeight: 34).contentShape(.rect)
      }
      // As high as the other rows, with more room for a finger than its words take.
      .padding(.vertical, -7)
    #else
      if let value { LabeledContent(title) { Menu(value) { choices }.fixedSize() } } else { Menu(title) { choices }.fixedSize() }
    #endif
  }
}
/// One entry of a list, with a button that takes it out.
private struct EntryRow: View {
  let title: String
  var button: String?
  let remove: () -> Void
  var body: some View {
    LabeledContent {
      Button(button ?? "Remove \(title)", systemImage: "minus.circle", action: remove).labelStyle(.iconOnly).buttonStyle(.borderless)
    } label: {
      Text(title).foregroundStyle(Color.onCard)
    }
  }
}
private struct AppRows: View {
  let title: String
  @Binding var options: NoctalOptions
  let list: WritableKeyPath<NoctalOptions, [String]>
  let other: WritableKeyPath<NoctalOptions, [String]>
  let setup: NoctalSetup
  @Environment(\.findApps) private var findApps
  @State private var isChoosing = false
  /// Chosen here, so the Mac hasn't told their names yet.
  @State private var chosen = [NoctalSetup.App]()
  private var apps: [String] { options[keyPath: list] }
  /// An app is on one of the two lists at most.
  private func add(_ id: String) {
    var new = options
    new[keyPath: other].removeAll { $0 == id }
    new[keyPath: list].append(id)
    options = new
  }
  private var names: [String: String] { Dictionary((setup.listed + setup.running + chosen + [.init(id: NoctalOptions.allApps, name: "All Apps")]).map { ($0.id, $0.name) }) { first, _ in first } }
  var body: some View {
    DisclosureGroup {
      // Noctal's own lists have apps that aren't on this Mac.
      ForEach(apps.filter { names[$0] != nil }, id: \.self) { id in EntryRow(title: names[id] ?? id) { options[keyPath: list].removeAll { $0 == id } } }
      RowMenu(title: "Add an app") {
        if !apps.contains(NoctalOptions.allApps) {
          Button("All Apps") { add(NoctalOptions.allApps) }
          Divider()
        }
        ForEach(setup.running.filter { !apps.contains($0.id) }) { app in Button(app.name) { add(app.id) } }
        if findApps != nil {
          Divider()
          Button("Another app…") { isChoosing = true }
        }
      }
      .sheet(isPresented: $isChoosing) {
        if let findApps {
          AppChooser(title: title, taken: apps, find: findApps) { app in
            chosen.append(app)
            add(app.id)
          }
        }
      }
    } label: {
      LabeledContent(title) {
        if apps.contains(NoctalOptions.allApps) { Text("All Apps") } else { Text(apps.count { names[$0] != nil }, format: .number) }
      }
    }
  }
}
/// All apps on the Mac, for one that isn't open right now.
private struct AppChooser: View {
  let title: String
  let taken: [String]
  let find: @MainActor () async -> [NoctalSetup.App]
  let choose: (NoctalSetup.App) -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var all: [NoctalSetup.App]?
  @State private var search = ""
  var body: some View {
    let found = (all ?? []).filter { !taken.contains($0.id) && (search.isEmpty || $0.name.localizedStandardContains(search)) }
    NavigationStack {
      List(found) { app in
        Button(app.name) {
          choose(app)
          dismiss()
        }
        .foregroundStyle(Color.primary)
      }
      .overlay {
        if all == nil {
          ProgressView()
        } else if found.isEmpty {
          if search.isEmpty { ContentUnavailableView("Your Mac didn’t list its apps", systemImage: "app.dashed") } else { ContentUnavailableView.search(text: search) }
        }
      }
      .searchable(text: $search)
      .navigationTitle(title)
      .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } } }
    }
    #if os(macOS)
      .frame(width: 340, height: 420)
    #endif
    .task { all = await find() }
  }
}
private struct LengthRows: View {
  @Binding var lengths: [Int]
  let longest: Int
  private var others: [Int] { [15, 30, 45, 60, 90, 120, 180, 240, 360, 480, 720, 1440, 2880, 4320, 10_080].map { $0 * 60 }.filter { !lengths.contains($0) && $0 <= longest } }
  var body: some View {
    ForEach(lengths, id: \.self) { length in EntryRow(title: NoctalRule.words(length / 60)) { lengths.removeAll { $0 == length } } }
    RowMenu(title: "Add a length") {
      ForEach(others, id: \.self) { length in Button(NoctalRule.words(length / 60)) { lengths = (lengths + [length]).sorted() } }
    }
  }
}
private struct PaneRows: View {
  @Binding var panes: [String]
  @State private var new = ""
  @FocusState private var isTyping: Bool
  private var clean: String { new.trimmingCharacters(in: .whitespacesAndNewlines) }
  private func add() {
    guard !clean.isEmpty, !panes.contains(clean) else { return }
    panes.append(clean)
    (new, isTyping) = ("", false)
  }
  var body: some View {
    ForEach(panes, id: \.self) { pane in EntryRow(title: pane) { panes.removeAll { $0 == pane } } }
    HStack {
      TextField("Pane", text: $new, prompt: Text("work:1.0")).autocorrectionDisabled().focused($isTyping).onSubmit(add).accessibilityLabel("Pane")
      Button("Add", action: add).disabled(clean.isEmpty)
    }
  }
}
private struct SpotRows: View {
  @Binding var name: String
  let lacksPassword: Bool
  let join: (String, String) -> Void
  @State private var wanted = ""
  @State private var password = ""
  @FocusState private var isTyping: Bool
  private var clean: String { wanted.trimmingCharacters(in: .whitespacesAndNewlines) }
  var body: some View {
    if !name.isEmpty { EntryRow(title: lacksPassword ? "“\(name)” needs its password" : "Joins “\(name)”", button: "Stop using this hotspot") { name = "" } }
    TextField("Hotspot name", text: $wanted).autocorrectionDisabled().focused($isTyping)
      .onChange(of: lacksPassword, initial: true) { if lacksPassword, wanted.isEmpty { wanted = name } }
    // Said to be a one-time code, or the iPhone offers to save a hotspot's password as a sign-in.
    SecureField("Password", text: $password).textContentType(.oneTimeCode).focused($isTyping)
    Button(name.isEmpty || clean == name ? "Join this hotspot" : "Join this one instead") {
      join(clean, password)
      (wanted, password, isTyping) = ("", "", false)
    }
    .disabled(clean.isEmpty || password.count < 8)
  }
}
/// A line under a section. The Mac would set it large and to the right.
private struct Under: View {
  private let (text, isWrong): (String, Bool)
  init(_ text: String, isWrong: Bool = false) { (self.text, self.isWrong) = (text, isWrong) }
  var body: some View {
    Text(text).foregroundStyle(isWrong ? Color.wrong : Color.onSky)
      #if os(macOS)
        .font(.callout).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
      #endif
  }
}
