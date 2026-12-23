import AVFoundation
import AppKit
import Policy

enum Diagnostics {
  @MainActor static func sample() throws -> Data {
    let frame = NSRect(x: 0, y: 0, width: 448, height: 180)
    let image = NSImage(size: frame.size)
    image.lockFocus()
    NSColor.white.setFill()
    frame.fill()
    let label = "ORBIT 42" as NSString
    label.draw(
      at: NSPoint(x: 64, y: 58),
      withAttributes: [.font: NSFont.boldSystemFont(ofSize: 62), .foregroundColor: NSColor.black])
    image.unlockFocus()
    guard let tiff = image.tiffRepresentation,
      let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
    else { throw Problem("Test image unavailable.") }
    return png
  }
  struct Spoken {
    let transcript: String
    let streamed: StreamingGate
    let ended: Bool
    let early: Double?
  }
  static func speech(_ voice: Worker, _ phrase: String) async throws -> Spoken {
    let spoken = try await voice.call(Request(op: "speak", text: phrase))
    guard let wave = spoken.audio, wave.count > 44, let data = wave.range(of: Data("data".utf8)),
      data.upperBound + 4 < wave.count
    else { throw Problem("Kokoro produced no WAV audio.") }
    let audio = wave.dropFirst(data.upperBound + 4)
    let samples = audio.withUnsafeBytes { buffer in
      (0..<(buffer.count / 2)).map { n in
        Float(Int16(littleEndian: buffer.loadUnaligned(fromByteOffset: n * 2, as: Int16.self)))
          / 32768
      }
    }
    _ = try await voice.call(Request(op: "begin"))
    var gate = StreamingGate()
    var ended = false
    var early: Double?
    let input = samples + [Float](repeating: 0, count: 48000)
    for i in stride(from: 0, to: input.count, by: 2880) {
      try Task.checkCancellation()
      let bytes = input[i..<min(i + 2880, input.count)].withUnsafeBytes { Data($0) }
      let part = try await voice.call(Request(op: "chunk", samples: bytes, rate: 24000))
      let seconds = Double(i + bytes.count / 4) / 24000
      if gate.observe(part.text ?? "", at: seconds) != nil { early = seconds }
      if part.ended == true, !(part.text ?? "").isEmpty {
        ended = true
        if let time = early { early = seconds - time }
        break
      }
    }
    let transcript = try await voice.call(Request(op: "finish")).text ?? ""
    return Spoken(transcript: transcript, streamed: gate, ended: ended, early: early)
  }
  @MainActor static func run(
    model: Worker, voice: Worker, includeModel: Bool = true, report: (String) -> Void
  ) async throws {
    var known = 0
    for (id, path) in AppInventory.builtins where FileManager.default.fileExists(atPath: path) {
      guard let choice = AppInventory.builtin(id),
        choice.bundle == id, choice.eligible
      else { throw Problem("App path check failed for " + id) }
      try AppInventory.validate(choice)
      known += 1
    }
    report("Built-in app paths · \(known) verified without launching")
    let routes = [
      "Scroll down", "Move this window to the left", "Open Finder", "Open a new tab",
      "Open Finder then move it left", "Put Finder and Notes side by side",
    ]
    var latencies = [Double]()
    for i in 0..<300 {
      let before = ProcessInfo.processInfo.systemUptime
      let steps = try Router.route(routes[i % routes.count])
      guard !steps.isEmpty,
        steps.allSatisfy({
          if case .action = $0 { return true }
          return false
        })
      else { throw Problem("Direct command routing failed.") }
      latencies.append((ProcessInfo.processInfo.systemUptime - before) * 1000)
    }
    let sorted = latencies.sorted()
    report(
      String(format: "300 local routes · median %.3f ms · p95 %.3f ms", sorted[150], sorted[284]))
    report("Preparing local models…")
    let start = ProcessInfo.processInfo.systemUptime
    async let speechReady = voice.call(Request(op: "warm"))
    let language = Task { () throws -> String? in
      guard includeModel else { return nil }
      return try await model.call(Request(op: "warm")).text
    }
    defer { language.cancel() }
    guard try await speechReady.text == "ready",
      try await voice.call(Request(op: "warmOutput")).text == "ready"
    else {
      throw Problem("Voice warm-up failed.")
    }
    report("Voice ready · \(Int(1000 * (ProcessInfo.processInfo.systemUptime - start))) ms")
    let casesSpoken: [(String, [Intent])] = [
      ("Open Finder.", [.action(.open("com.apple.finder"))]),
      (
        "Open Finder then move it left.",
        [.action(.open("com.apple.finder")), .action(.tile("left"))]
      ),
      (
        "Scroll down then move the window to the right.",
        [.action(.scroll(-1)), .action(.tile("right"))]
      ),
    ]
    for (phrase, expected) in casesSpoken {
      let audio = try await speech(voice, phrase)
      let actions = try Router.route(audio.transcript, spoken: true)
      let rest = try audio.streamed.remaining(in: actions)
      let committed = audio.streamed.committed.map { [Intent.action($0)] } ?? []
      guard audio.ended, actions == expected, committed + rest == expected else {
        throw Problem("Speech command mismatch · " + audio.transcript)
      }
      if expected.first == .action(.scroll(-1)) {
        guard audio.streamed.committed == .scroll(-1), let seconds = audio.early, seconds > 0 else {
          throw Problem("The simulated scroll never streamed before speech ended.")
        }
        report("Streaming · first command ready \(Int(seconds * 1000)) ms before endpoint")
      }
      report(
        "Kokoro → Parakeet · “" + audio.transcript + "” · \(actions.count) "
          + (actions.count == 1 ? "step" : "steps"))
    }
    try Task.checkCancellation()
    if !includeModel { return }
    guard try await language.value == "ready", model.loaded, voice.loaded else {
      throw Problem("Model warm-up failed.")
    }
    let total = Int(1000 * (ProcessInfo.processInfo.systemUptime - start))
    report("Both workers ready after speech checks · \(total) ms")
    report("Checking the assistant’s name…")
    let identity = try await model.call(
      Request(op: "ask", text: "What is your name? Reply with just your name."))
    guard Rules.normal(identity.text ?? "") == "swoop" else {
      throw Problem("The assistant did not identify itself as Swoop.")
    }
    report("Assistant name · " + (identity.text ?? ""))
    try Task.checkCancellation()
    report("Checking Qwen’s target selection…")
    let finder = [
      "Back", "Forward", "Icon View", "List View", "Column View", "Gallery View", "Show Sidebar",
      "Search", "Downloads", "Documents",
    ]
    let preview = [
      "Previous Page", "Next Page", "Zoom In", "Zoom Out", "Actual Size", "Thumbnails",
      "Rotate Left", "Search", "Share", "Print",
    ]
    let cases: [(String, Int)] = [
      ("Click Back", 1), ("Move forward", 2), ("Show as icons", 3), ("List View", 4),
      ("Arrange into columns", 5), ("Gallery View", 6), ("Show Sidebar", 7), ("Search", 8),
      ("Where are files I downloaded?", 9), ("Documents", 10), ("Previous Page", 1),
      ("Go to the following page", 2), ("Make this larger", 3), ("Zoom Out", 4),
      ("Show at original scale", 5), ("Thumbnails", 6), ("Turn the page counterclockwise", 7),
      ("Search", 8), ("Share", 9), ("Print", 10),
    ]
    var direct = 0
    var learned = 0
    for (i, pair) in cases.enumerated() {
      try Task.checkCancellation()
      let controls = (i < 10 ? finder : preview).enumerated().map {
        Control($0.offset + 1, "AXButton", $0.element)
      }
      let (phrase, expected) = pair
      if let found = Rules.exact(phrase, controls) {
        guard found == expected else { throw Problem("Label mismatch for " + phrase) }
        direct += 1
      } else {
        let target = try await model.call(Request(op: "select", text: phrase, controls: controls))
        guard target.id == expected else {
          throw Problem("Qwen missed the sample “" + phrase + "”.")
        }
        learned += 1
      }
    }
    guard learned > 0 else { throw Problem("Model selection untested.") }
    report("20 sample targets · " + String(direct) + " direct, " + String(learned) + " via Qwen")
    try Task.checkCancellation()
    let plan = try await model.call(
      Request(
        op: "plan", text: "Move the window to the right.",
        controls: [
          Control(1, "step", "Move window left"), Control(2, "step", "Move window right"),
          Control(3, "step", "Scroll down"),
        ], context: "Current app: Preview"))
    guard plan.id == 2,
      ActionPolicy.decide(
        .tile("right"), bundle: "com.apple.Preview",
        explicit: false, quick: true) == .review
    else { throw Problem("Planner or review gate mismatch.") }
    report("Planner · correct step and policy · \(plan.ms ?? 0) ms")
    report("Checking Qwen’s vision on a generated image…")
    let answer = try await model.call(
      Request(
        op: "ask", text: "Read the text in this image. Return only the letters and number.",
        image: try sample()))
    guard
      Rules.normal(answer.text ?? "").replacingOccurrences(of: " ", with: "").contains("orbit42")
    else { throw Problem("Qwen didn’t read the test image correctly.") }
    report("Vision · ORBIT 42 · \(answer.ms ?? 0) ms")
  }
  @MainActor static func preview(_ area: URL) throws {
    let session = Session()
    let panel = PillView(session: session)
    let window = NSWindow(
      contentRect: panel.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
    window.isOpaque = false
    window.backgroundColor = .clear
    window.contentView = panel
    for state in ["ready", "listening", "review", "response", "live", "share", "typing", "prompt"] {
      panel.endEditing()
      session.prompt = state == "prompt" ? "Open Google Chrome" : ""
      session.live = state == "live"
      session.share = state == "share"
      session.recording = state == "listening"
      session.busy = session.recording
      session.proposal =
        state == "review"
        ? Proposal(action: .open("com.apple.finder"), state: nil, title: "Open Finder") : nil
      session.result = state == "response" ? "Opened Finder." : ""
      panel.sync()
      if state == "typing" || state == "prompt" { panel.beginEditing() }
      panel.layoutSubtreeIfNeeded()
      guard let rep = panel.bitmapImageRepForCachingDisplay(in: panel.bounds) else {
        throw Problem("No image")
      }
      panel.cacheDisplay(in: panel.bounds, to: rep)
      try rep.representation(using: .png, properties: [:])?.write(
        to: area.appendingPathComponent("pill-" + state + ".png"))
    }
    let box = AnswerBox(pill: panel)
    for (name, sample) in [
      ("short", "12 times 12 is 144."),
      (
        "medium",
        "A heat pump moves heat instead of making it. A refrigerant absorbs heat outside, a compressor raises its temperature, and a coil releases that heat indoors."
      ),
      (
        "long",
        (1...30).map { "\($0). A sample line that is long enough to wrap in the box." }
          .joined(separator: "\n")
      ),
    ] {
      box.fill(sample)
      let frame = PillLayout.answer(
        height: box.height, by: NSRect(x: 600, y: 900, width: 240, height: 36),
        in: NSRect(x: 0, y: 0, width: 1440, height: 950))
      box.panel.setContentSize(frame.size)
      box.surface.layoutSubtreeIfNeeded()
      guard let rep = box.surface.bitmapImageRepForCachingDisplay(in: box.surface.bounds) else {
        throw Problem("Missing answer render.")
      }
      box.surface.cacheDisplay(in: box.surface.bounds, to: rep)
      try rep.representation(using: .png, properties: [:])?.write(
        to: area.appendingPathComponent("answer-" + name + ".png"))
      print("answer-\(name) text=\(box.height) box=\(frame.height)")
    }
    let review = ReviewController(
      Proposal(
        action: .insert("A sample line."), state: nil,
        title: "Insert text", details: "Field · Document\n\nA sample line.")
    ) { _ in }
    window.contentView = review.view
    window.setContentSize(review.preferredContentSize)
    review.view.layoutSubtreeIfNeeded()
    guard let rep = review.view.bitmapImageRepForCachingDisplay(in: review.view.bounds) else {
      throw Problem("Missing review render.")
    }
    review.view.cacheDisplay(in: review.view.bounds, to: rep)
    try rep.representation(using: .png, properties: [:])?.write(
      to: area.appendingPathComponent("review.png"))
  }
}
