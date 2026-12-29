#if LAB
  import AVFoundation
  import AppKit
  import Policy

  /// Runs written or recorded requests from a file and saves what happened. This only exists in
  /// builds made with `Tools/lab/run`. The app you use can't be driven this way.
  enum Lab {
    static let folder = Worker.root.appendingPathComponent("lab", isDirectory: true)
    static let isOn = CommandLine.arguments.contains("--lab")
    /// Stand-ins for the real apps, so nothing a test writes reaches anyone.
    static let doubles = [
      "com.anthropic.claudefordesktop": "local.swoop.fixture.claude",
      "com.google.Chrome": "local.swoop.fixture.chrome",
      "com.apple.MobileSMS": "local.swoop.fixture.messages",
      "com.apple.mail": "local.swoop.fixture.mail",
      "com.apple.SecurityAgent": "local.swoop.fixture.asks",
    ]
    static func alias(_ bundle: String) -> String {
      doubles.first { $0.value == bundle }?.key ?? bundle
    }
    static func preferences() -> UserDefaults {
      let suite = UserDefaults(suiteName: "local.swoop.assistant.lab")!
      suite.set(folder.appendingPathComponent("notes/Swoop Learned.md").path, forKey: "learningNote")
      suite.set(folder.appendingPathComponent("notes/Swoop Memory").path, forKey: "memoryFolder")
      suite.set(true, forKey: "autoApproveSupported")
      return suite
    }
    /// Save what Swoop drew, so it can be looked at.
    @MainActor static func draw() {
      for (i, window) in NSApp.windows.filter({ $0.title == "Swoop drawing" && $0.isVisible }).enumerated() {
        guard let view = window.contentView as? SketchView else { continue }
        try? Diagnostics.picture(of: view).write(to: folder.appendingPathComponent("drawing\(i).png"))
        sent.append("  drew on \(window.frame.size)")
      }
    }
    @MainActor static func open(_ bundle: String, _ url: URL?) async throws -> Outcome {
      let id = doubles[bundle]!
      let name = id.split(separator: ".").last!.capitalized
      let app = folder.appendingPathComponent(name + ".app")
      let config = NSWorkspace.OpenConfiguration()
      config.activates = true
      var running: NSRunningApplication
      if let url {
        var parts = URLComponents(string: "swoopfixture://go")!
        parts.queryItems = [URLQueryItem(name: "u", value: url.absoluteString)]
        running = try await NSWorkspace.shared.open([parts.url!], withApplicationAt: app, configuration: config)
      } else {
        running = try await NSWorkspace.shared.openApplication(at: app, configuration: config)
      }
      guard running.bundleIdentifier == id else { throw Problem("Wrong stand-in.") }
      return Outcome("Opened " + (name == "Chrome" ? "Google Chrome" : name) + ".", pid: running.processIdentifier)
    }
    /// The real thing, except that these apps are replaced. A test never acts in the real ones.
    @MainActor static func run(_ request: Proposal, _ approved: Bool) async throws -> Outcome {
      guard request.decision.authorized(approved: approved, age: request.age) else {
        throw Problem("Action blocked or approval expired.")
      }
      if let pid = request.state?.target.pid, let id = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier, doubles[id] != nil {
        throw Problem("This is the real app, so the test stopped.")
      }
      let start = ProcessInfo.processInfo.systemUptime
      defer { sent.append(String(format: "  ran in %.2f s", ProcessInfo.processInfo.systemUptime - start)) }
      switch request.action {
      case .open(let bundle) where doubles[bundle] != nil: return try await open(bundle, nil)
      case .browse(let url): return try await open("com.google.Chrome", url)
      default: return try await Desktop.execute(request, approved: approved)
      }
    }
    struct Step: Decodable {
      var front: String?
      var page: String?
      var typed: String?
      var said: String?
      var wav: String?
      var from: Double?
      var to: Double?
      /// Keep the conversation from the step before.
      var keep: Bool?
      /// Pretend Claude can't be reached.
      var offline: Bool?
      /// Who thinks: “claude”, “chatgpt”, “mac”, “all” of them, or “none” for the built-in rules alone. Claude unless it says otherwise.
      var brain: String?
      /// A stand-in for the Claude tool.
      var tool: String?
      var limit: Double?
      /// What is turned on under Access, as a number. Off when missing.
      var access: Int?
      /// Made-up passwords that are saved for this step, by name with their site. Each one is “tulip-42”.
      var saved: [String: String]?
      /// Put this in the box first, and select it.
      var box: String?
      var select: Bool?
      /// Afterwards the user changes the box to this, as if fixing a name.
      var fix: String?
      /// Press this on behalf of the user after some seconds, to test taking over.
      var after: Double?
      var then: String?
      /// More of the same, one after another. Words after “type:” are typed in the bar.
      var events: [Event]?
      /// What the person types to the copy that starts after “quit” or “close”.
      var again: [Event]?
      /// Seconds before stopping a request that would go on forever.
      var stop: Double?
    }
    /// A mic that stays open. It hears nothing until something is said into it.
    @MainActor final class Mic {
      let stream: AsyncStream<Microphone.Chunk>
      private let feed: AsyncStream<Microphone.Chunk>.Continuation
      private var line = [Float]()
      private var pump: Task<Void, Never>?
      init() {
        (stream, feed) = AsyncStream<Microphone.Chunk>.makeStream()
        pump = Task { [weak self] in
          while !Task.isCancelled, let self {
            let now = Array(self.line.prefix(2880))
            self.line.removeFirst(now.count)
            let part = now + [Float](repeating: 0.0001, count: 2880 - now.count)
            self.feed.yield(.init(data: part.withUnsafeBytes { Data($0) }, rate: 24000))
            try? await Task.sleep(for: .milliseconds(120))
          }
        }
      }
      /// Over when the last word was said.
      func say(_ samples: [Float]) async {
        line += samples
        while !line.isEmpty { try? await Task.sleep(for: .milliseconds(60)) }
      }
      func close() {
        pump?.cancel()
        feed.finish()
      }
    }
    static func speech(_ words: String, _ speaker: Worker) async throws -> [Float] {
      guard let audio = try await speaker.call(Request(op: "speak", text: words)).audio, let data = audio.range(of: Data("data".utf8)) else { throw Problem("No voice.") }
      return audio.dropFirst(data.upperBound + 4).withUnsafeBytes { raw in
        (0..<(raw.count / 2)).map { Float(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: $0 * 2, as: Int16.self))) / 32768 }
      }
    }
    struct Event: Decodable {
      /// Seconds to wait first, or until the status contains this.
      var after: Double?
      var until: String?
      var then: String
    }
    struct Entry: Encodable {
      var request = ""
      var result = ""
      var status = ""
      var failed = false
      var steps = [String]()
      var front = ""
      var window = ""
      var box = ""
      var seconds = 0.0
      var turns = 0
      var log = [String]()
      var pending = ""
      /// What the history says Swoop answered.
      var kept = ""
    }
    static func box(in front: Target) -> AXUIElement? {
      var queue = [front.app.element("AXFocusedWindow")].compactMap { $0 }
      for _ in 0..<800 where !queue.isEmpty {
        let item = queue.removeFirst()
        if item.text("AXRole") == "AXTextArea" { return item }
        queue += item.attr("AXChildren") as? [AXUIElement] ?? []
      }
      return nil
    }
    nonisolated(unsafe) static var sent = [String]()
    /// What a test call heard and did, in `lab/heard.txt`.
    /// With --alone, a made-up Mac. Files in lab/mac that aren't empty say how it is.
    static var mac: Machine.Root? {
      guard CommandLine.arguments.contains("--alone") else { return nil }
      return .init(neverSleeps: FileManager.default.fileExists(atPath: folder.appendingPathComponent("noctal/pretend-never-sleeps").path), isHalfAwake: word("half") != nil)
    }
    static func word(_ name: String) -> String? {
      let text = (try? String(contentsOf: folder.appendingPathComponent("mac/" + name), encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
      return text?.isEmpty == false ? text : nil
    }
    /// Stands in for the lock screen, so a test never locks the Mac. Its password is “open sesame”.
    @MainActor static var lock: Lock?
    @MainActor
    final class Lock: NSObject {
      private final class Door: NSPanel { override var canBecomeKey: Bool { true } }
      private(set) var isLocked = true
      private let panel = Door(contentRect: NSRect(x: 40, y: 40, width: 320, height: 60), styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
      private let field = NSSecureTextField(frame: NSRect(x: 20, y: 18, width: 280, height: 24))
      private let onChange: () -> Void
      init(_ onChange: @escaping () -> Void) {
        self.onChange = onChange
        super.init()
        panel.title = "Swoop test lock screen"
        panel.level = .floating
        panel.contentView?.addSubview(field)
        field.target = self
        field.action = #selector(enter)
        shut()
      }
      func shut() {
        isLocked = true
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(field)
        onChange()
      }
      @objc private func enter() {
        let isRight = field.stringValue == "open sesame"
        Lab.note("lock: \(field.stringValue.count) letters, \(isRight ? "right" : "wrong")")
        field.stringValue = ""
        guard isRight else { return }
        isLocked = false
        panel.orderOut(nil)
        onChange()
      }
    }
    static func note(_ line: String) {
      let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Swoop/lab/heard.txt")
      guard let data = (String(format: "%.3f ", Date().timeIntervalSince1970) + line + "\n").data(using: .utf8) else { return }
      if let handle = try? FileHandle(forWritingTo: file) {
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: data)
        try? handle.close()
      } else {
        try? data.write(to: file)
      }
    }
    /// Puts the clipboard back after a dictation step, also when the lab is cut short.
    @MainActor static var putBack: (() -> Void)?
    /// The made-up passwords a step saved.
    static func forgetPasswords() { PasswordStore.own.list().forEach { try? PasswordStore.own.delete($0.id) } }
    static func samples(_ step: Step) throws -> [Float] {
      let file = try AVAudioFile(forReading: URL(fileURLWithPath: step.wav!))
      let rate = file.processingFormat.sampleRate
      let start = AVAudioFramePosition((step.from ?? 0) * rate)
      let end = min(file.length, step.to.map { AVAudioFramePosition($0 * rate) } ?? file.length)
      file.framePosition = start
      let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(end - start))!
      try file.read(into: buffer, frameCount: AVAudioFrameCount(end - start))
      return Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
    }
  }

  extension AppDelegate {
    private func text(_ target: Target?) -> (window: String, box: String) {
      guard let target, let window = target.app.element("AXFocusedWindow") else { return ("", "") }
      return (window.text("AXTitle"), String((target.app.element("AXFocusedUIElement")?.text("AXValue") ?? "").prefix(2000)))
    }
    /// A Swoop to try the iPhone app with. It has its own pairing and port, and full access is off.
    /// `--passwords` lets it type in password boxes. `--ask` lets other apps ask, with everything
    /// turned on for the person, to see that none of it reaches the other app.
    func runLabPhone() async {
      let asks = CommandLine.arguments.contains("--ask")
      session.reach = asks ? .full : CommandLine.arguments.contains("--passwords") ? .passwordBoxes : []
      Access.use(session.reach)
      session.autoApprove = asks
      session.quick = asks
      session.refreshPermissions()
      let store = PhoneStore(account: "lab")
      if !CommandLine.arguments.contains("--keep") { store.save([]) }
      // Away from the ports the installed Swoop gives its own devices.
      let link = openPhone(store, port: 47_700)
      // What it is doing, as in the installed one.
      followState()
      openDesk(in: Lab.folder).isOn = asks
      openNoctal()
      if CommandLine.arguments.contains("--locked") { Lab.lock = Lab.Lock { link.update() } }
      let file = Lab.folder.appendingPathComponent("phone-code.txt")
      // A new code each time one was used, so several devices can be tried.
      for _ in 0..<1500 {
        if link.offer == nil {
          let code = link.makeCode().link?.absoluteString ?? ""
          FileManager.default.createFile(atPath: file.path, contents: Data(code.utf8), attributes: [.posixPermissions: 0o600])
        }
        try? await Task.sleep(for: .seconds(1))
      }
      link.devices.forEach { link.forget($0.id) }
      NSApp.terminate(nil)
    }
    /// What the menu bar and the window would show.
    private var shownState: String {
      showState()
      return [
        now.doing.title, now.line, item?.button?.image?.accessibilityDescription ?? "no icon", "done: " + session.completed.joined(separator: ", "),
        "bar: " + (pill.accessibilityLabel() ?? ""), session.queue.isEmpty ? "" : "next: " + session.queue.joined(separator: " / "), session.isHeld ? "held" : "", session.isQueueHeld ? "queue held" : "", session.waiting.isPaused() ? "all paused" : "", session.aside.isEmpty ? "" : "aside: " + session.aside,
      ].filter { !$0.isEmpty }.joined(separator: " · ")
    }
    /// Whole calls on this Mac with made-up speech. No microphone opens, and nothing is played.
    func runLabCall() async {
      let out = Lab.folder.appendingPathComponent("call.txt")
      let sound = CallSound.Pretend()
      CallSound.lab = sound
      var lines = [String](), bad = 0
      func note(_ text: String) {
        lines.append(text)
        try? lines.joined(separator: "\n").write(to: out, atomically: true, encoding: .utf8)
      }
      func check(_ name: String, _ ok: Bool) {
        if !ok { bad += 1 }
        note((ok ? "ok    " : "WRONG ") + name + (ok ? "" : " · \(place) · “\(session.status)” · “\(session.message)” · played \(sound.played.count)"))
      }
      func wait(_ seconds: Double, _ done: () -> Bool) async -> Bool {
        let end = ProcessInfo.processInfo.systemUptime + seconds
        while !done(), ProcessInfo.processInfo.systemUptime < end { try? await Task.sleep(for: .milliseconds(50)) }
        return done()
      }
      let store = PhoneStore(account: "lab")
      store.save([])
      let link = openPhone(store, port: 47_700)
      followState()
      hide()
      let mouth = Worker(.speech)
      do {
        note("microphone allowed: \(session.mic) · locked: \(Self.locked) · only my voice: \(session.known.isOn)")
        let ask = try await Lab.speech("What time is it?", mouth), more = try await Lab.speech("What day is it today?", mouth)
        let bye = try await Lab.speech("Goodbye.", mouth)
        // As from the keys: the first tap opens and forgets, the second begins the call.
        act(.talk)
        CallSound.lab = sound
        try? await Task.sleep(for: .milliseconds(150))
        act(.slip)
        try? await Task.sleep(for: .milliseconds(150))
        check("the box stays between the taps", panel.isVisible)
        act(.talk)
        try? await Task.sleep(for: .milliseconds(100))
        act(.call)
        check("a call begins", link.callsHere && session.recording && place == .calling && sound.isOpen)
        check("the keyboard stays with the other app", !panel.isKeyWindow && !pill.hasTypingFocus)
        try? await Task.sleep(for: .seconds(1))
        check("it is still on after the first tap's wait", link.callsHere && panel.isVisible)
        for (n, words) in [ask, more].enumerated() {
          let before = sound.played.count
          await sound.say(words)
          let start = ProcessInfo.processInfo.systemUptime
          let spoke = await wait(20) { sound.played.count > before }
          note(String(format: "      answer %d after %.1f s: ", n + 1, ProcessInfo.processInfo.systemUptime - start) + session.message)
          check("answer \(n + 1) is spoken", spoke)
          check("the call goes on", link.callsHere && session.recording && sound.isOpen)
          _ = await wait(10) { !session.works }
          try? await Task.sleep(for: .seconds((sound.played.last ?? 1) + 1))
        }
        await sound.say(bye)
        check("goodbye hangs up", await wait(10) { !link.callsHere })
        check("the microphone is off and the box is gone", !sound.isOpen && !session.recording && !panel.isVisible)
        // Twice again hangs up.
        wasAway = true
        call()
        check("a second call begins", link.callsHere && sound.isOpen)
        act(.call)
        check("two taps hang up", !link.callsHere && !sound.isOpen && !session.recording)
        for (name, end) in [
          ("Hiding", { self.hide() }), ("Typing", { self.type() }), ("Two taps of Control", { self.act(.leave) }),
          ("The microphone button", { self.toggleVoice() }), ("Turning listening off", { _ = self.session.quiet() }),
        ] as [(String, () -> Void)] {
          hide()
          wasAway = true
          call()
          let began = link.callsHere && sound.isOpen
          end()
          check(name + " ends it", await wait(2) { began && !link.callsHere && !sound.isOpen && !session.recording })
        }
      } catch { check("an error: " + error.localizedDescription, false) }
      hide()
      note(bad == 0 ? "PASSED" : "FAILED: \(bad)")
      session.unloadModels()
      NSApp.terminate(nil)
    }
    func runLab() async {
      if CommandLine.arguments.contains("--call") { return await runLabCall() }
      if CommandLine.arguments.contains("--phone") { return await runLabPhone() }
      if let at = CommandLine.arguments.firstIndex(of: "--moon") {
        return await runLabMoon(CommandLine.arguments.dropFirst(at + 1).first.flatMap { $0.hasPrefix("--") ? nil : $0 })
      }
      let done = Lab.folder.appendingPathComponent("done.json")
      try? FileManager.default.removeItem(at: done)
      // The signs, the queue and what is kept for a restart, as in the installed one.
      followState()
      var entries = [Lab.Entry]()
      func save(_ file: URL) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        try? encoder.encode(entries).write(to: file, options: .atomic)
      }
      let partial = Lab.folder.appendingPathComponent("partial.json")
      // End at once when the person comes back to the Mac.
      let person = Driver()
      person.start()
      let watch = Task { @MainActor in
        while !Task.isCancelled {
          try? await Task.sleep(for: .milliseconds(200))
          guard person.idle < 1, !Task.isCancelled else { continue }
          session.stop()
          hide()
          Lab.putBack?()
          Lab.forgetPasswords()
          entries.append(Lab.Entry(request: "lab", result: "The person came back, so I stopped.", failed: true))
          session.unloadModels()
          save(done)
          NSApp.terminate(nil)
          return
        }
      }
      if CommandLine.arguments.contains("--again") {
        // A step ended the first copy in the middle. Does this one go on?
        var entry = Lab.Entry(request: "again")
        var last = ""
        Lab.sent = []
        let steps = (try? JSONDecoder().decode([Lab.Step].self, from: Data(contentsOf: Lab.folder.appendingPathComponent("tasks.json")))) ?? []
        var says = steps.flatMap { $0.again ?? [] }, next = ProcessInfo.processInfo.systemUptime
        resume()
        for _ in 0..<700 {
          let line = shownState
          if line != last { entry.log.append(line) }
          last = line
          if let event = says.first, ProcessInfo.processInfo.systemUptime >= next + (event.after ?? 0) {
            says.removeFirst()
            next = ProcessInfo.processInfo.systemUptime
            entry.log.append("EVENT " + event.then)
            if event.then.hasPrefix("type:") { session.enter(String(event.then.dropFirst(5))) }
            try? await Task.sleep(for: .milliseconds(200))
            entry.log.append("  \(session.status) · \(session.result.prefix(200)) · in line \(session.queue.count)\(session.isQueueHeld ? ", held" : "") · offered \(session.offered?.words.prefix(40) ?? "nothing")")
          }
          try? await Task.sleep(for: .milliseconds(100))
          if says.isEmpty, entry.log.count > 2, !session.works, session.queue.isEmpty, nextUp == nil, session.offered == nil, session.waiting.isEmpty { break }
        }
        Lab.sent.append("  box: " + answerBox.message)
        (entry.result, entry.status, entry.failed, entry.steps) = (session.result, session.status, session.failed, session.completed)
        entry.front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        (entry.window, entry.box) = text(Target(NSWorkspace.shared.frontmostApplication))
        entry.log += Lab.sent + ["kept file: \(FileManager.default.fileExists(atPath: Self.unfinished.path))"] + overseer.events.map { $0.text + ": " + $0.detail }
        entries.append(entry)
        watch.cancel()
        hide()
        session.unloadModels()
        save(done)
        return NSApp.terminate(nil)
      }
      do {
        let steps = try JSONDecoder().decode(
          [Lab.Step].self, from: Data(contentsOf: Lab.folder.appendingPathComponent("tasks.json")))
        let speaker = Worker(.voice)
        // A stand-in that just started needs time to load its page.
        var opened = Set<String>()
        for step in steps {
          Lab.sent = []
          var entry = Lab.Entry()
          entry.request = step.typed ?? step.said ?? step.wav ?? ""
          session.reach = Access(rawValue: step.access ?? 0)
          Lab.forgetPasswords()
          for (name, site) in step.saved ?? [:] { try PasswordStore.own.save(SavedPassword(name: name, place: .site(site)), name == "Long" ? "tulip-42tulip-42tulip-42" : "tulip-42") }
          defer { Lab.forgetPasswords() }
          if let front = step.front {
            if Lab.doubles[front] != nil {
              _ = try await Lab.open(front, step.page.flatMap(URL.init(string:)))
            } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: front) {
              _ = try await NSWorkspace.shared.openApplication(at: url, configuration: .init())
            }
            try await Task.sleep(for: .milliseconds(opened.insert(front).inserted ? 2500 : 900))
          }
          if let words = step.box, let field = Target(NSWorkspace.shared.frontmostApplication)?.app.element("AXFocusedUIElement") {
            AXUIElementSetAttributeValue(field, "AXValue" as CFString, words as CFString)
            var range = CFRange(location: step.select == true ? 0 : words.utf16.count, length: step.select == true ? words.utf16.count : 0)
            if let value = AXValueCreate(.cfRange, &range) {
              AXUIElementSetAttributeValue(field, "AXSelectedTextRange" as CFString, value)
            }
            entry.log.append("box set=\(field.text("AXValue") == words) selected=\(field.text("AXSelectedText").count)")
          }
          if step.keep != true { hide() }
          show()
          session.refresh()
          var wave: ([Float], Double)?
          if step.wav != nil {
            wave = (try Lab.samples(step), try AVAudioFile(forReading: URL(fileURLWithPath: step.wav!)).processingFormat.sampleRate)
          } else if let said = step.said, let audio = try await speaker.call(Request(op: "speak", text: said)).audio,
            let data = audio.range(of: Data("data".utf8))
          {
            let body = audio.dropFirst(data.upperBound + 4)
            wave = (
              body.withUnsafeBytes { raw in
                (0..<(raw.count / 2)).map { Float(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: $0 * 2, as: Int16.self))) / 32768 }
              }, 24000
            )
          }
          // With “say:”, the mic stays open for the whole step, as in a conversation.
          var lines = [String: [Float]]()
          for event in step.events ?? [] where event.then.hasPrefix("say:") {
            let words = String(event.then.dropFirst(4))
            lines[words] = try await Lab.speech(words, speaker)
          }
          let mic = lines.isEmpty ? nil : Lab.Mic()
          defer { mic?.close() }
          // Let the models get ready, as they would while the pill sits open.
          if wave != nil || mic != nil { entry.log.append("large=\((try? await session.voice.call(Request(op: "warm")).large) ?? false)") }
          if let tool = step.tool {
            ClaudeEngine.tool = URL(fileURLWithPath: tool)
            session.brain.cancel()
          }
          let who = step.offline == true ? "none" : step.brain ?? "claude"
          (session.thinks, session.usesChatGPT) = (["claude", "all"].contains(who), ["chatgpt", "all"].contains(who))
          Engine.use { $0.local = ["mac", "all"].contains(who) }
          entry.log.append("brain: " + who)
          if session.canThink { session.brain.warm() }
          try await Task.sleep(for: .milliseconds(700))
          var start = ProcessInfo.processInfo.systemUptime
          if let mic {
            session.hear(mic.stream)
            session.recording = true
            if let (samples, _) = wave {
              await mic.say(samples)
            } else if let typed = step.typed {
              session.enter(typed)
            }
          } else if let (samples, rate) = wave {
            let (stream, feed) = AsyncStream<Microphone.Chunk>.makeStream()
            session.hear(stream)
            let size = Int(rate * 0.12)
            let all = samples + [Float](repeating: 0.0001, count: Int(rate * 1.6))
            for at in Swift.stride(from: 0, to: all.count, by: size) {
              let part = all[at..<min(at + size, all.count)]
              feed.yield(.init(data: part.withUnsafeBytes { Data($0) }, rate: rate))
              try await Task.sleep(for: .milliseconds(120))
              if at < samples.count { start = ProcessInfo.processInfo.systemUptime }
            }
            entry.log.append("typist=\(session.typist != nil)")
            feed.finish()
            session.recording = false
          } else if let typed = step.typed {
            session.prompt = typed
            pill.endEditing()
            session.submit()
          }
          if let after = step.after, let then = step.then {
            try await Task.sleep(for: .seconds(after))
            entry.log.append("then: " + then + " while busy=\(session.busy)")
            if then == "mouse" {
              for _ in 0..<12 {
                session.driver.nudge()
                try await Task.sleep(for: .milliseconds(150))
                if entry.log.last != session.status { entry.log.append(session.status) }
              }
            } else if then == "send it then stop" {
              session.take([.yes(.send)])
              try await Task.sleep(for: .milliseconds(1400))
              entry.log.append(session.status)
              session.take([.stop])
            } else {
            session.take(then == "stop" ? [.stop] : then == "send it" ? [.yes(.send)] : then == "delete it" ? [.yes(.delete)] : [.command(then, done: [])])
            }
          }
          for event in step.events ?? [] {
            if let after = event.after { try await Task.sleep(for: .seconds(after)) }
            if let until = event.until {
              let limit = ProcessInfo.processInfo.systemUptime + 45
              while !session.status.contains(until), ProcessInfo.processInfo.systemUptime < limit {
                try await Task.sleep(for: .milliseconds(100))
              }
            }
            Lab.sent.append("EVENT \(event.then) · busy=\(session.busy) · \(session.status)")
            if event.then == "state" {
              Lab.sent.append("  " + shownState)
            } else if event.then == "quit" {
              // As in a crash: nothing gets to say goodbye.
              save(partial)
              kill(getpid(), SIGKILL)
            } else if event.then == "term" {
              // As when macOS or a tool ends it.
              save(partial)
              kill(getpid(), SIGTERM)
              try await Task.sleep(for: .seconds(5))
              Lab.sent.append("  still here 5 s after SIGTERM")
            } else if event.then == "close" {
              save(partial)
              NSApp.terminate(nil)
            } else if event.then == "sleep" {
              // What macOS says right before it sleeps. The Mac itself stays on.
              sleepNow()
            } else if event.then.hasPrefix("due:") {
              // A reminder that is due right now.
              session.waiting.use([.init(at: Date(timeIntervalSinceNow: -0.1), text: String(event.then.dropFirst(4)), says: true)], session.waiting.watched)
              session.waiting.tick()
            } else if event.then.hasPrefix("late:") {
              // Requests whose time passed ten minutes ago, as after a long sleep.
              session.waiting.use(event.then.dropFirst(5).split(separator: "|").map { .init(at: Date(timeIntervalSinceNow: -600), text: String($0), says: false) }, session.waiting.watched)
              session.waiting.tick()
            } else if event.then.hasPrefix("front:") {
              // The person goes to another app and clicks into its box.
              let running = try await Lab.open("com.anthropic.claudefordesktop", URL(string: String(event.then.dropFirst(6))))
              for _ in 0..<20 {
                guard let front = running.nextPID.flatMap({ NSRunningApplication(processIdentifier: $0) }).flatMap(Target.init), let box = Lab.box(in: front) else {
                  try await Task.sleep(for: .milliseconds(200))
                  continue
                }
                AXUIElementSetAttributeValue(box, "AXFocused" as CFString, kCFBooleanTrue)
                break
              }
            } else if event.then.hasPrefix("say:") {
              await mic?.say(lines[String(event.then.dropFirst(4))] ?? [])
              Lab.sent.append(String(format: "  said it at %.1f s", ProcessInfo.processInfo.systemUptime - start))
            } else if event.then == "rest" {
              // Until everything in line is over.
              for _ in 0..<800 where session.works || !session.queue.isEmpty && !session.isQueueHeld || nextUp != nil { try await Task.sleep(for: .milliseconds(100)) }
              Lab.sent.append("  rested: \(shownState) · \(session.result.prefix(200)) · front \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "")")
            } else if event.then.hasPrefix("type:") {
              session.enter(String(event.then.dropFirst(5)))
            } else if event.then == "access" {
              // What the Access menu shows, and what its question looks like. Closing it changes nothing.
              let menu = makeMenu().item(withTitle: "Access")!.submenu!
              Lab.sent.append("  " + menu.items.map { ($0.state == .on ? "✓ " : "") + ($0.title.isEmpty ? "—" : $0.title) }.joined(separator: " | "))
              let close = Timer(timeInterval: 1, repeats: false) { _ in
                MainActor.assumeIsolated {
                  NSApp.modalWindow?.appearance = NSAppearance(named: .aqua)
                  NSApp.modalWindow?.displayIfNeeded()
                  if let view = NSApp.modalWindow?.contentView, let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    view.cacheDisplay(in: view.bounds, to: image)
                    try? image.representation(using: .png, properties: [:])?.write(to: Lab.folder.appendingPathComponent("access.png"))
                  }
                  NSApp.abortModal()
                }
              }
              RunLoop.main.add(close, forMode: .common)
              let full = menu.item(at: 2)!
              _ = full.target?.perform(full.action)
              close.invalidate()
              Lab.sent.append("  access after closing the question: \(session.reach.rawValue)")
            } else if event.then == "learn" {
              // The user does what the lesson says.
              let spot = CGPoint(x: Pupil.place.midX, y: Pupil.place.midY)
              var found: AXUIElement?
              if let target = Target(NSWorkspace.shared.frontmostApplication) {
                AXUIElementCopyElementAtPosition(target.app, Float(spot.x), Float(spot.y), &found)
              }
              if let found { Lab.sent.append("  user pressed \(found.label): \(AXUIElementPerformAction(found, kAXPressAction as CFString) == .success)") }
              Pupil.current?.act(spot)
            } else if event.then.hasPrefix("paste:") {
              // Like ⌘V, from a clipboard of its own. The real one is left alone.
              let board = NSPasteboard(name: .init("local.swoop.lab"))
              board.clearContents()
              if let image = NSImage(contentsOfFile: String(event.then.dropFirst(6))) { board.writeObjects([image]) }
              pill.paste(from: board)
              board.releaseGlobally()
              Lab.sent.append("  pasted=\(session.pasted.count)")
            } else if event.then.hasPrefix("return:") {
              if !panel.isVisible || !pill.hasTypingFocus { show() }
              pill.write(String(event.then.dropFirst(7)))
              pill.send()
            } else if event.then.hasPrefix("keys:") {
              // Real key presses in the bar. ⇧ is Shift Return and ⏎ is Return.
              if !panel.isVisible || !pill.hasTypingFocus { show() }
              for key in event.then.dropFirst(5) {
                let enter = key == "⇧" || key == "⏎"
                for type in [NSEvent.EventType.keyDown, .keyUp] {
                  if let press = NSEvent.keyEvent(
                    with: type, location: .zero, modifierFlags: key == "⇧" ? .shift : [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: panel.windowNumber, context: nil, characters: enter ? "\r" : String(key), charactersIgnoringModifiers: enter ? "\r" : String(key),
                    isARepeat: false, keyCode: enter ? 36 : 0)
                  { NSApp.postEvent(press, atStart: false) }
                }
                try await Task.sleep(for: .milliseconds(25))
              }
              try await Task.sleep(for: .milliseconds(200))
              Lab.sent.append("  bar \(session.prompt.debugDescription) height=\(Int(pill.bounds.height)) busy=\(session.busy)")
            } else if event.then == "focus" {
              Lab.sent.append("  bar visible=\(panel.isVisible) typing=\(pill.hasTypingFocus) front=\(NSWorkspace.shared.frontmostApplication?.localizedName ?? "")")
            } else if event.then == "waiting" {
              for name in ["Waiting (choose one to cancel)", "Recent requests"] {
                Lab.sent.append("  " + name + ": " + (makeMenu().item(withTitle: name)?.submenu?.items.map(\.title).joined(separator: " | ") ?? "none"))
              }
            } else if event.then == "drawing" {
              Lab.draw()
            } else if event.then == "bar" {
              show()
              Lab.sent.append("  bar focus=\(pill.hasTypingFocus) composing=\(pill.composing)")
            } else if event.then.hasPrefix("draft:") {
              pill.write(String(event.then.dropFirst(6)))
              Lab.sent.append("  size \(pill.bounds.size)")
            } else if let bundle = event.then.split(separator: " ").last.map(String.init), event.then.hasPrefix("switch ") {
              if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) {
                _ = try await NSWorkspace.shared.openApplication(at: url, configuration: .init())
              }
            }
            try await Task.sleep(for: .milliseconds(300))
            Lab.sent.append("  then busy=\(session.busy) · \(session.status) · box=\(answerBox.message.suffix(160))")
          }
          if let mic {
            mic.close()
            session.recording = false
          }
          // A sentence that doesn't sound finished only counts as over a moment later.
          if wave != nil || mic != nil { await session.hearing?.value }
          let limit = ProcessInfo.processInfo.systemUptime + (step.limit ?? 45)
          repeat {
            try await Task.sleep(for: .milliseconds(100))
          } while (session.busy || session.pumping != nil || !session.work.isEmpty)
            && ProcessInfo.processInfo.systemUptime < limit
          entry.seconds = ((ProcessInfo.processInfo.systemUptime - start) * 100).rounded() / 100
          entry.result = session.result
          Lab.putBack?()
          Lab.putBack = nil
          entry.status = session.status
          entry.failed = session.failed
          entry.steps = session.completed
          let kept = session.records.journal.entries.last?.reply
          entry.kept = kept.map { ($0.failed ? "failed: " : "") + ($0.text ?? "private") + ($0.steps.isEmpty ? "" : " | " + $0.steps.joined(separator: " > ")) } ?? ""
          entry.pending = session.proposal.map { $0.title + " | " + $0.details } ?? ""
          entry.turns = Lab.sent.filter { $0.hasPrefix(">") }.count
          entry.log += Lab.sent
          let target = Target(NSWorkspace.shared.frontmostApplication)
          entry.front = target?.bundle ?? "none"
          try await Task.sleep(for: .milliseconds(250))
          (entry.window, entry.box) = text(target)
          if let focus = target?.app.element("AXFocusedUIElement") {
            entry.log.append("cursor in \(focus.text("AXRole")), same process=\(focus.process == target?.pid), part of it=\(focus.isPart(of: target!))")
          }
          entries.append(entry)
          save(partial)
          if let fix = step.fix, let field = target?.app.element("AXFocusedUIElement") {
            AXUIElementSetAttributeValue(field, "AXValue" as CFString, fix as CFString)
            for _ in 0..<80 where Lab.sent.last?.hasPrefix("learned") != true { try await Task.sleep(for: .milliseconds(100)) }
            entries[entries.count - 1].log.append(Lab.sent.last ?? "nothing learned")
            save(partial)
          }
          if session.busy { session.stop() }
        }
        speaker.cancel()
      } catch {
        entries.append(Lab.Entry(request: "lab", result: error.localizedDescription, failed: true))
      }
      watch.cancel()
      hide()
      session.unloadModels()
      save(done)
      NSApp.terminate(nil)
    }
  }
#endif
