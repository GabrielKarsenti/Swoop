import AppKit
import Policy
import SwiftUI

/// Pictures of Swoop's window with made-up entries, to look at. Nothing is saved and the window
/// stays off the screen.
@MainActor
enum HubCheck {
  static func sample(at now: Date) -> Journal {
    var journal = Journal()
    let calendar = Calendar.current
    let apps = ["Notes", "Mail", "Google Chrome", "Messages", "Claude"]
    let texts = [
      "Can you move the picnic to Saturday? The lake is nicer in the morning, and Maya can bring the blue cooler.",
      "The door is blue.\n\nThe floor is red.",
      "Remind everyone to bring a chair, a hat and something to drink.",
      "I read the second chapter twice and I still think the garden scene should come first. Let’s try it that way, then compare the two versions side by side before we decide which one to keep.",
      "Sounds good, see you there",
    ]
    for back in (0..<16).reversed() where back % 6 != 4 {
      guard let day = calendar.date(byAdding: .day, value: -back, to: now) else { continue }
      for n in 0..<(3 + back * 7 % 5) {
        let at = day.addingTimeInterval(Double(n - 8) * 900)
        let text = texts[(n + back) % texts.count]
        journal.add(.dictation, text, app: apps[(n * back + n) % apps.count], seconds: Double(Journal.count(text)) / 2.4, at: at)
      }
      journal.add(.request, "Open the notes and find the packing list", app: "Mail", at: day.addingTimeInterval(-600))
    }
    func ask(_ text: String, _ answer: String, steps: [String] = [], failed: Bool = false, minutes: Double) {
      guard let id = journal.add(.request, text, app: "Notes", at: now.addingTimeInterval(-minutes * 60)) else { return }
      journal.reply(id, answer, steps: steps, failed: failed)
    }
    ask("Open Messages", "Opened Messages", minutes: 9)
    ask(
      "What should I bring to the picnic?",
      "Here’s a short list:\n\n1. A blanket\n2. The blue cooler\n3. Sandwiches\n4. Lemonade\n5. A hat\n6. Sunscreen\n7. A frisbee\n8. Paper cups", minutes: 7)
    ask(
      "Make a note called Garden and write the list of seeds in it", "Wrote the list in your new note, Garden.",
      steps: ["Open Notes", "New Note", "Type in Notes"], minutes: 5)
    ask("Play the second song in my library", "I couldn’t find a song list in Music. Open your library and ask again.", failed: true, minutes: 3)
    ask("What is the code on the back of my card?", "The code is 123 456 789 012", minutes: 2)
    journal.add(.dictation, "one two three four", app: "Notes", at: now, keeps: false)
    return journal
  }
  /// Made-up limits, chats and choices for the two pages about the Mac.
  private static func fill(_ app: AppDelegate) throws {
    let now = Date()
    app.plans.use([
      PlanLimit(.claude, isWeek: false, used: 38, resets: now.addingTimeInterval(8000)), PlanLimit(.claude, isWeek: true, used: 71, resets: now.addingTimeInterval(200_000)),
      PlanLimit(.codex, isWeek: true, used: 96, resets: now.addingTimeInterval(90_000)),
    ])
    app.noctal.use(noctal(at: now))
    app.inbox.use(shared(at: now).list, stage: shared(at: now).stage)
    var yes = Standing(.approve(.chatgpt, apps: ["Blender"]), at: now)
    (yes.times, yes.last) = (7, now.addingTimeInterval(-600))
    app.overseer.use(
      [yes, Standing(.alert(.claude), at: now), Standing(.approve(.mac, apps: ["ChatGPT", "Blender"]), at: now)],
      [
        .init(at: now.addingTimeInterval(-600), kind: .approved, text: "Approved for ChatGPT", detail: "Do you want to run this command? swift test"),
        .init(at: now.addingTimeInterval(-1500), kind: .told, text: "Claude (“Fix the garden gate”) needs your permission to go on."),
        .init(at: now.addingTimeInterval(-4000), kind: .left, text: "ChatGPT asks something I leave to you, because it deletes something: “Allow deleting 3 files?”."),
        .init(at: now.addingTimeInterval(-9000), kind: .finished, text: "Made a note from what you shared", detail: "Seven tools for planning a garden"),
      ])
    app.now.use(
      .working, line: "Writing the invitation in Notes…", request: "Find the packing list and write an invitation for the picnic", steps: ["Open Notes", "Search for packing list"],
      queue: ["Open the map of the lake", "Remind me to buy lemonade tomorrow at 9"], reading: "Listening to it: @lake.walks",
      needs: [.init(symbol: "hand.raised", title: "Claude (“Fix the garden gate”) needs your permission to go on.", detail: "claude/a/1")],
      waiting: [
        .init(id: UUID(), symbol: "eye", title: "Every time: a new reply comes in", detail: "Mail — Inbox · Looked 5 seconds ago · 2 so far"),
        .init(id: UUID(), symbol: "bell", title: "Check the oven", detail: "Reminder at 7:45 PM"),
      ], awake: "until 9:00 PM")
    let folder = ChatBook.sample.appendingPathComponent(".claude/projects/garden", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let day = now.formatted(.iso8601)
    for (n, title) in ["Fix the garden gate", "Plan the picnic by the lake", "Sort the holiday pictures", "Write a letter to the library"].enumerated() {
      let lines = [
        #"{"type":"user","cwd":"/Users/me/Garden","message":{"role":"user","content":"\#(title), please. Tell me what you need first."}}"#,
        #"{"timestamp":"\#(day)","message":{"model":"claude-opus-5-6","id":"m\#(n)","role":"assistant","content":[{"type":"text","text":"I had a look. Two things are still open, and I can start with the first one."}],"usage":{"input_tokens":\#(90_000 * (n + 3)),"output_tokens":4000}}}"#,
        #"{"type":"custom-title","customTitle":"\#(title)"}"#,
      ]
      try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: folder.appendingPathComponent(UUID().uuidString.lowercased() + ".jsonl"))
    }
  }
  /// One post in every state.
  private static func shared(at now: Date) -> (list: SharedList, stage: (UUID, String)?) {
    var list = SharedList()
    let links = [
      "https://www.instagram.com/reel/GARDEN1/", "https://example.org/seeds", "https://www.instagram.com/p/GARDEN2/", "https://www.tiktok.com/@maya.garden/video/7000000000000000001",
      "https://www.instagram.com/reel/GARDEN3/", "https://www.tiktok.com/@lake.walks/video/7000000000000000002", "https://vm.tiktok.com/ZMgarden/",
    ]
    for (n, link) in links.compactMap(PostLink.init).enumerated() { list.add(link, at: now.addingTimeInterval(Double(n - 7) * 4000)) }
    let ids = list.posts.reversed().map(\.id)
    list.change(ids[0]) { ($0.state, $0.title, $0.handle, $0.note) = (.ready, "Seven tools for planning a garden", "maya.garden", "a.md") }
    list.change(ids[2]) { ($0.state, $0.trouble, $0.handle, $0.why) = (.needsYou, .signIn, "blue.cooler", "Instagram only shows this post when you’re signed in.") }
    list.change(ids[3]) { ($0.state, $0.title, $0.handle, $0.note) = (.ready, "How to film a lake at sunrise without a tripod", "maya.garden", "b.md") }
    list.change(ids[4]) { ($0.why, $0.after) = ("This Mac has no internet.", now.addingTimeInterval(300)) }
    list.change(ids[5]) { $0.handle = "lake.walks" }
    return (list, (ids[5], "Listening to it"))
  }
  private static func noctal(at now: Date) -> NoctalState {
    var (state, setup) = (NoctalState(), NoctalSetup())
    (setup.settings.darkenDisplay, setup.settings.freezeOthers, setup.settings.thermalRules, setup.settings.includeTitles) = (true, true, true, true)
    (setup.settings.lowPowerFloor, setup.settings.endFloor, setup.settings.hotspotName) = (30, 10, "Maya’s iPhone")
    (setup.settings.presets, setup.settings.defaultPreset) = ([1800, 3600, 7200, 14_400], 14_400)
    (setup.settings.freezeList, setup.longest) = (["com.apple.Music"], 259_200)
    (setup.listed, setup.wouldFreeze) = ([.init(id: "com.apple.Music", name: "Music")], ["Preview", "Music"])
    (state.isOpen, state.isOn, state.setup) = (true, true, setup)
    state.rule = NoctalRule(AwakeRule(until: now.addingTimeInterval(7200), whenDone: true, thenSleep: true))
    (state.lines, state.throttled) = (["Claude and Codex are working", "2 apps are paused while the lid is closed"], ["Google Chrome"])
    return state
  }
  private static func shoot(_ window: NSWindow, _ file: URL) async throws {
    // A real picture of the window if this Mac allows it, or else what it draws itself.
    let camera = Process()
    camera.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    camera.arguments = ["-x", "-o", "-l", String(window.windowNumber), file.path]
    camera.standardError = FileHandle.nullDevice
    // `waitUntilExit` would go on drawing the window in the middle of this.
    let isDone = await withCheckedContinuation { (next: CheckedContinuation<Bool, Never>) in
      camera.terminationHandler = { next.resume(returning: $0.terminationStatus == 0) }
      do { try camera.run() } catch {
        camera.terminationHandler = nil
        next.resume(returning: false)
      }
    }
    if isDone, FileManager.default.fileExists(atPath: file.path) { return }
    guard let view = window.contentView?.superview, let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
    view.cacheDisplay(in: view.bounds, to: image)
    try image.representation(using: .png, properties: [:])?.write(to: file)
  }
  static func pictures(in folder: URL, _ app: AppDelegate, empty: Bool = false) async throws {
    if !empty {
      app.session.records.use(sample(at: Date()))
      // A made-up voice, in memory only.
      if let sound = OwnVoice.Sample((0..<192).map { Float($0 % 7) - 3 }, seconds: 3) {
        app.session.known.learn([OwnVoice.Sample](repeating: sound, count: 5), at: "")
      }
    }
    if !empty { try fill(app) }
    defer { try? FileManager.default.removeItem(at: ChatBook.sample) }
    let model = HubModel(app)
    model.use(
      empty ? [] : [
        SavedPassword(name: "GitHub", place: .site("github.com")),
        SavedPassword(name: "Library", place: .app(bundle: "local.library", name: "Library Reader", signature: "")),
      ], mayType: !empty)
    if !empty {
      var opened = MacState(), asks = MacState()
      (opened.request, opened.answer) = ("Which apps are open?", "Visual Studio Code, Chrome and File Explorer.")
      (asks.request, asks.question) = ("Send Maya the plan", Question(id: UUID(), title: "Send this message to Maya?", details: "Here is the plan for Saturday.", yes: "Send"))
      model.computers.use([
        OtherComputer(sample: "Windows PC", .connected, opened), OtherComputer(sample: "Mac mini", .connected, asks), OtherComputer(sample: "Old laptop", .away("Can’t be reached.")),
      ])
    }
    let hub = HubWindow(model)
    hub.window.setFrameAutosaveName("")
    hub.window.setContentSize(NSSize(width: 900, height: 640))
    for look in [NSAppearance.Name.aqua, .darkAqua] {
      hub.window.appearance = NSAppearance(named: look)
      hub.window.setFrameOrigin(NSPoint(x: -4000, y: 0))
      hub.window.orderFrontRegardless()
      for page in Hub.allCases {
        model.page = page
        if page == .words, !empty {
          model.use([
            HubWord(name: "Swoop", also: ["swoup", "slu", "slew", "sloop"]), HubWord(name: "Maya", also: []),
            HubWord(name: "Korsendi", also: ["korcendi", "corcendi", "corsendi", "korsendy", "corsendy", "korsandi", "cor sendi", "kor sendi"]),
          ])
        }
        if page == .settings, !empty {
          model.use(HubPhone(devices: [.init(id: "1", name: "iPhone", isConnected: true), .init(id: "2", name: "iPad", isConnected: false)]))
        }
        try await Task.sleep(for: .milliseconds(page == .chats ? 1500 : 500))
        // Content taller than the window means something doesn't scroll.
        if let split = hub.window.contentView?.subviews.first, split.frame.height > hub.window.frame.height + 1 {
          throw Problem("The \(page.title) page is \(Int(split.frame.height)) points tall, more than its window.")
        }
        let name = "window-" + page.rawValue + (look == .aqua ? "" : "-dark") + (empty ? "-empty" : "") + ".png"
        try await shoot(hub.window, folder.appendingPathComponent(name))
        if page == .settings, !empty {
          model.entry = PasswordEntry()
          try await Task.sleep(for: .milliseconds(700))
          if let sheet = hub.window.attachedSheet { try await shoot(sheet, folder.appendingPathComponent("password-" + name)) }
          model.entry = nil
          try await Task.sleep(for: .milliseconds(500))
        }
      }
    }
    // A picture of the end of the page, when it is longer than the window.
    func scrolls(in view: NSView) -> [NSScrollView] { (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(scrolls) }
    func end(_ name: String) async throws {
      guard let long = hub.window.contentView.map(scrolls)?.max(by: { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }), let words = long.documentView else { return }
      words.scroll(NSPoint(x: 0, y: words.isFlipped ? words.frame.height - long.contentView.bounds.height : 0))
      try await Task.sleep(for: .milliseconds(700))
      try await shoot(hub.window, folder.appendingPathComponent(name))
    }
    // All of the page about what goes on, and the signs in the menu bar and the Dock.
    if !empty {
      model.page = .shortcuts
      try await Task.sleep(for: .milliseconds(700))
      try await end("window-shortcuts-end.png")
      model.page = .awake
      try await Task.sleep(for: .milliseconds(700))
      try await end("window-awake-end.png")
      model.page = .now
      hub.window.appearance = NSAppearance(named: .aqua)
      hub.window.setContentSize(NSSize(width: 900, height: 2300))
      try await Task.sleep(for: .milliseconds(700))
      if let view = hub.window.contentView?.superview, let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
        view.cacheDisplay(in: view.bounds, to: image)
        try image.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("window-now-all.png"))
      }
      // It is taller than a screen, so the end of it is a picture of its own.
      try await end("window-now-end.png")
      try icons(folder.appendingPathComponent("window-icons.png"))
    }
    hub.window.orderOut(nil)
  }
  private static func icons(_ file: URL) throws {
    let all = [Doing.working, .asking, .watching, .paused, .idle]
    let side = 150.0
    let picture = NSImage(size: NSSize(width: side * Double(all.count), height: 250), flipped: false) { rect in
      NSColor(white: 0.93, alpha: 1).setFill()
      rect.fill()
      NSColor(white: 0.16, alpha: 1).setFill()
      NSRect(x: 0, y: 36, width: rect.width, height: 36).fill()
      for (n, doing) in all.enumerated() {
        let x = Double(n) * side
        (StateIcon.dock(doing) ?? NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)).draw(in: NSRect(x: x + 20, y: 110, width: 110, height: 110))
        for (y, color) in [(0.0, NSColor.black), (36, .white)] {
          let sign = StateIcon.bar(doing)
          let tinted = NSImage(size: sign.size, flipped: false) { box in
            sign.draw(in: box)
            color.set()
            box.fill(using: .sourceAtop)
            return true
          }
          tinted.draw(in: NSRect(x: x + side / 2 - sign.size.width / 2, y: y + 9, width: sign.size.width, height: sign.size.height))
        }
        (doing.title as NSString).draw(at: NSPoint(x: x + 30, y: 84), withAttributes: [.font: NSFont.systemFont(ofSize: 12)])
      }
      return true
    }
    guard let data = picture.tiffRepresentation, let image = NSBitmapImageRep(data: data) else { return }
    try image.representation(using: .png, properties: [:])?.write(to: file)
  }
}
