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
      /// Press this on behalf of the user after some seconds, to test taking over.
      var after: Double?
      var then: String?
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
    }
    nonisolated(unsafe) static var sent = [String]()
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
      return (window.text("AXTitle"), String((target.app.element("AXFocusedUIElement")?.text("AXValue") ?? "").prefix(400)))
    }
    func runLab() async {
      let done = Lab.folder.appendingPathComponent("done.json")
      try? FileManager.default.removeItem(at: done)
      var entries = [Lab.Entry]()
      func save(_ file: URL) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        try? encoder.encode(entries).write(to: file, options: .atomic)
      }
      let partial = Lab.folder.appendingPathComponent("partial.json")
      do {
        let steps = try JSONDecoder().decode(
          [Lab.Step].self, from: Data(contentsOf: Lab.folder.appendingPathComponent("tasks.json")))
        let speaker = Worker(.voice)
        for step in steps {
          Lab.sent = []
          var entry = Lab.Entry()
          entry.request = step.typed ?? step.said ?? step.wav ?? ""
          if let front = step.front {
            if Lab.doubles[front] != nil {
              _ = try await Lab.open(front, step.page.flatMap(URL.init(string:)))
            } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: front) {
              _ = try await NSWorkspace.shared.openApplication(at: url, configuration: .init())
            }
            try await Task.sleep(for: .milliseconds(900))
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
              session.take([.yes(delete: false)])
              try await Task.sleep(for: .milliseconds(1400))
              entry.log.append(session.status)
              session.take([.stop])
            } else {
            session.take(then == "stop" ? [.stop] : then == "send it" ? [.yes(delete: false)] : then == "delete it" ? [.yes(delete: true)] : [.command(then, done: [])])
            }
          }
          let limit = ProcessInfo.processInfo.systemUptime + (step.limit ?? 45)
          repeat {
            try await Task.sleep(for: .milliseconds(100))
          } while (session.busy || session.pumping != nil || !session.work.isEmpty)
            && ProcessInfo.processInfo.systemUptime < limit
          entry.seconds = ((ProcessInfo.processInfo.systemUptime - start) * 100).rounded() / 100
          entry.result = session.result
          entry.status = session.status
          entry.failed = session.failed
          entry.steps = session.completed
          entry.pending = session.proposal.map { $0.title + " | " + $0.details } ?? ""
          entry.turns = Lab.sent.filter { $0.hasPrefix(">") }.count
          entry.log += Lab.sent
          let target = Target(NSWorkspace.shared.frontmostApplication)
          entry.front = target?.bundle ?? "none"
          try await Task.sleep(for: .milliseconds(250))
          (entry.window, entry.box) = text(target)
          entries.append(entry)
          save(partial)
          if session.busy { session.stop() }
        }
        speaker.cancel()
      } catch {
        entries.append(Lab.Entry(request: "lab", result: error.localizedDescription, failed: true))
      }
      hide()
      session.unloadModels()
      save(done)
      NSApp.terminate(nil)
    }
  }
#endif
