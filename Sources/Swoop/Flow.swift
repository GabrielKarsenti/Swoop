import AppKit
import Carbon.HIToolbox
import FoundationModels
import Policy

/// Dictation anywhere: hold Fn and talk, let go, and clean text appears at the cursor. A tap
/// keeps listening until the next tap. Speech and cleanup both run on this Mac. Fn with Control
/// is for asking: change the selected text, or do what the words say.
struct FlowState {
  let id = UUID()
  /// Tapped, not held.
  var locked = false
  var cleaning = false
  /// Control was held too, so the words say what to do.
  var commanding = false
  /// Seconds until Return is pressed, after “press enter”.
  var sending = 0
  var words = ""
}

/// What is around the cursor when dictation starts: the selected text, and nearby text to take
/// the spelling of names from. It is read on this Mac and dropped when the dictation ends.
struct FlowScene: Sendable {
  var selected = ""
  var texts = [String]()

  static func read(_ front: Target, names: Bool) -> FlowScene {
    // Browsers and Electron apps need a moment before they say where the cursor is.
    front.wake()
    var scene = FlowScene()
    guard front.eligible, let focus = front.app.element("AXFocusedUIElement"), !focus.protectedField else { return scene }
    let selected = focus.text("AXSelectedText")
    if selected.utf16.count <= 6000, !selected.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { scene.selected = selected }
    guard names, front.teaches else { return scene }
    // From the cursor outward, so the closest names come first.
    let end = ProcessInfo.processInfo.systemUptime + 0.5
    var left = 500
    var last: AXUIElement?
    var node: AXUIElement? = focus
    while let root = node, left > 0, ProcessInfo.processInfo.systemUptime < end {
      var queue = [root]
      while !queue.isEmpty, left > 0, ProcessInfo.processInfo.systemUptime < end {
        let item = queue.removeFirst()
        if let last, CFEqual(item, last) { continue }
        left -= 1
        guard !item.protectedField else { continue }
        for key in ["AXValue", "AXTitle", "AXDescription"] {
          let text = item.text(key)
          if text.count > 3 { scene.texts.append(String(text.suffix(2000))) }
        }
        queue += (item.attr("AXChildren") as? [AXUIElement] ?? []).suffix(60)
      }
      if root.text("AXRole") == "AXWindow" { break }
      last = root
      node = root.element("AXParent")
    }
    return scene
  }
}

/// Rewrites dictated text with the model built into macOS, in pieces, while the user still talks.
@MainActor
final class Polisher {
  private final class Once { var done = false }
  private var jobs = [String: Task<String, Never>]()
  private var ready = [String: String]()
  private var names = [String]()
  private var certain = [(wrong: String, right: String)]()
  private var asked = [(wrong: String, right: String)]()
  /// The Words note itself. Anything that sounds like one of these is spelled like it.
  private var listed = [String]()
  var enabled = true
  #if LAB
    static var log = [String]()
  #endif

