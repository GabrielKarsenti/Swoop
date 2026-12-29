import AppKit
import FoundationModels
import Policy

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
  /// The model takes a while to load after a long rest, so ask for it early.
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
  var polishes: Bool {
    get { !preferences.bool(forKey: "neverPolish") }
    set { preferences.set(!newValue, forKey: "neverPolish") }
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
  /// How loud Swoop's own sounds and voice are on this Mac, as a part of the Mac's volume.
  var loudness: Double {
    get { Loudness.from(preferences.object(forKey: "loudness")) }
    set {
      preferences.set(Loudness.from(newValue), forKey: "loudness")
      player?.volume = Float(loudness)
      onLoudness?(loudness)
    }
  }
  /// Every sound Swoop makes goes through here, so none is louder than the others.
  func chime(_ name: String = "Glass") {
    guard let sound = NSSound(named: name) else { return }
    sound.volume = Float(loudness)
    sound.play()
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
}
