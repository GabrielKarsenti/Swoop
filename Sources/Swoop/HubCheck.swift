import AppKit
import Policy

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
  static func pictures(in folder: URL, _ app: AppDelegate, empty: Bool = false) async throws {
    if !empty {
      app.session.records.use(sample(at: Date()))
      // A made-up voice, in memory only.
      if let sound = OwnVoice.Sample((0..<192).map { Float($0 % 7) - 3 }, seconds: 3) {
        app.session.known.learn([OwnVoice.Sample](repeating: sound, count: 5), at: "")
      }
    }
    let model = HubModel(app)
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
        try await Task.sleep(for: .milliseconds(500))
        // Content taller than the window means something doesn't scroll.
        if let split = hub.window.contentView?.subviews.first, split.frame.height > hub.window.frame.height + 1 {
          throw Problem("The \(page.title) page is \(Int(split.frame.height)) points tall, more than its window.")
        }
        let name = "window-" + page.rawValue + (look == .aqua ? "" : "-dark") + (empty ? "-empty" : "") + ".png"
        let file = folder.appendingPathComponent(name)
        // A real picture of the window if this Mac allows it, or else what it draws itself.
        let camera = Process()
        camera.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        camera.arguments = ["-x", "-o", "-l", String(hub.window.windowNumber), file.path]
        camera.standardError = FileHandle.nullDevice
        try? camera.run()
        camera.waitUntilExit()
        if camera.terminationStatus == 0, FileManager.default.fileExists(atPath: file.path) { continue }
        guard let view = hub.window.contentView?.superview, let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
        view.cacheDisplay(in: view.bounds, to: image)
        try image.representation(using: .png, properties: [:])?.write(to: file)
      }
    }
    hub.window.orderOut(nil)
  }
}
