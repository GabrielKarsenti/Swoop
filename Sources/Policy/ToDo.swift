import Foundation

/// A to-do for Planner. Planner shows the notes in one folder of the vault, so writing a note adds it
/// without opening anything.
public struct ToDo: Equatable, Sendable {
  /// Empty when it is named after its file.
  public var title = ""
  /// “this” for what is open in front, a path, a web address or a file's name.
  public var file: String?
  /// A class, a project or one of Planner's own sections. Nil is Other.
  public var section: String?
  public var day = "", time = "", due = ""
  public var minutes: Int?
  public init(_ title: String = "", file: String? = nil, section: String? = nil, minutes: Int? = nil) { (self.title, self.file, self.section, self.minutes) = (title, file, section, minutes) }

  /// “Call the dentist | day 2026-12-30 | minutes 10” or “| file this”.
  public init?(line: String) {
    let parts = line.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    title = parts[0].replacingOccurrences(of: #"^TEXT\b:?\s*"#, with: "", options: .regularExpression).split(separator: " ").joined(separator: " ")
    for part in parts.dropFirst() where !part.isEmpty {
      let words = part.split(separator: " ", maxSplits: 1).map(String.init)
      let value = words.count > 1 ? words[1].trimmingCharacters(in: CharacterSet(charactersIn: " \"“”")) : ""
      guard !value.isEmpty else { return nil }
      switch words[0].lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ":")) {
      case "file": file = value
      case "in": section = value
      case "day": guard Self.isDay(value) else { return nil }; day = value
      case "due": guard Self.isDay(value) else { return nil }; due = value
      case "time": guard value.range(of: #"^([01]\d|2[0-3]):[0-5]\d$"#, options: .regularExpression) != nil else { return nil }; time = value
      case "minutes": guard let n = Int(value), (5...1440).contains(n) else { return nil }; minutes = n
      default: return nil
      }
    }
    guard title.count <= 300, !title.isEmpty || file != nil, time.isEmpty || !day.isEmpty else { return nil }
  }
  static func isDay(_ text: String) -> Bool {
    let parts = text.split(separator: "-").compactMap { Int($0) }
    guard text.range(of: #"^\d{4}-\d\d-\d\d$"#, options: .regularExpression) != nil, parts.count == 3 else { return false }
    return DateComponents(calendar: Calendar(identifier: .gregorian), year: parts[0], month: parts[1], day: parts[2]).isValidDate
  }

  /// What a to-do about a file is called when nobody said.
  public static func title(for file: URL) -> String {
    let name = file.isFileURL ? file.deletingPathExtension().lastPathComponent : (file.host ?? "") + (file.path.count > 1 ? file.path : "")
    return "Read the " + name + (file.pathExtension.lowercased() == "pdf" && file.isFileURL ? " PDF" : "")
  }
  /// The link in the note, which Planner and Obsidian both open.
  public static func link(to file: URL) -> String {
    let name = (file.isFileURL ? file.lastPathComponent : file.absoluteString).replacingOccurrences(of: "[", with: "(").replacingOccurrences(of: "]", with: ")")
    // A bracket in the address would end the link early.
    return "[" + name + "](" + file.absoluteString.replacingOccurrences(of: "(", with: "%28").replacingOccurrences(of: ")", with: "%29") + ")"
  }
}

/// Planner's folder of to-dos.
public struct ToDoList: Sendable {
  public enum Outcome: Equatable, Sendable {
    case added(String)
    /// It was on the list already. True when it got the link it was missing.
    case there(String, linked: Bool)
  }
  public struct Trouble: LocalizedError {
    public let errorDescription: String?
    init(_ text: String) { errorDescription = text }
  }
  public let vault: URL
  var folder: URL { vault.appendingPathComponent("Open Work/Planner Items", isDirectory: true) }

  /// The vault that `place` is in, if Planner's to-dos are there too.
  public init?(around place: URL) {
    var at = place.standardizedFileURL
    while at.path.count > 1 {
      var isFolder: ObjCBool = false
      if FileManager.default.fileExists(atPath: at.appendingPathComponent("Open Work/Planner Items").path, isDirectory: &isFolder), isFolder.boolValue {
        vault = at
        return
      }
      at.deleteLastPathComponent()
    }
    return nil
  }