  static var available: Bool {
    if #available(macOS 26, *) { return SystemLanguageModel.default.isAvailable }
    return false
  }
  static func isWord(_ text: String) -> Bool {
    let checker = NSSpellChecker.shared
    return checker.checkSpelling(
      of: text, startingAt: 0, language: "en", wrap: false, inSpellDocumentWithTag: 0, wordCount: nil
    ).location == NSNotFound
  }
  /// The names the user keeps in the Words note, and how they get misheard.
  func begin(_ vault: Vault) {
    jobs.values.forEach { $0.cancel() }
    jobs = [:]
    ready = [:]
    // “Notes” and “Canvas” are also words, so only names that can't be anything else are certain.
    names = vault.names.filter { name in
      name.dropFirst().contains { $0.isUppercase || !($0.isLetter || $0 == " ") } || !Self.isWord(name.lowercased())
    }
    (certain, asked) = Polish.sort(vault.corrections, isWord: Self.isWord)
    listed = vault.words
    Self.warm()
  }
  /// The model takes a while to load after a long rest, so ask for it as soon as Fn goes down.
  static func warm() {
    guard #available(macOS 26, *), available else { return }
    session(Polish.rules, Polish.examples.map { (Polish.wrap($0.0), $0.1) }).prewarm()
  }
  @available(macOS 26, *)
  nonisolated private static func session(_ rules: String, _ examples: [(String, String)]) -> LanguageModelSession {
    func text(_ words: String) -> [Transcript.Segment] { [.text(.init(content: words))] }
    var entries: [Transcript.Entry] = [
      .instructions(.init(segments: text(rules), toolDefinitions: []))
    ]
    for (said, meant) in examples {
      entries.append(.prompt(.init(segments: text(said))))
      entries.append(.response(.init(assetIDs: [], segments: text(meant))))
    }
    return LanguageModelSession(
      model: SystemLanguageModel(guardrails: .permissiveContentTransformations),
      transcript: Transcript(entries: entries))
  }
  /// Apple's model turns a question away while another app keeps it busy, so ask again shortly.
  nonisolated private static func patient(_ work: @Sendable () async throws -> String) async -> String? {
    for wait in [250, 700, 0] {
      if let answer = try? await work() { return answer }
      guard wait > 0, !Task.isCancelled else { return nil }
      try? await Task.sleep(for: .milliseconds(wait))
    }
    return nil
  }
  nonisolated private static func ask(_ text: String, _ missing: [String]) async -> String? {
    guard #available(macOS 26, *) else { return nil }
    let answer = await patient {
      try await session(Polish.rules, Polish.examples.map { (Polish.wrap($0.0), $0.1) }).respond(
        to: Polish.wrap(text, missing: missing),
        options: GenerationOptions(samplingMode: .greedy, maximumResponseTokens: 40 + text.count / 2)
      ).content.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    #if LAB
      if let answer {
        let kept = Polish.accepts(answer, for: text)
        await MainActor.run { log.append((kept ? "cleaned: " : "REFUSED: ") + answer) }
      }
    #endif
    return answer
  }

  /// Lines, each in the pieces that are cleaned on their own, with the mark of a list item.
  private func plan(_ said: [String]) -> [(mark: String, pieces: [String])] {
    let text = said.joined(separator: " ")
    // Another language keeps its words. “Um” is “one” in Portuguese.
    guard Polish.isEnglish(text) else { return [("", [text])] }
    return Polish.lists(Polish.marks(text)).components(separatedBy: "\n").map { line in
      let (mark, line) = Polish.bullet(line)
      return (mark, Polish.pieces([Polish.spell(Polish.address(Vault.replace(certain, in: line), asked), names: names)]))
    }
  }
  /// Changes text the way the user asked.
  func edit(_ text: String, _ instruction: String) async -> String? {
    guard #available(macOS 26, *), Self.available else { return nil }
    let answer = await Self.patient {
      try await Self.session(Edit.rules, Edit.examples.map { (Edit.wrap($0.0, $0.1), $0.2) }).respond(
        to: Edit.wrap(instruction, text),
        options: GenerationOptions(samplingMode: .greedy, maximumResponseTokens: 300 + text.count)
      ).content
    }
    return Edit.accept(answer, for: text)
  }
  private func start(_ piece: String) -> Task<String, Never> {
    if let job = jobs[piece] { return job }
    let english = Polish.isEnglish(piece)
    let useModel = enabled && english && Self.available
    let names = names
    let job = Task { [weak self] in
      let text =
        !english ? piece.prefix(1).uppercased() + piece.dropFirst()
        : useModel
        ? Polish.spell(await Polish.rewrite(piece, names: names) { await Self.ask($0, $1) }, names: names) : Polish.basic(piece)
      if !Task.isCancelled { self?.ready[piece] = text }
      return text
    }
    jobs[piece] = job
    return job
  }
  /// The user paused. Clean what they said so far, so little is left to do at the end.
  func ahead(_ said: [String]) {
    let pieces = Set(plan(said).flatMap(\.pieces))
    for (piece, job) in jobs where !pieces.contains(piece) {
      job.cancel()
      jobs[piece] = nil
    }
    for piece in pieces { _ = start(piece) }
  }
  /// What to show while the user talks: clean where that is done, as heard where it isn't.
  func preview(_ said: [String], _ newest: String) -> String {
    let lines = plan(said).map { line in line.mark + line.pieces.map { ready[$0] ?? $0 }.joined(separator: " ") }
    return (lines + [newest]).filter { !$0.isEmpty }.joined(separator: " ")
  }
  func finish(_ said: [String]) async -> String {
    var lines = [String]()
    let plan = plan(said)
    ahead(said)
    // The model may still be loading. Rather than keep the user waiting, tidy without it.
    var patience = 5.0
    for line in plan {
      var parts = [String]()
      for piece in line.pieces {
        let begun = ProcessInfo.processInfo.systemUptime
        parts.append(await value(of: start(piece), within: patience) ?? Polish.basic(piece))
        patience = max(1.5, patience - (ProcessInfo.processInfo.systemUptime - begun))
      }
      lines.append(line.mark + (line.mark.isEmpty ? Polish.join(parts) : Polish.item(Polish.join(parts))))
    }
    // A line break at the start or end was asked for, so it stays.
    let whole = SplitNames.mend(lines.joined(separator: "\n"), names: listed, commanding: false)
    return Polish.nearby(whole, names: listed, isWord: Self.isWord).trimmingCharacters(in: .whitespaces)
  }
  private func value(of job: Task<String, Never>, within seconds: Double) async -> String? {
    let once = Once()
    return await withCheckedContinuation { waiting in
      Task {
        let text = await job.value
        guard !once.done else { return }
        once.done = true
        waiting.resume(returning: text)
      }
      Task {
        try? await Task.sleep(for: .seconds(seconds))
        guard !once.done else { return }
        once.done = true
        waiting.resume(returning: nil)
      }
    }
  }
}

@MainActor
extension Session {
  var usesFn: Bool {
    get { !preferences.bool(forKey: "neverFn") }
    set { preferences.set(!newValue, forKey: "neverFn") }
  }
  var polishes: Bool {
    get { !preferences.bool(forKey: "neverPolish") }
    set { preferences.set(!newValue, forKey: "neverPolish") }
  }
  /// Write the words in the bar while the user talks. Otherwise there is only a small wave.
  var showsWords: Bool {
    get { preferences.bool(forKey: "showWords") }
    set { preferences.set(newValue, forKey: "showWords") }
  }
  var learnsNames: Bool {
    get { !preferences.bool(forKey: "neverLearnNames") }
    set { preferences.set(!newValue, forKey: "neverLearnNames") }
  }
  /// The user's phrases and styles, from the Dictation note.
  var manner: Manner { Manner(mind.text(of: Manner.file) ?? "") }
  func openManner() {
    if mind.text(of: Manner.file) == nil,
      let starter = Bundle.main.resourceURL?.appendingPathComponent("Memory/" + Manner.file),
      let text = try? String(contentsOf: starter, encoding: .utf8)
    {
      mind.write(Manner.file, text)
    }
    mind.open(mind.folder.appendingPathComponent(Manner.file))
  }
  var macMic: Bool {
    get { !preferences.bool(forKey: "chosenMicOnly") }
    set {
      preferences.set(!newValue, forKey: "chosenMicOnly")
      microphone.prefersMac = newValue
    }
  }
  /// Wispr Flow listens to Fn as well. While it runs, the key is its own, so text never comes twice.
  static var fnTaken: Bool {
    NSWorkspace.shared.runningApplications.contains { app in
      app.localizedName == "Wispr Flow" || app.bundleIdentifier?.lowercased().contains("wispr") == true
    }
  }

