import AppKit
import Policy
import SwiftUI

/// Everything that is going on, in one place, with a way to stop each of it.
struct NowPage: View {
  let model: HubModel
  @State private var next = ""
  @State private var confirms = false
  @State private var forgets = false
  @State private var showsAll = false
  private var now: Now { model.now }
  private var overseer: Overseer { model.overseer }

  var body: some View {
    Form {
      // On the sky, as on the phone.
      Section {} header: { NowHead(model: model) }
      if !now.needs.isEmpty {
        Section("Waits for you") {
          ForEach(now.needs) { need in
            HStack(alignment: .top) {
              Text(need.title).fixedSize(horizontal: false, vertical: true)
              Spacer(minLength: 12)
              Button("Show") { model.show(need) }
            }
          }
        }
      }
      if let old = now.offered { Section("From before") { offer(old) } }
      if now.isBusy || !now.reading.isEmpty { Section("Right now") { running } }
      Section {
        ForEach(Array(now.queue.enumerated()), id: \.offset) { n, text in
          HStack {
            Text("\(n + 1)").foregroundStyle(Color.onCard).monospacedDigit()
            Text(text)
            Spacer()
            Button("Remove", systemImage: "xmark") { model.removeNext(n, text) }.labelStyle(.iconOnly).buttonStyle(.borderless)
          }
        }
        HStack {
          TextField("Add a request", text: $next, prompt: Text("Something to do after this")).labelsHidden().onSubmit(add)
          Button("Add", action: add).disabled(next.trimmingCharacters(in: .whitespaces).isEmpty)
        }
      } header: {
        Text("Next")
      } footer: {
        // While something runs or is open from before, “forget it” is about that.
        Text(!now.isQueueHeld || now.queue.isEmpty ? "Or say “after that, …” while Swoop is busy." : now.isBusy || now.offered != nil ? "These wait for your “go on”." : "These wait for your “go on”. “Forget it” drops the first one.")
          .foregroundStyle(Color.onSky).frame(maxWidth: .infinity, alignment: .leading)
      }
      Section {
        Toggle(isOn: alerts(.claude)) {
          Text("Tell me when Claude waits for me")
          Text("When a Claude Code chat needs a permission or has a question. Swoop never presses Allow for Claude by itself, so that check stays yours.")
        }
        Toggle(isOn: alerts(.chatgpt)) {
          Text("Tell me when ChatGPT waits for me")
          Text(overseer.sight == .covered || overseer.sight == .away ? "I can’t see its window yet. Open ChatGPT once." : "When its app asks something on this Mac.")
        }
        Toggle(isOn: Binding(get: { overseer.apps(.chatgpt) != nil }, set: { if $0 { confirms = true } else { overseer.end([.chatgpt], alerts: false) } })) {
          Text("Say yes to what ChatGPT asks")
          Text(times(.chatgpt) ?? "Only what it knows is harmless: reading, building, testing and looking things up. Edits and everything else stay with you.")
        }
        if overseer.apps(.chatgpt) != nil {
          AppPicks(
            asker: .chatgpt, overseer: overseer, title: "Apps ChatGPT may use for a whole chat",
            detail: overseer.apps(.chatgpt)?.contains(Standing.allApps) == true
              ? "When it asks “Allow ChatGPT to use …?”, Swoop says yes for that chat. It still asks you about apps that run commands or keep passwords, Claude and Swoop."
              : "When it asks “Allow ChatGPT to use …?” for one of these, Swoop says yes for that chat. It asks you about all others.")
        }
        AppPicks(
          asker: .mac, overseer: overseer, isAllowed: model.mayAnswerMac, title: "Say yes to macOS’s pop-ups for these apps",
          detail: model.mayAnswerMac
            ? "Only for files and folders, your network, the data of other apps and notifications. To let one app control another, add both. Never for the camera, the microphone, your screen, passwords or an app from the internet, and never for apps that run commands."
            : "First let Swoop answer macOS’s own pop-ups. It tells you what that means before you say yes.", allow: model.allowMac)
      } header: {
        Text("Always on")
      } footer: {
        Text("These go on next to anything else you ask for, and after a restart.").foregroundStyle(Color.onSky).frame(maxWidth: .infinity, alignment: .leading)
      }
      if !now.waiting.isEmpty || !now.awake.isEmpty { Section("Waiting and watching") { waiting } }
      Section {
        if overseer.events.isEmpty { Text("Nothing yet").foregroundStyle(Color.onCard) }
        ForEach(overseer.events.prefix(showsAll ? 200 : 20)) { EventRow(event: $0) }
        if !showsAll, overseer.events.count > 20 { Button("Show All \(overseer.events.count)") { showsAll = true }.buttonStyle(.link) }
      } header: {
        HStack {
          Text("Lately")
          Spacer()
          if !overseer.events.isEmpty { Button("Clear") { overseer.forgetEvents() }.buttonStyle(.link) }
        }
      }
      Section("What the icon in the menu bar means") {
        ForEach([Doing.working, .asking, .watching, .paused, .idle, .closed], id: \.self) { Legend(doing: $0) }
      }
    }
    .cardForm()
    .confirmationDialog("Let Swoop say yes to ChatGPT?", isPresented: $confirms) {
      Button("Say Yes for Me") { overseer.approve(.chatgpt) }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("Swoop says yes only to what it knows: commands that read, build or test, and tools that look something up. It leaves edits and everything else to you. A build or a test runs the project’s own code, so use this with projects you trust. Everything it approves is listed under Lately.")
    }
  }
  private func add() {
    if model.addNext(next) { next = "" }
  }
  private func alerts(_ asker: Standing.Asker) -> Binding<Bool> {
    Binding(get: { overseer.tells(asker) }) { on in
      if on { return overseer.alert(asker) }
      if let task = overseer.tasks.first(where: { $0.job == .alert(asker) }) { overseer.end(task.id) }
    }
  }
  private func times(_ asker: Standing.Asker) -> String? {
    guard let task = overseer.tasks.first(where: { if case .approve(asker, _) = $0.job { true } else { false } }), let last = task.last else { return nil }
    return "\(task.times) so far, the last one " + last.formatted(.relative(presentation: .named)) + "."
  }
  @ViewBuilder private func offer(_ old: Unfinished) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(old.story).fixedSize(horizontal: false, vertical: true)
      if !old.done.isEmpty { Text("Done: " + old.done.suffix(6).joined(separator: ", ")).font(.callout).foregroundStyle(Color.onCard) }
      HStack {
        Button("Go On") { model.goOn(old) }.disabled(now.isBusy)
        Button("Forget It") { model.forget() }
      }
    }
  }
  @ViewBuilder private var running: some View {
    if now.isBusy {
      HStack(alignment: .top) {
        VStack(alignment: .leading, spacing: 3) {
          Text(now.request.isEmpty ? "A request" : now.request).lineLimit(3)
          Text(now.isHeld ? "Paused" : now.progress).font(.callout).foregroundStyle(Color.onCard)
          if !now.steps.isEmpty { Text("Done: " + now.steps.suffix(5).joined(separator: ", ")).font(.callout).foregroundStyle(Color.onCard).lineLimit(2) }
        }
        Spacer()
        Button(now.isHeld ? "Go On" : "Pause") { model.hold(!now.isHeld) }
        Button("Stop") { model.stopRequest() }
      }
    }
    if !now.reading.isEmpty { LabeledContent("Shared from your iPhone", value: now.reading) }
  }
  @ViewBuilder private var waiting: some View {
    ForEach(now.waiting) { row in
      HStack {
        Image(systemName: row.symbol).foregroundStyle(Color.onCard).frame(width: 20)
        VStack(alignment: .leading, spacing: 2) {
          Text(row.title).lineLimit(2)
          Text(row.detail).font(.callout).foregroundStyle(Color.onCard)
        }
        Spacer()
        Button("End") { model.cancelWaiting(row.id) }
      }
    }
    if !now.awake.isEmpty {
      HStack {
        Moon(isOn: true, size: 18, tint: .onCard).frame(width: 20)
        Text("Keeps your Mac awake " + now.awake)
        Spacer()
        Button("End") { Task { try? await model.noctal.allow() } }
      }
    }
  }
}
private struct NowHead: View {
  let model: HubModel
  var body: some View {
    let now = model.now
    HStack(spacing: 14) {
      MoodBadge(mood: Mood(now.doing), side: 44)
      VStack(alignment: .leading, spacing: 3) {
        Text(now.doing.title).font(.title3.bold())
        Text(now.line.isEmpty ? now.doing.meaning : now.line).font(.body).foregroundStyle(Color.onSky).fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: 12)
      if now.isPaused || now.isHeld || now.isQueueHeld && !now.queue.isEmpty {
        Button("Go On") { model.goOn() }.keyboardShortcut(.defaultAction)
      } else if now.doing != .idle {
        Button("Pause Everything") { model.pauseAll() }
      }
    }
    .padding(.vertical, 4)
    .accessibilityElement(children: .contain)
  }
}
/// Apps the person says yes for, one by one.
private struct AppPicks: View {
  let asker: Standing.Asker
  let overseer: Overseer
  var isAllowed = true
  let title, detail: String
  var allow: () -> Void = {}
  private var chosen: [String] { overseer.apps(asker) ?? [] }
  private var others: [String] {
    NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap(\.localizedName)
      .filter { name in !AppDelegate.isOffLimits(name) && !chosen.contains(name) && (asker != .chatgpt || name != "ChatGPT") }.sorted()
  }
  var body: some View {
    HStack(alignment: .top) {
      VStack(alignment: .leading, spacing: 3) {
        Text(title)
        Text(detail).font(.callout).foregroundStyle(Color.onCard).fixedSize(horizontal: false, vertical: true)
        ForEach(chosen, id: \.self) { name in
          HStack(spacing: 6) {
            Text(name)
            Button("Remove \(name)", systemImage: "xmark.circle.fill") { remove(name) }.labelStyle(.iconOnly).buttonStyle(.borderless)
          }
        }
      }
      Spacer()
      if isAllowed {
        Menu("Add App") {
          if !chosen.contains(Standing.allApps) {
            Button(Standing.allApps) { overseer.approve(asker, apps: [Standing.allApps]) }
            Divider()
          }
          ForEach(others, id: \.self) { name in Button(name) { overseer.approve(asker, apps: [name]) } }
        }
        .fixedSize()
      } else {
        Button("Turn On…", action: allow)
      }
    }
  }
  private func remove(_ name: String) { overseer.leave(asker, app: name) }
}
private struct EventRow: View {
  let event: Overseer.Event
  private var symbol: String {
    switch event.kind {
    case .approved: return "checkmark.circle"
    case .left: return "hand.raised"
    case .told: return "bell"
    case .watched: return "eye"
    case .resumed: return "arrow.clockwise"
    case .finished: return "doc.text"
    case .began: return "play.circle"
    }
  }
  var body: some View {
    HStack(alignment: .top) {
      Image(systemName: symbol).foregroundStyle(Color.onCard).frame(width: 20)
      VStack(alignment: .leading, spacing: 2) {
        Text(event.text).fixedSize(horizontal: false, vertical: true)
        if !event.detail.isEmpty { Text(event.detail).font(.callout).foregroundStyle(Color.onCard).lineLimit(2).textSelection(.enabled) }
      }
      Spacer()
      Text(event.at, format: .relative(presentation: .named)).font(.callout).foregroundStyle(Color.onCard)
    }
  }
}
private struct Legend: View {
  let doing: Doing
  var body: some View {
    HStack(spacing: 12) {
      Group {
        if doing == .closed { Text("–").foregroundStyle(Color.onCard) } else { Image(nsImage: StateIcon.bar(doing)).renderingMode(.template) }
      }
      .frame(width: 44)
      .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 1) {
        Text(doing.title)
        Text(doing.meaning).font(.callout).foregroundStyle(Color.onCard)
      }
    }
  }
}
/// At the bottom of the sidebar, on every page.
struct NowLine: View {
  let now: Now
  let open: () -> Void
  var body: some View {
    Button(action: open) {
      HStack(spacing: 8) {
        MoodBadge(mood: Mood(now.doing), side: 26)
        VStack(alignment: .leading, spacing: 0) {
          Text(now.doing.title).font(.callout.weight(.medium)).lineLimit(1)
          if !now.line.isEmpty { Text(now.line).font(.caption).foregroundStyle(Color.onSky).lineLimit(2) }
        }
        Spacer(minLength: 0)
      }
      .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .padding(.horizontal, 14).padding(.vertical, 10)
    .help("Show everything that is going on")
  }
}
