import Foundation
import Testing

@testable import Policy

private let claude = """
  ---
  app: Claude
  bundle: com.anthropic.claudefordesktop
  also: claude desktop, claude app
  ---
  # Claude

  [[About Swoop]]

  ## Where things are

  - **Prompt box** · bottom center · also: chat box, message box, prompt
  - **Sidebar button** · top left · seen 2026-12-23

  ## Shortcuts

  - **New chat** · Command N
  """
private let projects = """
  # Projects

  ## About this note

  - Edit anything here.

  ## Off Willow

  - **What it is:** An iPhone wake-up routine app
  - **Also called:** garden app, off-willow
  - **Folder:** [Off Willow](file:///Users/x/Documents/Projects/Off%20Willow)
  - **GitHub:** https://github.com/x/off-willow

  ## Slow Glow Lane

  - **What it is:** The lamp controller
  - **Folder:** [Slow Glow Lane](file:///Users/x/Documents/Projects/Slow%20Glow%20Lane)

  ## Vostok

  - **What it is:** Menu bar app for keep-awake sessions
  """
private let look = """
  # Where to Look

  - **Claude usage** · https://claude.ai/settings/usage · also: how much Claude is left
  - **Grades** · Canvas · https://canvas.example.edu
  """
private let vault = Vault(files: [
  ("Apps/Claude.md", claude), ("Projects.md", projects), ("Where to Look.md", look),
])

@Test func notesBecomeFacts() {
  let note = vault.note(bundle: "com.anthropic.claudefordesktop")
  #expect(note?.name == "Claude" && note?.folder == "Apps")
  #expect(note?.also == ["claude desktop", "claude app"])
  let box = note?.facts.first { $0.name == "Prompt box" }
  #expect(box?.section == "Where things are" && box?.seen == false)
  #expect(box?.also == ["chat box", "message box", "prompt"])
  #expect(vault.note(named: "Claude desktop") == note)
  #expect(vault.note(named: "Where to Look")?.facts[0].links.first?.path == "/settings/usage")
}

@Test func searchFindsTheRightFact() {
  func first(_ question: String, app: String? = nil) -> String? {
    vault.search(question, app: app).first?.fact.name
  }
  #expect(first("where is the prompt box") == "Prompt box")
  #expect(first("where do I type my message", app: "Claude") == "Prompt box")
  #expect(first("how much usage do I have left in Claude") == "Claude usage")
  // As the microphone hears it.
  #expect(first("how much usage do i have left in clod") == "Claude usage")
  #expect(first("check my grades") == "Grades")
  #expect(first("how do I start a new chat") == "New chat")
  #expect(vault.search("zebra quantum").isEmpty)
  let brief = vault.brief(for: "write a prompt", app: "Claude")
  #expect(brief.contains("bottom center"))
  #expect(brief.count < 1800)
}

@Test func searchStaysFast() {
  let many = (0..<120).map { n in
    ("Apps/App\(n).md", (0..<40).map { "- **Thing \(n) \($0)** · top left · alpha beta \($0)" }
      .joined(separator: "\n"))
  }
  let big = Vault(files: many + [("Projects.md", projects)])
  let start = Date()
  for _ in 0..<10 { _ = big.search("where is my off wilow project") }
  #expect(Date().timeIntervalSince(start) < 2)
  #expect(big.search("where is my off wilow project").first?.fact.section == "Off Willow")
}

@Test func projectsByName() {
  #expect(vault.allProjects.map(\.name) == ["Off Willow", "Slow Glow Lane", "Vostok"])
  for said in ["off willow", "Off Willow project", "my off-willow", "offwillow", "of willow", "garden app"] {
    #expect(vault.project(said)?.name == "Off Willow", "\(said)")
  }
  #expect(vault.project("vostik")?.name == "Vostok")
  #expect(vault.project("slow glow")?.name == "Slow Glow Lane")
  #expect(vault.project("the project") == nil)
  #expect(vault.project("banana stand") == nil)
  let off = vault.project("off willow")
  #expect(off?.folder?.path == "/Users/x/Documents/Projects/Off Willow")
  #expect(off?.github?.host == "github.com")
  #expect(off?.about == "An iPhone wake-up routine app")
}

@Test func placesInWords() {
  #expect(Vault.zone(x: 0.6, y: 0.93) == "bottom center")
  #expect(Vault.zone(x: 0.02, y: 0.03) == "top left")
  #expect(Vault.zone(x: 0.5, y: 0.5) == "middle")
  let point = Vault.point("bottom center")
  #expect(point?.x == 0.5 && point?.y == 0.92)
  #expect(Vault.point("somewhere") == nil)
  let bundle = "com.anthropic.claudefordesktop"
  #expect(vault.place(of: "the prompt", in: bundle)?.name == "Prompt box")
  #expect(vault.place(of: "chat box", in: bundle)?.name == "Prompt box")
  #expect(vault.place(of: "sidebar", in: "com.example") == nil)
}