  func startFlow(_ recorded: AsyncStream<Microphone.Chunk>? = nil) {
    // The one before may still be on its way to the box.
    guard flow == nil || flow?.cleaning == true else { return }
    refreshPermissions()
    guard mic || recorded != nil else {
      requestMic()
      return explain("Allow Microphone access to dictate")
    }
    guard access else {
      requestAccess()
      return explain("Allow Accessibility to dictate")
    }
    // A call picks up again by itself when the phone sends more sound.
    let resume = recording && !microphone.isFar || flowResumes
    finishTyping()
    let before = [hearing, flowJob, typist == nil ? nil : pumping].compactMap { $0 }
    // One microphone, one listener. Commands wait until the dictation is done.
    utterance = UUID()
    recording = false
    heard = ""
    player?.stop()
    speaking = false
    cacheExpiry?.cancel()
    do {
      let stream = try recorded ?? microphone.start()
      flowResumes = resume
      let state = FlowState()
      flowLevel = 0
      flow = state
      onFlow?(true)
      flowWatch?.cancel()
      flowScene = Target(NSWorkspace.shared.frontmostApplication).map { front in
        let names = learnsNames
        return Task.detached { FlowScene.read(front, names: names) }
      }
      flowJob = Task {
        for job in before { await job.value }
        await dictate(stream, state.id)
      }
    } catch {
      flow = nil
      microphone.stop()
      explain(error.localizedDescription)
    }
  }
  /// Fn with Control. The words are for Swoop.
  func commandFlow() {
    if flow == nil || flow?.cleaning == true { startFlow() }
    if flow?.cleaning == false { flow?.commanding = true }
  }
  /// Types the last dictation again, wherever the cursor is now.
  func repeatFlow() {
    guard flow == nil, !lastFlow.isEmpty else { return }
    let text = lastFlow
    if let refused {
      known.learn(refused.samples, at: refused.place, claimed: true)
      self.refused = nil
    }
    Task {
      do { try await place(text, plain: true) } catch { offer(text, why: error.localizedDescription) }
    }
  }
  func lockFlow() { flow?.locked = true }
  func finishFlow() {
    guard let state = flow, !state.cleaning else { return }
    flow?.cleaning = true
    // People let go during the last word, so listen a moment longer.
    Task {
      try? await Task.sleep(for: .milliseconds(200))
      if flow?.id == state.id { microphone.stop() }
    }
  }
  func cancelFlow() {
    guard let state = flow else { return }
    flowDropped.insert(state.id)
    microphone.stop()
    endFlow(state.id)
  }
  private func endFlow(_ id: UUID) {
    guard flow?.id == id else { return }
    flow = nil
    onFlow?(false)
    expireCache()
    let resume = flowResumes
    flowResumes = false
    if resume, isOpen {
      // The mic was on for commands before, so it goes back to that.
      let job = flowJob
      Task {
        await job?.value
        if flow == nil, isOpen, !recording { listen(keeping: keeps) }
      }
    }
  }
  private func explain(_ message: String) {
    failed = true
    status = message
    onExplain?()
  }

