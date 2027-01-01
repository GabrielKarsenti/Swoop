import SwiftUI

/// The Mac itself: awake or asleep, what is left of the plans, and the chats on it.
struct CareView: View {
  enum Page: Hashable { case awake, options, chats, chat(OpenChat), usage(AwakeRule.Plan?), history(AwakeRule.Plan), table(UsageHistory.Sums.Table, AwakeRule.Plan, UsageHistory.Span) }
  let mac: Mac
  @Environment(\.dismiss) private var dismiss
  @State private var isAskingToSleep = false
  @State private var path = [Page]()
  /// What the Mac says didn't work.
  @State private var trouble: String?
  /// It answers, so it can be changed too.
  private var isThere: Bool { mac.isConnected || mac.isExample }
  private var care: MacCare? { isThere ? mac.care : mac.last?.care }
  private var usage: UsageReport? { isThere ? mac.usage : mac.last?.usage }

  var body: some View {
    NavigationStack(path: $path) {
      TimelineView(.periodic(from: .now, by: 30)) { time in
        SkyForm {
          if let care {
            if !isThere, let last = mac.last { LastSection(mac: mac, last: last, now: time.date) }
            if isThere {
              if let noctal = care.noctal, mac.tellsUsage {
                NoctalSection(mac: mac, noctal: noctal)
              } else {
                AwakeSection(mac: mac, care: care)
              }
              machine(care)
            }
            plans(care, time.date)
            if isThere { chats(time.date) }
            if isThere, !mac.tellsUsage {
              Section { NavigationLink("Lid, battery and heat", value: Page.options) }
              if let noctal = care.noctal {
                Section {
                  NavigationLink("Noctal", value: Page.awake)
                } footer: {
                  Text(NoctalForm.story(noctal) + (noctal.isOn ? " Sleep turns it off first." : "")).foregroundStyle(Color.onSky)
                }
              }
            }
          } else {
            ProgressView().frame(maxWidth: .infinity)
          }
        }
      }
      .refreshable {
        if mac.isConnected { await mac.checkUsage() } else { mac.connect() }
      }
      .navigationTitle(mac.isExample && !mac.isConnected ? String(localized: "Example") : mac.name)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .confirmationAction) { DoneButton() } }
      .navigationDestination(for: Page.self) { page in
        switch page {
        case .awake: AwakePage(mac: mac)
        case .options: CareOptions(mac: mac)
        case .chats: ChatsView(mac: mac)
        case .chat(let chat): ChatView(mac: mac, chat: chat)
        case .usage(let plan): UsageView(mac: mac, plan: plan)
        case .history(let plan): HistoryView(mac: mac, plan: plan)
        case .table(let table, let plan, let span): HistoryTable(mac: mac, table: table, plan: plan, span: span)
        }
      }
    }
    // The first screen shows it too, but that is under this one.
    .onChange(of: mac.notice) { _, new in if isThere { trouble = new } }
    .alert(trouble ?? "", isPresented: Binding(get: { trouble != nil }, set: { if !$0 { (trouble, mac.notice) = (nil, nil) } })) { Button("OK") {} }
    .onAppear { if !mac.isExample { mac.follow(true) } }
    .onDisappear { if !mac.isExample { mac.follow(false) } }
    .onChange(of: isThere) { _, isThere in
      go()
      if !isThere, mac.last == nil { dismiss() }
    }
    .onChange(of: mac.goes, initial: true) { go() }
  }
  /// To the page that a widget or a notification is about. The first one has the limits too, for as long as the Mac isn't there.
  private func go() {
    guard let place = mac.goes, isThere || place == .mac else { return }
    switch place {
    case .mac: path = []
    case .limits: path = [.usage(nil)]
    case .chats: path = [.chats]
    case .home, .ask: return
    }
    mac.goes = nil
  }

  private func machine(_ care: MacCare) -> some View {
    Section {
      if mac.isLocked {
        Button("Unlock", systemImage: "lock.open") {
          dismiss()
          mac.askPassword()
        }
      } else {
        Button("Lock", systemImage: "lock", action: mac.lock)
      }
      Button("Sleep", systemImage: "moon") { isAskingToSleep = true }
        .confirmationDialog("Put your Mac to sleep?", isPresented: $isAskingToSleep, titleVisibility: .visible) {
          Button("Put to Sleep") {
            dismiss()
            mac.sleep()
          }
        } message: {
          Text("Everything on it stops until it wakes. You can wake it from here only on the same Wi-Fi.")
        }
    } footer: {
      if let battery = care.battery { Text(care.isCharging ? "Battery at \(battery)%, plugged in" : "Battery at \(battery)%").foregroundStyle(Color.onSky) }
    }
  }
  private func plans(_ care: MacCare, _ now: Date) -> some View {
    Section {
      if let usage {
        ForEach(AwakeRule.Plan.allCases, id: \.self) { plan in
          NavigationLink(value: Page.usage(plan)) {
            PlanRow(plan: plan, window: usage.windows.first { $0.plan == plan && $0.isWeek }, rule: care.noctal?.rule.ends, now: now)
          }
        }
        NavigationLink("Usage and tokens", value: Page.usage(nil))
      } else {
        ForEach(care.limits) { LimitMeter(limit: $0) }
      }
    } header: {
      Text(usage == nil ? "Claude and ChatGPT" : "Left this week").foregroundStyle(Color.onSky)
    }
  }
  private func chats(_ now: Date) -> some View {
    Section {
      if let usage {
        let going = usage.jobs.filter(\.isGoing)
        if going.isEmpty { Text("Claude and Codex have nothing to do.").foregroundStyle(Color.onCard) }
        ForEach(going) { job in
          NavigationLink(value: Page.chat(OpenChat(job))) {
            VStack(alignment: .leading, spacing: 3) {
              Text(mac.title(job.title, job.plan)).lineLimit(2)
              Text("\(job.plan.title) · \(job.status(at: now))").font(.footnote).foregroundStyle(job.state == .waiting ? Color.ask : .onCard)
            }
          }
        }
      }
      NavigationLink(usage == nil ? "Chats" : "All chats", value: Page.chats)
    } header: {
      if usage != nil { Text("Working now").foregroundStyle(Color.onSky) }
    } footer: {
      if let last = mac.last, usage != nil, !mac.isExample { Text("Updated \(Words.age(last.at, at: now))").foregroundStyle(Color.onSky) }
    }
  }
}