@Test func swoopOnlyChangesItsOwnLines() throws {
  let date = try #require(ISO8601DateFormatter().date(from: "2026-12-24T18:00:00Z"))
  let section = Vault.places
  // The person wrote where the prompt box is, so it stays.
  #expect(Vault.keep("Prompt box", detail: "top left", section: section, in: claude, at: date) == nil)
  #expect(Vault.keep("chat box", detail: "top left", section: section, in: claude, at: date) == nil)
  let moved = try #require(
    Vault.keep("Sidebar button", detail: "top right", section: section, in: claude, at: date))
  #expect(moved.contains("- **Sidebar button** · top right · seen 2026-12-24"))
  #expect(!moved.contains("top left · seen"))
  // The same place again changes nothing, so the note isn't rewritten for a date.
  #expect(Vault.keep("Sidebar button", detail: "top right", section: section, in: moved, at: date) == nil)
  let added = try #require(
    Vault.keep("Search", detail: "top center", section: section, in: claude, at: date))
  let lines = added.components(separatedBy: "\n")
  let spot = try #require(lines.firstIndex { $0.contains("**Search**") })
  #expect(lines[spot - 1].contains("Sidebar button") && lines[spot + 1].isEmpty)
  #expect(added.contains("## Shortcuts") && added.contains("Command N"))
  #expect(Vault.keep("My password", detail: "top", section: section, in: claude, at: date) == nil)
  let fresh = try #require(Vault.keep("Search", detail: "top", section: section, in: "# New", at: date))
  #expect(Vault.parse(fresh, path: "New.md").facts.first?.section == section)
}

private let words = """
  # Words

  - **Claude** · also: clod, claw
  - **Off Willow** · also: of willow
  """
private let whole = Vault(files: [
  ("Apps/Claude.md", claude), ("Projects.md", projects), ("Where to Look.md", look),
  ("Words.md", words),
])

@Test func insightsComeFromMemory() {
  let bundle = "com.anthropic.claudefordesktop"
  func parse(_ text: String, front: String? = nil) -> Insight? {
    Insight.parse(text, in: whole, front: front)
  }
  #expect(parse("Am I in Claude right now?") == .inside("claude"))
  #expect(parse("am I currently in the Claude app") == .inside("claude"))
  #expect(parse("What app am I in?") == .front)
  #expect(parse("What can you do?") == .abilities)
  #expect(parse("Open your memory.") == .memory)
  #expect(parse("Where is my off-willow project?") == .project("Off Willow", .place))
  #expect(parse("where's Vostok") == .project("Vostok", .place))
  #expect(parse("where is my of willow project") == .project("Off Willow", .place))
  #expect(parse("Open my Off Willow project.") == .project("Off Willow", .folder))
  #expect(parse("open the off willow github") == .project("Off Willow", .github))
  #expect(parse("pull up my slow glow lane folder") == .project("Slow Glow Lane", .folder))
  #expect(parse("what is vostok") == .project("Vostok", .about))
  #expect(parse("what are my projects") == .projects)
  #expect(parse("Where's the prompt box?", front: bundle) == .place("prompt box", app: nil))
  #expect(parse("where is the prompt box in Claude", front: "com.apple.finder")
    == .place("prompt box", app: "Claude"))
  // Everything else keeps its usual meaning.
  for said in [
    "open Claude", "open Off Willow", "what is the capital of France", "where is Paris",
    "write a prompt that says where is my project", "what is this", "open Chrome",
    "where is the library on campus",
  ] {
    #expect(parse(said, front: bundle) == nil, "\(said)")
  }
}

@Test func misheardNamesAreFixedInCommands() {
  #expect(whole.fix("open clod and ask it") == "open Claude and ask it")
  #expect(whole.fix("No, I meant claw.") == "No, I meant Claude.")
  #expect(whole.fix("open of willow") == "open Off Willow")
  #expect(whole.fix("clods of earth") == "clods of earth")
  #expect(whole.names.contains("Claude") && whole.names.contains("Vostok"))
}

@Test func theStarterNotesReadWell() throws {
  // The notes that ship with Swoop, read from the source folder when it is there.
  let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().appendingPathComponent("Resources/Memory")
  guard let all = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) else { return }
  var files = [(String, String)]()
  for case let url as URL in all where url.pathExtension == "md" {
    files.append((url.lastPathComponent, try String(contentsOf: url, encoding: .utf8)))
  }
  guard !files.isEmpty else { return }
  let vault = Vault(files: files)
  #expect(files.count >= 13)
  // The example in Projects is not a project.
  #expect(vault.allProjects.isEmpty, "\(vault.allProjects.map(\.name))")
  #expect(vault.note(named: "Claude")?.bundle == "com.anthropic.claudefordesktop")
  #expect(vault.fix("open clod") == "open Claude")
  #expect(vault.search("where is the prompt box in Claude").first?.fact.name == "Prompt box")
}
