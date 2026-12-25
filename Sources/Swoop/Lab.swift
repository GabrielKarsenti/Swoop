#if LAB
  import AVFoundation
  import AppKit
  import Policy

  /// Runs written or recorded requests from a file and saves what happened. This only exists in
  /// builds made with `Tools/lab/run`. The app you use can't be driven this way.
  enum Lab {
    static let folder = Worker.root.appendingPathComponent("lab", isDirectory: true)
    static let isOn = CommandLine.arguments.contains("--lab")
    /// Stand-ins for the real Claude and Chrome.
    static let doubles = [
      "com.anthropic.claudefordesktop": "local.swoop.fixture.claude",
      "com.google.Chrome": "local.swoop.fixture.chrome",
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
      let app = folder.appendingPathComponent(bundle.contains("Chrome") ? "Chrome.app" : "Claude.app")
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
      return Outcome("Opened " + (bundle.contains("Chrome") ? "Google Chrome" : "Claude") + ".", pid: running.processIdentifier)
    }
    /// The real thing, except that Claude and Chrome are replaced.
    @MainActor static func run(_ request: Proposal, _ approved: Bool) async throws -> Outcome {
      guard request.decision.authorized(approved: approved, age: request.age) else {
        throw Problem("Action blocked or approval expired.")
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
      /// A stand-in for the Claude tool.
      var tool: String?
      var limit: Double?
      /// What is turned on under Access, as a number. Off when missing.
      var access: Int?
      /// Fn dictation: “hold”, “tap”, “command” with Control, or “bar” with the cursor in Swoop's own bar.
      var flow: String?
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
      /// Seconds before stopping a request that would go on forever.
      var stop: Double?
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
    /// `--passwords` lets it type in password boxes.
    func runLabPhone() async {
      session.reach = CommandLine.arguments.contains("--passwords") ? .passwordBoxes : []
      session.autoApprove = false
      session.quick = false
      session.refreshPermissions()
      let store = PhoneStore(account: "lab")
      if !CommandLine.arguments.contains("--keep") { store.save([]) }
      let link = openPhone(store, port: 47_624)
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
    func runLab() async {
      if CommandLine.arguments.contains("--phone") { return await runLabPhone() }
      let done = Lab.folder.appendingPathComponent("done.json")
      try? FileManager.default.removeItem(at: done)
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
          session.cancelFlow()
          session.stop()
          hide()
          Lab.putBack?()
          entries.append(Lab.Entry(request: "lab", result: "The person came back, so I stopped.", failed: true))
          session.unloadModels()
          save(done)
          NSApp.terminate(nil)
          return
        }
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
          if let front = step.front {
            if Lab.doubles[front] != nil {
              _ = try await Lab.open(front, step.page.flatMap(URL.init(string:)))
            } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: front) {
              _ = try await NSWorkspace.shared.openApplication(at: url, configuration: .init())
            }
            try await Task.sleep(for: .milliseconds(opened.insert(front).inserted ? 2500 : 900))
          }
          if step.flow != nil, step.flow != "bar", let front = Target(NSWorkspace.shared.frontmostApplication), Lab.doubles[step.front ?? ""] != nil {
            // Click into the box, as the user would.
            front.wake()
            // The page of a stand-in that just started takes a moment.
            var box = Lab.box(in: front)
            for _ in 0..<20 where box == nil {
              try await Task.sleep(for: .milliseconds(200))
              box = Lab.box(in: front)
            }
            if let box { AXUIElementSetAttributeValue(box, "AXFocused" as CFString, kCFBooleanTrue) }
            try await Task.sleep(for: .milliseconds(200))
            entry.log.append("box found=\(box != nil) focus=\(front.app.element("AXFocusedUIElement")?.text("AXRole") ?? "none")")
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
          if step.flow == nil || step.flow == "bar" { show() }
          session.refresh()
          // Text without a box is copied. Give the clipboard back afterwards.
          let board = NSPasteboard.general
          let copied = step.flow == nil ? [] : (board.pasteboardItems ?? []).map { item in
            item.types.compactMap { type in item.data(forType: type).map { (type, $0) } }
          }
          let count = board.changeCount
          Lab.putBack = step.flow == nil ? nil : {
            guard board.changeCount != count else { return }
            board.clearContents()
            board.writeObjects(copied.map { parts in
              let item = NSPasteboardItem()
              for (type, data) in parts { item.setData(data, forType: type) }
              return item
            })
          }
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
          // Let the models get ready, as they would while the pill sits open.
          if wave != nil { entry.log.append("large=\((try? await session.voice.call(Request(op: "warm")).large) ?? false)") }
          if let tool = step.tool {
            Brain.tool = URL(fileURLWithPath: tool)
            session.brain.cancel()
          }
          session.brain.rest(step.offline == true ? 600 : 0)
          if session.canThink { session.brain.warm() }
          try await Task.sleep(for: .milliseconds(700))
          var start = ProcessInfo.processInfo.systemUptime
          if let (samples, rate) = wave {
            let (stream, feed) = AsyncStream<Microphone.Chunk>.makeStream()
            if let flow = step.flow {
              session.startFlow(stream)
              if flow == "tap" { session.lockFlow() }
              if flow == "command" { session.commandFlow() }
            } else {
              session.hear(stream)
            }
            let size = Int(rate * 0.12)
            // Letting go of Fn ends it right after the last word.
            let all = samples + [Float](repeating: 0.0001, count: Int(rate * (step.flow == nil ? 1.6 : 0.2)))
            for at in Swift.stride(from: 0, to: all.count, by: size) {
              let part = all[at..<min(at + size, all.count)]
              feed.yield(.init(data: part.withUnsafeBytes { Data($0) }, rate: rate))
              try await Task.sleep(for: .milliseconds(120))
              if at < samples.count { start = ProcessInfo.processInfo.systemUptime }
              if step.flow != nil, let words = session.flow?.words, !words.isEmpty, Lab.sent.last != "  bar: " + words {
                Lab.sent.append("  bar: " + words)
              }
            }
            entry.log.append("typist=\(session.typist != nil)")
            if step.flow != nil { session.finishFlow() }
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
            if event.then.hasPrefix("type:") {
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
            } else if event.then == "focus" {
              Lab.sent.append("  bar visible=\(panel.isVisible) typing=\(pill.hasTypingFocus) front=\(NSWorkspace.shared.frontmostApplication?.localizedName ?? "")")
            } else if event.then == "again" {
              // Control-Command-V.
              session.repeatFlow()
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
          let limit = ProcessInfo.processInfo.systemUptime + (step.limit ?? 45)
          repeat {
            try await Task.sleep(for: .milliseconds(100))
          } while (session.busy || session.flow != nil || session.pumping != nil || !session.work.isEmpty)
            && ProcessInfo.processInfo.systemUptime < limit
          entry.seconds = ((ProcessInfo.processInfo.systemUptime - start) * 100).rounded() / 100
          entry.result = session.result
          if step.flow != nil {
            entry.log.append("flow=\(session.lastFlow) · bar visible=\(panel.isVisible) · prompt=\(session.prompt) · status=\(session.status)")
          }
          if step.flow != nil, board.changeCount != count {
            entry.log.append("copied=\(board.string(forType: .string) == session.lastFlow)")
          }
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