  private func dictate(_ stream: AsyncStream<Microphone.Chunk>, _ id: UUID) async {
    mind.refresh()
    polisher.enabled = polishes
    polisher.begin(mind.vault)
    var said = [String]()
    var newest = ""
    let near = NearVoice(microphone, preferences, known: known)
    refused = nil
    /// What somebody else said, and the part of it that may have been the person after all.
    var theirs = [String]()
    var maybe = [String]()
    var rate = 48000.0
    var seconds = 0.0
    var spoke = 0.0
    // Only the time with sound in it, for words a minute.
    var talked = 0.0
    func show() {
      guard flow?.id == id else { return }
      let words = polisher.preview(said, near.isReal ? newest : "")
      if flow?.words != words { flow?.words = words }
    }
    do {
      _ = try await voice.call(Request(op: "begin", names: mind.expected, who: known.isOn))
      for await chunk in stream {
        guard !flowDropped.contains(id) else { break }
        seconds += Double(chunk.data.count / 4) / chunk.rate
        rate = chunk.rate
        let heard = near.hear(chunk, talking: !newest.isEmpty)
        if flow?.id == id { flowLevel = near.swing }
        // A tap by accident, or someone who walked away.
        let nothing = said.isEmpty && (newest.isEmpty || !near.isReal)
        if flow?.id == id, flow?.locked == true, seconds - spoke > (nothing ? 10 : 60) {
          if nothing { cancelFlow() } else { finishFlow() }
        }
        for piece in heard {
          talked += Double(piece.data.count / 4) / piece.rate
          let part = try await voice.call(Request(op: "chunk", samples: piece.data, rate: piece.rate))
          let text = part.text ?? ""
          await near.look(voice, ended: part.ended == true)
          if text != newest, near.isReal { spoke = seconds }
          newest = text
          guard part.ended == true else { continue }
          let whole = try await voice.call(Request(op: "next")).text ?? newest
          newest = ""
          if !whole.isEmpty, near.isReal {
            said.append(whole)
            polisher.ahead(said)
          } else if near.isSomeoneElse {
            theirs.append(whole)
            if near.isClose { maybe.append(whole) }
          }
          near.next()
        }
        show()
      }
      guard !flowDropped.contains(id) else {
        _ = try? await voice.call(Request(op: "cancel"))
        flowDropped.remove(id)
        return
      }
      // Whoever ends a dictation themselves said something, however quietly. One that nobody talked in
      // was cancelled above.
      let murmured = await near.finish(gently: said.isEmpty && newest.isEmpty, rate: rate)
      for piece in murmured { _ = try await voice.call(Request(op: "chunk", samples: piece.data, rate: piece.rate)) }
      await near.look(voice, ended: true)
      let last = try await voice.call(Request(op: "finish")).text ?? ""
      newest = ""
      if !last.isEmpty, near.isReal {
        said.append(last)
      } else if !last.isEmpty, near.isSomeoneElse {
        theirs.append(last)
        if near.isClose { maybe.append(last) }
      }
      if !said.isEmpty { near.learn() }
      if flow?.id == id { flow?.cleaning = true }
      show()
      #if LAB
        Lab.sent.append("said: " + said.joined(separator: " | "))
        let begun = ProcessInfo.processInfo.systemUptime
      #endif
      let scene = await flowScene?.value ?? FlowScene()
      flowScene = nil
      let commanding = flow?.id == id && flow?.commanding == true
      if said.isEmpty, !theirs.isEmpty, flow?.id == id {
        // Whoever holds the key and talks expects words, so say why there are none.
        endFlow(id)
        return doubt(theirs, near.others, at: near.source, part: false)
      }
      let heard = said.joined(separator: " ")
      if commanding || (!scene.selected.isEmpty && Edit.isOne(heard)) {
        let ask = Polish.basic(mind.spelled(heard))
        guard flowDropped.remove(id) == nil else { return }
        guard !ask.isEmpty else { return endFlow(id) }
        if !scene.selected.isEmpty, Edit.isOne(ask, meant: commanding) {
          flow?.commanding = true
          flow?.words = ""
          await change(scene.selected, ask, id)
        } else {
          endFlow(id)
          onRequest?(ask)
        }
        return
      }
      var press = false
      if !said.isEmpty {
        let (rest, wish) = Polish.enter(heard)
        press = wish
        // The words themselves aren't part of the message.
        if wish { said = rest.isEmpty ? [] : [rest] }
      }
      var text = said.isEmpty ? "" : await polisher.finish(said)
      if learnsNames { text = Polish.nearby(text, names: Polish.names(in: scene.texts, isWord: Polisher.isWord), isWord: Polisher.isWord) }
      #if LAB
        Lab.sent += Polisher.log + [String(format: "cleaned in %.2f s", ProcessInfo.processInfo.systemUptime - begun)]
        Polisher.log = []
      #endif
      guard flowDropped.remove(id) == nil else { return }
      if !text.isEmpty {
        lastFlow = manner.expand(text)
        let app = NSWorkspace.shared.frontmostApplication?.localizedName ?? ""
        do {
          try await place(text)
          records.add(.dictation, lastFlow, app: app, seconds: talked)
        } catch {
          records.add(.dictation, lastFlow, app: app, seconds: talked, hidden: Typist.nearPassword)
          endFlow(id)
          offer(lastFlow, why: error.localizedDescription)
          return
        }
      }
      if press { try await pressReturn(id) }
      endFlow(id)
      if !maybe.isEmpty { doubt(maybe, near.close, at: near.source, part: true) }
    } catch {
      microphone.stop()
      voice.cancel()
      let known = flowDropped.remove(id) != nil
      endFlow(id)
      if !known { explain("Dictation stopped. " + error.localizedDescription) }
    }
  }