/// What the Mac did when it was last heard from.
private struct LastSection: View {
  let mac: Mac
  let last: LastSeen
  let now: Date
  var body: some View {
    Section {
      Text(mac.phase == .asleep ? "Your Mac is asleep" : "Your Mac can’t be reached").font(.headline)
      Button(mac.phase == .asleep ? "Wake" : "Try Again", action: mac.connect).disabled(mac.phase == .looking)
    } footer: {
      let time = Words.time(last.at, at: now)
      Text(last.isAwake ? "It was kept awake when this was read at \(time)." : "It was free to sleep when this was read at \(time).").foregroundStyle(Color.onSky)
    }
  }
}

/// Keeping it awake, on a Mac that has Noctal in Swoop.
private struct NoctalSection: View {
  let mac: Mac
  let noctal: NoctalState
  var body: some View {
    Section {
      Toggle(isOn: Binding(get: { noctal.isOn }, set: { mac.tellNoctal($0 ? .on : .off) })) {
        Label {
          Text("Keep awake")
        } icon: {
          Moon(isOn: noctal.isOn).animation(.smooth, value: noctal.isOn)
        }
      }
      NavigationLink("When it stops, lid and battery", value: CareView.Page.awake)
    } footer: {
      VStack(alignment: .leading, spacing: 4) {
        if noctal.problem.isEmpty {
          Text(NoctalForm.story(noctal)).foregroundStyle(Color.onSky)
        } else {
          Text(noctal.problem).foregroundStyle(Color.wrong)
        }
        ForEach(noctal.lines ?? [], id: \.self) { Text($0).foregroundStyle(Color.onSky) }
      }
    }
    if let slow = noctal.throttled, !slow.isEmpty {
      Section {
        ForEach(slow, id: \.self) { name in Button("Open \(name) Again") { mac.tellNoctal(.relaunch(name)) } }
      } footer: {
        Text("It slows down pages nobody sees, so a chat on the web may stop with the lid closed. Opened again from here, it doesn’t.").foregroundStyle(Color.onSky)
      }
    }
  }
}
private struct AwakePage: View {
  let mac: Mac
  var body: some View {
    if let state = mac.care?.noctal {
      NoctalForm(state: state, tell: mac.tellNoctal, takesQuiet: mac.tellsUsage).onSky()
        .environment(\.findApps, mac.tellsHistory ? mac.findApps : nil)
        .navigationTitle(mac.tellsUsage ? "Keep awake" : "Noctal").navigationBarTitleDisplayMode(.inline)
    }
  }
}
private struct PlanRow: View {
  let plan: AwakeRule.Plan
  let window: UsageReport.Window?
  let rule: AwakeRule?
  let now: Date
  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      LabeledContent {
        Text(window.map { "\(Int($0.left.rounded()))%" } ?? "—").font(.title2.bold()).monospacedDigit().foregroundStyle(plan.tint)
          .contentTransition(.numericText())
      } label: {
        Text(plan.title)
      }
      Level(left: window?.left, tint: plan.tint, stop: window.flatMap { rule?.stop(at: $0) })
      if let window {
        if window.isOld(at: now) || window.resets == nil {
          Text("Read \(Words.age(window.measured, at: now))").font(.footnote).foregroundStyle(window.isOld(at: now) ? Color.ask : .onCard)
        } else if let resets = window.resets {
          Text("Starts over \(Words.time(resets, at: now))").font(.footnote).foregroundStyle(Color.onCard)
        }
      } else {
        Text("Not read yet").font(.footnote).foregroundStyle(Color.onCard)
      }
    }
    .padding(.vertical, 2)
    .accessibilityElement(children: .combine)
  }
}