  /// Adds it, or finds the open one with the same name. `link` is what its file turned out to be.
  public func add(_ item: ToDo, link: URL? = nil) throws -> Outcome {
    let title = item.title.isEmpty ? link.map(ToDo.title) ?? "" : item.title
    guard !title.isEmpty else { throw Trouble("Give the to-do a name.") }
    let (area, project) = try place(item.section)
    let line = link.map(ToDo.link)
    let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
    let notes = files.filter { $0.pathExtension == "md" && !$0.lastPathComponent.hasPrefix(".") }
    for note in notes {
      guard let text = try? String(contentsOf: note, encoding: .utf8) else { continue }
      let head = Vault.parse(text, path: note.lastPathComponent).header
      let name = Self.bare(head["title"]) ?? note.deletingPathExtension().lastPathComponent
      guard head["type"] == "plan-item", head["status"] != "Done", Self.same(name, title) || Self.same(name, Self.fileName(title)) else { continue }
      guard let line, let link, !text.contains(link.absoluteString), !text.contains(line) else { return .there(name, linked: false) }
      var body = text
      while body.hasSuffix("\n") { body.removeLast() }
      try (body + "\n\n" + line + "\n").write(to: note, atomically: true, encoding: .utf8)
      return .there(name, linked: true)
    }
    let base = Self.fileName(title), taken = Set(notes.map { $0.lastPathComponent.lowercased() })
    var name = base, n = 1
    while taken.contains(name.lowercased() + ".md") { n += 1; name = "\(base) \(n)" }
    func field(_ key: String, _ value: String) -> String { key + ":" + (value.isEmpty ? "" : " " + value) + "\n" }
    var text = "---\n" + field("type", "plan-item")
    if name != title { text += field("title", Self.quoted(title)) }
    text += field("status", "To do") + field("area", area) + field("project", project.isEmpty ? "" : Self.quoted(project)) + field("day", item.day)
      + field("time", item.time.isEmpty ? "" : Self.quoted(item.time)) + field("minutes", item.minutes.map(String.init) ?? "") + field("due", item.due) + field("repeat", "") + "---\n"
    if let line { text += "\n" + line + "\n" }
    try text.write(to: folder.appendingPathComponent(name + ".md"), atomically: true, encoding: .utf8)
    return .added(title)
  }

  /// The area and project Planner sorts a section by.
  func place(_ section: String?) throws -> (area: String, project: String) {
    guard let section, !["other", "personal", "to do", "to do list"].contains(Rules.normal(section)) else { return ("Personal", "") }
    let wanted = Rules.normal(section)
    if ["tutoring", "lifestyle"].contains(wanted) { return (wanted.capitalized, "") }
    if ["internships", "internship", "internship search"].contains(wanted) { return ("Internships", "") }
    func folders(_ path: String) -> [URL] {
      let all = (try? FileManager.default.contentsOfDirectory(at: vault.appendingPathComponent(path), includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? []
      return all.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
    }
    let school = folders("School")
    for course in school + school.flatMap({ folders("School/" + $0.lastPathComponent) }) {
      let name = course.lastPathComponent
      if name.range(of: #"^[A-Z]{2,8} \d+[A-Z]*$"#, options: .regularExpression) != nil, Rules.normal(name) == wanted { return ("Classes", "[[" + name + "]]") }
    }
    for (group, area) in [("Software Projects", "Projects"), ("Engineering Projects", "Projects"), ("New Projects", "Projects"), ("Professional", "Projects"), ("Lifestyle", "Lifestyle")] {
      for project in folders(group) where Rules.normal(project.lastPathComponent) == wanted && project.lastPathComponent != "Chats" {
        let name = project.lastPathComponent
        let hasPage = FileManager.default.fileExists(atPath: project.appendingPathComponent(name + " Workspace.md").path)
        return (area, hasPage ? "[[\(name) Workspace|\(name)]]" : name)
      }
    }
    throw Trouble("Planner has no section called " + section + ". Leave out “in” to put it in Other.")
  }

  /// The same rule Planner has for a note's name.
  static func fileName(_ title: String) -> String {
    let words = title.replacingOccurrences(of: #"[\\/:*?"<>|#^\[\]]"#, with: " ", options: .regularExpression).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    let ends = CharacterSet(charactersIn: " .")
    let short = String(words.trimmingCharacters(in: ends).prefix(90)).trimmingCharacters(in: .whitespaces)
    return short.isEmpty ? "Plan" : short
  }
  private static func same(_ a: String, _ b: String) -> Bool { a.compare(b, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
  private static func quoted(_ text: String) -> String { "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\"" }
  private static func bare(_ value: String?) -> String? {
    guard var value, !value.isEmpty else { return nil }
    if value.count > 1, value.hasPrefix("\""), value.hasSuffix("\"") {
      value = String(value.dropFirst().dropLast()).replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\\\", with: "\\")
    }
    return value
  }
}
