import AppKit
import Policy

/// Swoop's memory folder. The notes are plain Markdown, so Obsidian or any editor can change
/// them, and a changed note is read again before the next request.
@MainActor
final class Mind {
  private(set) var folder: URL
  private(set) var vault = Vault(notes: [])
  private var files = [String: (date: Date, text: String)]()
  private let learned: URL
  /// Where the person ticks what Swoop may do.
  var controls: URL { learned.deletingLastPathComponent().appendingPathComponent(Controls.name + ".md") }
  private var checked = 0.0
  private let preferences: UserDefaults

  init(_ preferences: UserDefaults, learned: URL) {
    self.learned = learned
    self.preferences = preferences
    let beside = learned.deletingLastPathComponent().appendingPathComponent("Swoop Memory")
    if let path = preferences.string(forKey: "memoryFolder") {
      folder = URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
    } else if FileManager.default.fileExists(atPath: beside.path) {
      folder = beside
    } else {
      folder = Worker.root.appendingPathComponent("Memory", isDirectory: true)
    }
    if preferences === UserDefaults.standard { create() }
    refresh(force: true)
  }
  /// Start with the general notes that come with Swoop. Existing notes are never replaced.
  private func create() {
    let fm = FileManager.default
    guard !fm.fileExists(atPath: folder.path),
      let starter = Bundle.main.resourceURL?.appendingPathComponent("Memory"),
      fm.fileExists(atPath: starter.path)
    else { return }
    try? fm.createDirectory(
      at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? fm.copyItem(at: starter, to: folder)
  }

  /// Read notes that changed. Checking takes about a millisecond.
  func refresh(force: Bool = false) {
    let now = ProcessInfo.processInfo.systemUptime
    guard force || now - checked > 0.5 else { return }
    checked = now
    var seen = Set<String>()
    var changed = false
    func read(_ url: URL, as path: String) {
      guard seen.count < 300,
        let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
        let date = values.contentModificationDate, (values.fileSize ?? 0) < 400_000
      else { return }
      seen.insert(path)
      guard files[path]?.date != date, let text = try? String(contentsOf: url, encoding: .utf8)
      else { return }
      files[path] = (date, text)
      changed = true
    }
    if let all = FileManager.default.enumerator(
      at: folder, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
      options: [.skipsHiddenFiles])
    {
      for case let url as URL in all where url.pathExtension == "md" {
        read(url, as: String(url.path.dropFirst(folder.path.count + 1)))
      }
    }
    read(learned, as: "Swoop Learned.md")
    for path in files.keys where !seen.contains(path) {
      files[path] = nil
      changed = true
    }
    if changed || force {
      vault = Vault(files: files.sorted { $0.key < $1.key }.map { ($0.key, $0.value.text) })
      Album.fill(from: vault)
    }
  }

  /// Spoken words with the person's own names spelled their way.
  func spelled(_ text: String) -> String {
    let text = SplitNames.mend(text, names: vault.words, commanding: true)
    return Polish.nearby(vault.fix(text), names: vault.words, isWord: Polisher.isWord)
  }
  /// The same without the slow part, for words that are still coming in.
  func shown(_ text: String) -> String {
    text.isEmpty ? text : vault.fix(SplitNames.mend(text, names: vault.words, commanding: true))
  }
  /// What the apps on this Mac are called. Set whenever Swoop looks them up.
  var apps = [String]()
  private var expecting: (from: [String], names: [String])?
  /// Names for the speech model to expect.
  var expected: [String] {
    let from = vault.words + vault.names + apps
    if let expecting, expecting.from == from { return expecting.names }
    let names = vault.expected(apps: apps, isWord: Polisher.isWord)
    expecting = (from, names)
    return names
  }
  func text(of path: String) -> String? { files[path]?.text }
  func write(_ path: String, _ text: String) {
    let url = folder.appendingPathComponent(path)
    try? FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    guard (try? text.write(to: url, atomically: true, encoding: .utf8)) != nil else { return }
    refresh(force: true)
  }
  /// Note where a control is, in words. A line the user wrote always stays.
  func place(_ name: String, at point: (x: Double, y: Double), bundle: String, app: String) {
    guard (0...1).contains(point.x), (0...1).contains(point.y), Lessons.savable(name) else { return }
    let note = vault.note(bundle: bundle)
    let path = "Apps/" + (note?.name ?? app).replacingOccurrences(of: "/", with: "-") + ".md"
    let text =
      files[path]?.text
      ?? "---\napp: \(app)\nbundle: \(bundle)\ntags: [swoop, swoop-memory]\n---\n# \(app)\n\n[[About Swoop]]\n"
    let title = name.prefix(1).uppercased() + name.dropFirst()
    // “New chat” under Shortcuts or anywhere else in the note is a different fact.
    guard
      let changed = Vault.keep(
        title, detail: Vault.zone(x: point.x, y: point.y), section: Vault.places, in: text,
        at: Date())
    else { return }
    write(path, changed)
  }
  /// Save a fact the user stated. Returns what was saved.
  func remember(_ text: String, in name: String) throws -> String {
    guard Lessons.savable(text), text.count <= 300 else {
      throw Problem("I don’t save passwords, codes or long numbers.")
    }
    let note = vault.note(named: name) ?? vault.note(named: "About Swoop")
    let title = note?.name ?? "About Swoop"
    let path = (note.map { $0.folder.isEmpty ? "" : $0.folder + "/" } ?? "") + title + ".md"
    var body = files[path]?.text ?? "# " + title + "\n"
    guard !body.contains(text) else { return text }
    while body.hasSuffix("\n") { body.removeLast() }
    let section = "## Things you told me"
    body += body.contains(section) ? "\n- " + text + "\n" : "\n\n" + section + "\n\n- " + text + "\n"
    write(path, body)
    guard files[path]?.text.contains(text) == true else {
      throw Problem("Couldn’t save to “" + title + "”.")
    }
    return text
  }

  /// Use another folder. An empty choice gets the starter notes in a new “Swoop Memory” folder.
  func choose() {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.canCreateDirectories = true
    panel.directoryURL = folder
    panel.prompt = "Use This Folder"
    panel.message = "Choose the folder Swoop reads and writes its memory in, such as one in your Obsidian vault."
    NSApp.activate(ignoringOtherApps: true)
    guard panel.runModal() == .OK, var url = panel.url else { return }
    let notes = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
    if !notes.contains("About Swoop.md") { url.appendPathComponent("Swoop Memory", isDirectory: true) }
    folder = url
    preferences.set(url.path, forKey: "memoryFolder")
    files = [:]
    create()
    refresh(force: true)
  }
  func open(_ file: URL? = nil) {
    let about = folder.appendingPathComponent("About Swoop.md")
    Self.show(file ?? (FileManager.default.fileExists(atPath: about.path) ? about : folder))
  }
  /// Open a note in Obsidian when it is part of a vault, or in the default editor.
  static func show(_ url: URL) {
    #if LAB
      // The notes of a test aren't in anybody's vault.
      if Lab.isOn { return Lab.sent.append("  opens the note " + url.lastPathComponent) }
    #endif
    var link = URLComponents(string: "obsidian://open")!
    link.queryItems = [URLQueryItem(name: "path", value: url.path)]
    var folder = url.deletingLastPathComponent()
    while url.pathExtension == "md", folder.path != "/" {
      if FileManager.default.fileExists(atPath: folder.appendingPathComponent(".obsidian").path),
        let link = link.url, NSWorkspace.shared.urlForApplication(toOpen: link) != nil
      {
        NSWorkspace.shared.open(link)
        return
      }
      folder.deleteLastPathComponent()
    }
    NSWorkspace.shared.open(url)
  }
}

@MainActor
extension Session {
  /// Answer or act from memory alone.
  func recall(_ insight: Insight, current: Target?) throws -> Proposal? {
    if visit != nil, let why = Visitor.refuses(.insight(insight)) { throw Problem(why) }
    let vault = mind.vault
    func say(_ text: String) -> Proposal? {
      answered = true
      result = text
      return nil
    }
    func path(_ url: URL) -> String {
      url.path.replacingOccurrences(of: NSHomeDirectory() + "/", with: "").split(separator: "/")
        .joined(separator: " › ")
    }
    switch insight {
    case .front:
      return say(current.map { "You’re in " + $0.name + "." } ?? "I can’t tell which app is in front.")
    case .inside(let name):
      guard let current else { return say("I can’t tell which app is in front.") }
      let named = vault.note(named: name)
      let same =
        named?.bundle == current.bundle || Rules.normal(name) == Rules.normal(current.name)
        || current.bundle == "com.google.Chrome" && ["chrome", "google chrome"].contains(Rules.normal(name))
      let title = named?.name ?? name.capitalized
      if same {
        let box = vault.place(of: "prompt box", in: current.bundle)
        return say(
          "Yes, you’re in " + title + "."
            + (box.map { " The prompt box is at the " + Self.spot($0) + "." } ?? ""))
      }
      return say("No, you’re in " + current.name + ". Say “open " + title + "” to switch.")
    case .abilities:
      let fact = vault.note(named: "About Swoop")?.facts.first { $0.name == "What Swoop can do" }
      return say(
        fact.map { $0.parts.dropFirst().first ?? $0.text }
          ?? "I open apps, sites and projects, click, type while you talk, and look things up.")
    case .place(let thing, let app):
      let note = app.flatMap { vault.note(named: $0) } ?? current.flatMap { vault.note(bundle: $0.bundle) }
      guard let note, let bundle = note.bundle, let fact = vault.place(of: thing, in: bundle) else {
        throw Problem("I don’t have a place for that yet.", gap: true)
      }
      answered = true
      result = "The " + fact.name.prefix(1).lowercased() + fact.name.dropFirst() + " is at the "
        + Self.spot(fact) + " of " + note.name + "."
      if let current, current.bundle == bundle, let (item, _) = remembered(thing, current: current) {
        Desktop.highlight(item.rect)
      } else if let current, current.bundle != bundle {
        result += " You’re in " + current.name + " right now."
      }
      return nil
    case .projects:
      let names = vault.allProjects.map(\.name)
      return say(names.isEmpty ? "The Projects note is empty." : names.joined(separator: ", ") + ".")
    case .memory:
      onYield?()
      mind.open()
      return say("Opened my memory. Change any line and I’ll use it right away.")
    case .hub(let page):
      onYield?()
      onHub?(page)
      return say(page == .home ? "Opened Swoop." : "Opened Swoop’s " + page.rawValue + ".")
    case .saved(let ask):
      if ask.opens { onYield?() }
      return say(onSaved?(ask) ?? "I can’t look at what you shared here.")
    case .own(let setting, let on): return say(onSetting?(setting, on) ?? "I can’t change that here.")
    case .study: return nil
    case .picture(let app):
      onYield?()
      let note = app.flatMap { vault.note(named: $0) }
      let path = note.map { ($0.folder.isEmpty ? "" : $0.folder + "/") + $0.name + ".md" } ?? "Pictures.md"
      guard mind.text(of: path) != nil else {
        throw Problem("I have no pictures yet. Open an app and say “learn this screen”.")
      }
      mind.open(mind.folder.appendingPathComponent(path))
      return say("Opened " + (note.map { "my picture of " + $0.name } ?? "my pictures") + ".")
    case .project(let name, let want):
      guard let project = vault.project(name) else {
        throw Problem("I don’t have that project in my memory.", gap: true)
      }
      lastProject = project.name
      switch want {
      case .about: return say(project.about.isEmpty ? project.name + "." : project.about + ".")
      case .place:
        var text = project.folder.map { project.name + " is in " + path($0) + "." }
          ?? project.name + " has no folder in my memory."
        if project.github != nil { text += " It’s on GitHub too." }
        return say(text + " Say “open it” and I’ll open the folder.")
      case .github, .website:
        guard let url = want == .github ? project.github : project.site else {
          throw Problem("I don’t have that link for " + project.name + ".", gap: true)
        }
        return try visit(url, in: current?.bundle)
      case .folder, .note:
        guard let url = want == .note ? project.note : project.folder else {
          throw Problem("I don’t have that for " + project.name + ".", gap: true)
        }
        return Proposal(
          action: .reveal(url), state: nil,
          title: want == .note ? "Open the " + project.name + " note" : "Open " + project.name,
          quick: quick, details: url.path)
      }
    }
  }
  private static func spot(_ fact: Vault.Fact) -> String {
    let part = fact.parts.dropFirst().first ?? "usual place"
    return part.replacingOccurrences(of: "bottom center", with: "bottom, in the middle")
  }
}