  /// These words were left out. Control-Command-V types them after all, and teaches Swoop the voice.
  private func doubt(_ words: [String], _ samples: [OwnVoice.Sample], at place: String, part: Bool) {
    lastFlow = Polish.basic(mind.spelled(words.joined(separator: " ")))
    refused = (samples, place)
    failed = false
    status = (part ? "Part of that " : "That ") + Self.notYou + ". If it was, press ⌃⌘V."
    onExplain?()
  }

  /// Replaces the selected text with what the user asked for. Command-Z brings it back.
  private func change(_ selected: String, _ ask: String, _ id: UUID) async {
    var answer = await polisher.edit(selected, ask)
    if answer == nil, let reply = try? await think(
      Request(op: "ask", text: ask + ". Return only the rewritten text.", context: selected))
    {
      answer = Edit.accept(reply.text, for: selected)
    }
    guard flowDropped.remove(id) == nil else { return }
    guard let answer else {
      endFlow(id)
      return explain("I couldn’t change that text. Try saying it another way.")
    }
    let text = Edit.frame(answer, like: selected)
    lastFlow = answer
    #if LAB
      Lab.sent.append("edit: " + ask + " -> " + answer)
    #endif
    do {
      try await place(text, plain: true, over: selected)
      endFlow(id)
    } catch {
      endFlow(id)
      offer(answer, why: error.localizedDescription)
    }
  }
  /// “Press enter” at the end of a dictation. It counts down first, and Escape stops it.
  private func pressReturn(_ id: UUID) async throws {
    guard let front = Target(NSWorkspace.shared.frontmostApplication), front.eligible,
      let focus = front.app.element("AXFocusedUIElement"), Typist.takesText(focus),
      !Desktop.asksPassword(Desktop.shell(focus, in: front) ? Desktop.lastLine(focus) : "")
    else { throw Problem("I can’t press Return here.") }
    for second in Access.allows(.freely) ? [] : [3, 2, 1] {
      flow?.sending = second
      for _ in 0..<10 {
        try await Task.sleep(for: .milliseconds(100))
        guard flow?.id == id, flowDropped.remove(id) == nil else { return }
      }
    }
    guard NSWorkspace.shared.frontmostApplication?.processIdentifier == front.pid,
      let now = front.app.element("AXFocusedUIElement"), CFEqual(now, focus)
    else { throw Problem("The cursor moved, so I didn’t press Return.") }
    try Desktop.press(Key("return")!, in: front)
    lastTyped = nil
  }
  /// For a while after a dictation, notice when the user fixes the spelling of a name in it, and
  /// add that spelling to the Words note.
  private func watch(_ field: AXUIElement, _ typed: String, _ front: Target) {
    flowWatch?.cancel()
    guard learnsNames, front.teaches, typed.count < 1500 else { return }
    flowWatch = Task {
      var found: (wrong: String, right: String)?
      for _ in 0..<45 {
        try? await Task.sleep(for: .seconds(2))
        guard !Task.isCancelled else { return }
        guard let now = field.attr("AXValue") as? String, now.utf16.count < 20_000 else { break }
        let next = Polish.fixed(typed, in: now, isWord: Polisher.isWord)
        // Two looks that agree, so a name that is half typed doesn't count.
        if let next, let found, next == found { break }
        // The message was sent and the box is empty again.
        if next == nil, found != nil { break }
        found = next
      }
      guard let found, !Task.isCancelled else { return }
      learn(found.right, for: found.wrong)
    }
  }
  /// A word the person taught, by voice, in the bar or in the window.
  @discardableResult
  func spell(_ spelling: Spelling, typed: Bool = false) throws -> String {
    guard Lessons.savable(spelling.right), Lessons.savable(spelling.wrong ?? "a") else {
      throw Problem("I don’t save passwords, codes or long numbers.")
    }
    mind.refresh()
    // Said without spelling it, a known name may have been misheard again.
    let said = typed ? spelling.right : mind.spelled(spelling.right)
    let right = Rules.normal(said) == Rules.normal(spelling.right) ? spelling.right : said
    guard let note = mind.text(of: "Words.md") else { throw Problem("I can’t find the Words note in my memory.") }
    if let next = Vault.respell(Spelling(right, wrong: spelling.wrong), in: note, at: Date()) { mind.write("Words.md", next) }
    mind.refresh()
    return "Got it: " + right + ". I’ll listen for it and spell it that way."
  }
  func learn(_ right: String, for wrong: String) {
    mind.refresh()
    guard let note = mind.text(of: "Words.md"), let next = Vault.teach(right, wrong: wrong, in: note, at: Date()) else { return }
    mind.write("Words.md", next)
    #if LAB
      Lab.sent.append("learned " + wrong + " -> " + right)
    #endif
  }

