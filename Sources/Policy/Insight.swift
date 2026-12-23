import Foundation

/// Questions and requests Swoop answers from its own memory, without a model.
public enum Insight: Equatable, Sendable {
  /// “What app am I in?”
  case front
  /// “Am I in Claude?”
  case inside(String)
  case abilities
  /// “Where’s the prompt box?”, in the app in front or a named one.
  case place(String, app: String?)
  case project(String, Want)
  case projects
  /// “Open your memory.”
  case memory
  public enum Want: String, Equatable, Sendable, CaseIterable {
    case folder, github, website, note, about, place
  }

  private static func match(_ pattern: String, _ text: String) -> [String]? {
    guard let regex = try? NSRegularExpression(pattern: "^(?:" + pattern + ")$"),
      let found = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
    else { return nil }
    return (0..<found.numberOfRanges).map {
      Range(found.range(at: $0), in: text).map { String(text[$0]) } ?? ""
    }
  }
  private static let polite =
    #"(?:(?:hey )?swoop |please |can you |could you |so |okay |ok |um |tell me |show me |do you know )*"#

  /// `front` is the bundle of the app in front.
  public static func parse(_ raw: String, in vault: Vault, front: String?) -> Insight? {
    // “I'm” and “where's” lose their apostrophe here.
    let text = Rules.normal(raw).replacingOccurrences(
      of: "^" + polite, with: "", options: .regularExpression)
    guard !text.isEmpty, text.count <= 120 else { return nil }
    if match(
      #"(?:what|which) (?:app|window|program) (?:am i|is this|i m|is open|is in front)(?: in| on| using)?(?: right now| now)?|where am i(?: right now| now)?"#,
      text) != nil
    {
      return .front
    }
    if let found = match(
      #"(?:am i|are we)(?: currently| already)? (?:in|on|inside|using)(?: my| the)? (.+?)(?: app)?(?: right now| now| currently)?"#,
      text)
    {
      return .inside(found[1])
    }
    if match(
      #"what can (?:you|swoop|i) do(?: for me| with you| here)?|what are you(?: able to do)?|who are you|help|what do you do|how do (?:you|i use you) work|how do i use (?:you|swoop)|what are your (?:abilities|commands)"#,
      text) != nil
    {
      return .abilities
    }
    if match(
      #"(?:open|go to|edit|pull up|bring up|show)(?: me)? (?:your|swoop s|swoops|swoop) (?:memory|memories|notes|brain)(?: in obsidian| folder)?"#,
      text) != nil
    {
      return .memory
    }
    if match(
      #"(?:what (?:are|r)|list|show|what s in)(?: all)?(?: of)?(?: my)? projects(?: do i have| are there)?|(?:what|which) projects do i have|where are (?:all )?(?:of )?my projects"#,
      text) != nil
    {
      return .projects
    }
    if let found = match(
      #"(?:what is|what s|tell me about|about|what about) (?:my |the )?(.+?)(?: project)?"#, text),
      let project = vault.project(found[1]), names(project, found[1])
    {
      return .project(project.name, .about)
    }
    if let found = match(
      #"(?:where is|where s|where are|where re|find|locate|where did i put|where do i keep|where can i find|where) (?:my |the |our )?(.+?)(?: is| are| at| located| saved| kept)?(?: right now| now)?"#,
      text)
    {
      var thing = found[1]
      var app: String?
      if let cut = Router.split(thing) {
        if let note = vault.note(named: cut.app), note.bundle != nil {
          thing = cut.thing
          app = note.name
        }
      }
      let bundle = app.flatMap { vault.note(named: $0)?.bundle } ?? front
      if let bundle, vault.place(of: thing, in: bundle) != nil { return .place(thing, app: app) }
      if let project = vault.project(thing), names(project, thing) {
        return .project(project.name, .place)
      }
      return nil
    }
    if let found = match(
      #"(?:open|go to|show|pull up|bring up|launch|take me to|switch to|find)(?: me)? (.+)"#, text),
      let (project, want) = wanted(found[1], in: vault)
    {
      return .project(project, want)
    }
    return nil
  }

  /// “my Off Willow GitHub” or “the Vostok project folder”.
  public static func wanted(_ raw: String, in vault: Vault) -> (String, Want)? {
    let words = Rules.normal(raw).split(separator: " ").map(String.init)
    let set = Set(words)
    var want: Want?
    if !set.isDisjoint(with: ["github", "repo", "repository"]) {
      want = .github
    } else if !set.isDisjoint(with: ["website", "site", "webpage"]) {
      want = .website
    } else if !set.isDisjoint(with: ["note", "notes", "workspace"]) {
      want = .note
    } else if !set.isDisjoint(with: ["project", "folder", "files", "code"]) {
      want = .folder
    }
    // A bare name could be an app, so apps get the first look.
    guard let want, let project = vault.project(raw) else { return nil }
    if want == .website, project.site == nil, project.folder != nil {
      return (project.name, .folder)
    }
    return (project.name, want)
  }
  /// The request says the project's name, not just one of its words.
  private static func names(_ project: Vault.Project, _ said: String) -> Bool {
    let words = Set(Vault.tokens(said))
    let whole = Rules.normal(said).split(separator: " ")
      .filter { !["project", "folder", "my", "the", "app"].contains($0) }.joined()
    return ([project.name] + project.also).contains { name in
      let own = Vault.tokens(name)
      let joined = Rules.normal(name).replacingOccurrences(of: " ", with: "")
      return !own.isEmpty
        && (own.allSatisfy(words.contains) || Vault.near(joined, whole)
          || Vault.sound(joined) == Vault.sound(whole))
    }
  }
}

extension Vault {
  /// Words that get misheard and what they should be, from the Words note.
  public var corrections: [(wrong: String, right: String)] {
    guard let note = note(named: "Words") else { return [] }
    return note.facts.flatMap { fact in
      fact.name.isEmpty ? [] : fact.also.map { (wrong: $0, right: fact.name) }
    }.filter { $0.wrong.count > 2 && $0.wrong.count < 40 }
  }
  /// Apply the Words note to a spoken command. Dictated text never passes through here.
  public func fix(_ text: String) -> String {
    var text = text
    for (wrong, right) in corrections.sorted(by: { $0.wrong.count > $1.wrong.count }) {
      let pattern =
        #"(?i)(?<![\p{L}\p{N}])"# + NSRegularExpression.escapedPattern(for: wrong)
        + #"(?![\p{L}\p{N}])"#
      text = text.replacingOccurrences(
        of: pattern, with: NSRegularExpression.escapedTemplate(for: right),
        options: .regularExpression)
    }
    return text
  }
  /// Names worth listening for: projects, apps and the Words note.
  public var names: [String] {
    var names = [String]()
    for name in (note(named: "Words")?.facts.map(\.name) ?? []) + allProjects.map(\.name)
      + notes.filter({ $0.bundle != nil }).map(\.name)
    where name.count > 3 && !names.contains(name) {
      names.append(name)
    }
    return Array(names.prefix(60))
  }
}
