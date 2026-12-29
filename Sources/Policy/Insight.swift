import Foundation

/// Questions and requests Swoop answers from its own memory, without a model.
/// A page of Swoop's own window.
public enum Hub: String, CaseIterable, Sendable {
  case now, home, awake, chats, computers, shared, history, words, shortcuts, settings
  public var title: String { self == .awake ? "Keep Awake" : self == .chats ? "Claude & ChatGPT" : rawValue.capitalized }
  /// Only a clear mention of Swoop counts. “Open settings” is about the Mac.
  public static func parse(_ text: String) -> Hub? {
    let ask = #"^(?:(?:open|go to|show|pull up|bring up|launch|start|see|take me to|let me see|i want to see|check)(?: me)?(?: up)? )?"#
    let own = #"(?:your(?: own)?|swoop s|swoops|swoop|the swoop|my swoop|swoop s own)"#
    let end = #"(?: (?:page|window|tab|section|screen|app))?(?: please| now)?$"#
    func says(_ words: String, mine: Bool = false) -> Bool {
      let who = mine ? "(?:" + own + "|my|my dictation|the dictation)" : own
      return text.range(of: ask + who + " (?:" + words + ")" + end, options: .regularExpression) != nil
        || text.range(of: ask + "(?:the |my )?(?:" + words + ") (?:for|of|in|from) (?:swoop|yourself)" + end, options: .regularExpression) != nil
    }
    if says("settings?|preferences|options|controls") { return .settings }
    if says("keep awake|awake|sleep settings") { return .awake }
    if says("now|activity|tasks|to do list|queue|running tasks") || text.range(of: ask + "what (?:you|swoop)(?: re| is| s| are)? (?:doing|watching|working on)" + end, options: .regularExpression) != nil { return .now }
    if says("(?:claude|codex|chatgpt|claude (?:and|&) chatgpt)(?: chats| usage| limits)?|chats")
      || text.range(of: ask + "(?:my |the )?(?:claude|codex|chatgpt)(?: s)?(?: plan)? (?:usage|limits?)" + end, options: .regularExpression) != nil
    { return .chats }
    if says("computers|other computers|computers (?:page|list)|pcs?") { return .computers }
    if says("shared|shared (?:posts|links|things)|saved posts|share list|posts i shared") { return .shared }
    if says("history|dictations|transcripts") || text.range(of: ask + "my (?:dictation|dictations|dictated)(?: history)?" + end, options: .regularExpression) != nil { return .history }
    if says("stats?|statistics|analytics|dashboard|numbers|streak|usage", mine: true) { return .home }
    if says("words|dictionary|vocabulary|word list|words to remember", mine: true) { return .words }
    if says("shortcuts|keys|keyboard shortcuts") { return .shortcuts }
    if text.range(of: #"^(?:open|show|launch|start|go to|bring up|pull up)(?: me)?(?: up)? (?:the )?(?:swoop(?: app| window| home)?|your ?self|your (?:own )?(?:app|window|home))(?: please| now)?$"#, options: .regularExpression) != nil {
      return .home
    }
    return nil
  }
}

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
  /// “Open Swoop”, “open your settings”, “show my stats”: Swoop's own window.
  case hub(Hub)
  /// “Find that reel about glass cards”: a note about something they shared.
  case saved(SavedSearch.Ask)
  /// “Turn off quick actions”: one of Swoop's own switches.
  case own(OwnSetting, on: Bool)
  /// “Learn what this looks like”: keep a picture of the window and where its buttons are.
  case study(app: String?)
  /// “Show me what Messages looks like.”
  case picture(app: String?)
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
    // “Swoop settings” begins with the name, so look before that is taken off too.
    if let page = Hub.parse(text) ?? Hub.parse(Rules.normal(raw)) { return .hub(page) }
    if let (setting, on) = OwnSetting.parse(text) { return .own(setting, on: on) }
    // “Show me” is taken off above, and it says that they want to see it.
    if let ask = SavedSearch.parse(text) ?? SavedSearch.parse(Rules.normal(raw)) { return .saved(ask) }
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
    if let found = match(
      #"(?:learn|remember|memorize)(?: what| how)? (this|here|it)(?: (?:app|screen|window|page|site|website|interface|layout)(?: looks?(?: like)?)?| looks?(?: like)?)(?: for later| for your memory)?|(?:take|save|keep) a (?:picture|photo|screenshot) of (this)(?: (?:app|screen|window|page|site))? for (?:your|the) memory|(?:learn|remember|memorize|study) (?:what|how) (?:the |my )?(.+?)(?: (?:app|interface|screen|window))? looks?(?: like)?|(?:learn|memorize|study) (?:the |my )?(.+?) (?:interface|layout|screen)"#,
      text)
    {
      let app = found[3].isEmpty ? found[4] : found[3]
      if app.isEmpty { return .study(app: nil) }
      if ["this", "it", "this app", "this page"].contains(app) { return .study(app: nil) }
      return .study(app: app)
    }
    if match(
      #"(?:(?:show|open|pull up|see)(?: me)? )?(?:all )?(?:of )?(?:your|swoop s) (?:pictures|photos|picture memory|photo memory|visual memory)(?: of (?:my |the )?(?:apps|sites|interfaces))?"#, text)
      != nil
    {
      return .picture(app: nil)
    }
    if let found = match(
      #"(?:show me |what do you think )?what (?:the |my )?(.+?)(?: (?:app|interface|screen))? looks like(?: to you)?|(?:show|open)(?: me)? (?:your|the) (?:picture|photo|map) of (?:the |my )?(.+?)(?: (?:app|interface|screen))?"#,
      text)
    {
      let app = found[1].isEmpty ? found[2] : found[1]
      // Only names it has a picture for. “What a heat pump looks like” is a question.
      if let note = vault.note(named: app), vault.pictured(note) { return .picture(app: note.name) }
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
  public func fix(_ text: String) -> String { Self.replace(corrections, in: text) }
  public static func replace(_ corrections: [(wrong: String, right: String)], in text: String) -> String {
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
  /// The names in the Words note, which the person put there or fixed themselves.
  public var words: [String] {
    var names = [String]()
    for name in note(named: "Words")?.facts.map(\.name) ?? [] where name.count > 2 && !names.contains(name) { names.append(name) }
    return Array(names.prefix(80))
  }
  /// What the speech model should expect to hear. Everything in the Words note, and other names
  /// that can't be taken for ordinary words, since expecting “Notes” would put it everywhere.
  public func expected(apps: [String] = [], isWord: (String) -> Bool) -> [String] {
    let known = Set(words.map { $0.lowercased() })
    let rest = names.filter { name in
      !words.contains(name) && name.count > 4 && name.split(separator: " ").contains { !isWord($0.lowercased()) }
    }
    // An app counts by itself only when each of its words is one nobody says otherwise.
    let own = apps.filter { name in
      let parts = name.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
      return (5...24).contains(name.count) && (1...2).contains(parts.count) && !known.contains(name.lowercased()) && !rest.contains(name)
        && parts.allSatisfy { $0.count > 3 && $0.allSatisfy(\.isLetter) && !isWord($0.lowercased()) }
    }
    return Array((words + rest + own).prefix(100))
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