  /// Types at the cursor, in whatever app is in front. `plain` text goes in exactly as it is, and
  /// `over` is the selection it replaces.
  private func place(_ text: String, plain: Bool = false, over: String? = nil) async throws {
    if over == nil, onDictated?(plain ? text : manner.expand(text)) == true { return }
    guard !IsSecureEventInputEnabled() else { throw Problem("A password field is in use.") }
    guard let front = Target(NSWorkspace.shared.frontmostApplication) else { throw Problem("No app is in front.") }
    guard front.eligible || ActionPolicy.allowsApp(front.bundle, name: front.name) else {
      throw Problem("I don’t type into " + front.name + ".")
    }
    var focus: AXUIElement?
    for _ in 0..<8 {
      focus = front.app.element("AXFocusedUIElement")
      if focus != nil { break }
      try await Task.sleep(for: .milliseconds(60))
    }
    // Key presses outside a text box could be shortcuts, such as “e” to archive a mail.
    guard let focus, Typist.takesText(focus) else { throw Problem("No text box was selected.") }
    let area = focus.text("AXRole") == "AXTextArea"
    let shell = Desktop.shell(focus, in: front)
    if shell, Desktop.asksPassword(Desktop.lastLine(focus)) { throw Problem("That’s asking for a password.") }
    if let over {
      guard front.eligible, !shell else { throw Problem("I don’t change text in " + front.name + ".") }
      guard focus.text("AXSelectedText") == over else { throw Problem("The selection changed.") }
    }
    var words = text
    if !plain {
      words = Polish.fit(text, after: focus.before(60), search: !area)
      let manner = manner
      let title = front.web ? front.app.element("AXFocusedWindow")?.text("AXTitle") ?? "" : ""
      let style = manner.style(bundle: front.bundle, name: front.name, title: title, web: front.web)
      // Terminals and search boxes have rules of their own.
      if front.eligible, area, !shell { words = Manner.dress(words, style, names: mind.vault.names) }
      words = manner.expand(words)
    }
    // A new line in a terminal would run what was typed so far.
    if !area || shell || !front.eligible { words = words.split(whereSeparator: \.isNewline).joined(separator: " ") }
    let typist = Typist(front, field: focus, label: focus.label, dictated: true)
    try await typist.type(words)
    guard !typist.waiting else { throw Problem("The cursor moved to another app.") }
    lastTyped = (front.pid, words.trimmingCharacters(in: .whitespacesAndNewlines))
    if !plain, !shell { watch(focus, words, front) }
  }
  /// There was nowhere to type, so nothing the user said is lost.
  private func offer(_ text: String, why: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
    onExplain?()
    failed = false
    prompt = why + " I copied it, so press ⌘V."
    result = text
    answered = true
  }
}