// MARK: A Swoop on the Mac from before Noctal was in it

private struct AwakeSection: View {
  let mac: Mac
  let care: MacCare
  private var rule: AwakeRule { care.rule ?? AwakeRule() }
  private func change(_ edit: (inout AwakeRule) -> Void) {
    var new = rule
    edit(&new)
    mac.keepAwake(new)
  }
  private var low: Binding<String> {
    Binding(get: { rule.low.first.map { PlanLimit($0.plan, isWeek: $0.isWeek, used: 0).id } ?? "" }) { id in
      change { rule in rule.low = care.limits.first { $0.id == id }.map { [.init($0.plan, isWeek: $0.isWeek, left: rule.low.first?.left ?? 10)] } ?? [] }
    }
  }
  var body: some View {
    Section {
      Toggle("Keep awake", isOn: Binding(get: { care.rule != nil }, set: { mac.keepAwake($0 ? AwakeRule() : nil) }))
      if care.rule != nil {
        LabeledContent("Until") {
          Menu(rule.until?.formatted(date: .omitted, time: .shortened) ?? String(localized: "I turn it off")) {
            Button("I turn it off") { change { $0.until = nil } }
            ForEach([1, 2, 4, 8], id: \.self) { hours in
              Button(hours == 1 ? "In 1 hour" : "In \(hours) hours") { change { $0.until = Date().addingTimeInterval(Double(hours) * 3600) } }
            }
          }
        }
        Toggle("Until Claude and Codex are done", isOn: Binding(get: { rule.whenDone }, set: { on in change { $0.whenDone = on } }))
        if !care.limits.isEmpty {
          Picker("Until a plan runs low", selection: low) {
            Text("Never").tag("")
            ForEach(care.limits) { Text($0.title).tag($0.id) }
          }
        }
        Toggle("Then put it to sleep", isOn: Binding(get: { rule.thenSleep }, set: { on in change { $0.thenSleep = on } }))
      }
    } footer: {
      Text(care.note.isEmpty ? String(localized: "Also with the lid closed.") : care.note).foregroundStyle(Color.onSky)
    }
  }
}
private struct CareOptions: View {
  let mac: Mac
  var body: some View {
    SkyForm {
      if let care = mac.care {
        Section {
          ForEach(care.switches) { item in Toggle(item.title, isOn: Binding(get: { item.isOn }, set: { mac.flip(item.id, $0) })) }
        }
        Section {
          level("Low Power Mode under", [0, 20, 30, 40, 50, 60], care.saver) { mac.setLevels(saver: $0, floor: care.floor) }
          level("Stop keeping awake under", [0, 5, 10, 15, 20, 30], care.floor) { mac.setLevels(saver: care.saver, floor: $0) }
        } footer: {
          Text("Choose apps to pause and your hotspot in Swoop on your Mac.").foregroundStyle(Color.onSky)
        }
      }
    }
    .navigationTitle("Lid, battery and heat")
    .navigationBarTitleDisplayMode(.inline)
  }
  private func level(_ title: LocalizedStringKey, _ levels: [Int], _ now: Int, set: @escaping @MainActor @Sendable (Int) -> Void) -> some View {
    Picker(title, selection: Binding(get: { now }, set: set)) {
      ForEach(Set(levels + [now]).sorted(), id: \.self) { level in
        if level == 0 { Text("Never").tag(0) } else { Text("\(level)%").tag(level) }
      }
    }
  }
}

