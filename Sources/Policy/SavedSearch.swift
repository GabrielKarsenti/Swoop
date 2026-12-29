import Foundation

/// “Find that reel about glass cards”, “what did I save about local models?”: finds a note about something
/// that was shared, by the words in it.
public enum SavedSearch {
  public struct Ask: Equatable, Sendable {
    /// What it is about. Empty when the newest one is meant.
    public var words: String
    public var place: PostLink.Place?
    /// Opens the best one. A question only gets an answer.
    public var opens: Bool
    /// They said that they saved or shared it. “Find the post about boats” could also be about a website, so when
    /// nothing fits, it goes the usual way.
    public var isSure: Bool
    /// When nothing has all of the words, half of them will do.
    public var isLoose = false
    public init(_ words: String, place: PostLink.Place? = nil, opens: Bool = true, isSure: Bool = true) { (self.words, self.place, self.opens, self.isSure) = (words, place, opens, isSure) }
    /// A few words from Claude or ChatGPT, like “sourdough TikTok” or “the latest reels”.
    public static func topic(_ text: String) -> Ask {
      var words = Rules.normal(text).replacingOccurrences(of: "tik tok", with: "tiktok").replacingOccurrences(of: "you tube", with: "youtube").split(separator: " ").map(String.init)
      let place = sites.first { words.contains(where: $0.1.contains) }
      // Where it is from says little about what it is about. Alone it is what they are looking for.
      let telling = words.filter { !small.contains($0) && !anything.contains($0) }, rest = telling.filter { place?.1.contains($0) != true && !general.contains($0) }
      if !rest.isEmpty { words = words.filter { place?.1.contains($0) != true } } else { words = telling }
      var ask = Ask(words.joined(separator: " "), place: place?.0, opens: false)
      ask.isLoose = true
      return ask
    }
  }
  private static func match(_ pattern: String, _ text: String) -> [String]? {
    guard let regex = try? NSRegularExpression(pattern: "^(?:" + pattern + ")$"), let found = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
    return (0..<found.numberOfRanges).map { Range(found.range(at: $0), in: text).map { String(text[$0]) } ?? "" }
  }
  /// `text` has only small letters and no signs. Nil when it isn't clearly about something shared, since
  /// “open the note about taxes” is about the person's own notes.
  public static func parse(_ text: String) -> Ask? {
    // “Please”, “for me” and when they saved it aren't what it is about.
    let ending = "please|again|now|right now|for me|thanks|thank you|today|yesterday|tonight|earlier|recently|this (?:morning|week|month|year)|last (?:night|week|month|year)|the other day|a while ago|(?:a few|two|three) (?:days|weeks|months) ago"
    let text = text.replacingOccurrences(of: "(?: (?:" + ending + "))+$", with: "", options: .regularExpression)
    // “… and send it to Sam” is more than a search.
    func has(_ pattern: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }
    guard !has(#" (?:and|then|and then) (?!(?:how|why|what|when|where|who|whether|if) )[a-z]+ (?:it|them|that|this|me)\b"#), var ask = found(text) else { return nil }
    // Files, pictures and notes are saved on this Mac too, and pages in a browser. Those go on when nothing fits.
    let isElsewhere = ask.opens && has(#"\b(?:files?|pdfs?|pictures?|photos?|screenshots?|notes?)\b"#) || has(#" (?:on|in) (?:(?:the |my )?(?:google drive|drive|dropbox|safari|chrome|browser|bookmarks|notion|slack|notes|finder|icloud|desktop|downloads|mac))$"#)
    ask.isSure = has(#"\bswoop\b|\b(?:from|off) my (?:phone|iphone|ipad)\b"#) || !isElsewhere && has(#"\b(?:saved?|shared?)\b"#)
    let site = #" (?:on|in) (?:instagram|insta|tik ?tok|you ?tube)$"#
    if ask.isSure {
      // That is where it was from.
      if let end = ask.words.range(of: site, options: .regularExpression) {
        if ask.place == nil { ask.place = place(String(ask.words[end].dropFirst(4))) }
        ask.words.removeSubrange(end)
      }
      return ask
    }
    // “This post” is the one in front of them, and “posts about boats” or “… on Reddit” can be anybody's.
    if has(#"\b(?:this|these) (?:[a-z]+ ){0,2}(?:posts?|reels?|tik ?toks?)\b"#) || has(#"\b(?:posts|reels|tik ?toks)\b"#) && !has(#"\bmy\b"#) { return nil }
    if has(site) || has(#" (?:on|in) (?:reddit|linked ?in|facebook|twitter|x|threads|pinterest|slack|notion|google(?: drive)?|drive|dropbox|safari|chrome|the (?:web|internet))$"#) { return nil }
    return ask
  }
  private static func found(_ text: String) -> Ask? {
    let post = "(?:instagram|insta|tik tok|tiktok|ig)?(?: )?(?:posts?|reels?|tik toks?|tiktoks?)"
    let other = "(?:youtube )?(?:videos?|links?|articles?|pages?|websites?|sites?|repos?|repositories|notes?|things?|stuff|ones?|clips?|pdfs?|files?|pictures?|photos?|screenshots?)"
    let when = "(?: (?:today|yesterday|this (?:morning|week|month)|last (?:night|week|month|year)|the other day|(?:a few|two|three) (?:days|weeks|months) ago))?"
    let by = "(?: (?:that )?i(?: ve| have| had)? (?:just )?(?:saved?|shared?|sent|send|put)(?: (?:to )?(?:you|swoop|it|here|in swoop|into swoop))?(?: from my (?:phone|iphone|ipad))?" + when + ")"
    let from = "(?: (?:from|off) my (?:phone|iphone|ipad))"
    // People save files on this Mac too, so there it takes more than that.
    let gave = "(?: (?:that )?i(?: ve| have| had)? (?:just )?(?:(?:shared?|sent|send)(?: (?:to )?(?:you|swoop|it|here|in swoop|into swoop))?|(?:saved?|put) (?:to |in |into )?(?:you|swoop|here)|(?:saved?|put)(?= from my ))(?: from my (?:phone|iphone|ipad))?)"
    // Not “on”, “with”, “for” and “where”: “the post on my screen” and “the link I sent on Slack” are somewhere else.
    let about = "(?:that (?:talked about|talks about|was about|is about|shows|showed|had|has)|about|called|named|showing)"
    let verb = "(?:find|open|pull up|bring up|get|look for|look up|search for|search|where is|where s|go to|go back to|show|read)(?: me)?"
    let which = "(?:(?:the|that|this|my|a|an|any|some|all|one of|of|those|these) )*"
    if let found = match(verb + " " + which + "(?:(?:last|saved|shared|old) )*(" + post + ")" + by + "?" + from + "? " + about + " (.+?)" + by + "?" + from + "?", text) { return Ask(found[2], place: place(found[1])) }
    if let found = match(verb + " " + which + "(?:saved|shared) (" + other + ")" + from + "? " + about + " (.+?)" + by + "?" + from + "?", text)
      ?? match(verb + " " + which + "(" + other + ")" + by + " " + about + " (.+)", text) ?? match(verb + " " + which + "(" + other + ") " + about + " (.+?)" + by, text)
    {
      return Ask(found[2], place: place(found[1]))
    }
    if let found = match("(?:what|which " + post + "|which " + other + ") (?:did|have|do|had) i (?:have )?(?:saved?|shared?|sent|send)(?: (?:to )?(?:you|swoop))?" + from + "? about (.+)", text)
      ?? match("(?:do|did|have) i (?:have |got )?(?:saved?|shared?|sent)? ?(?:anything|something|any " + post + "|any " + other + "|a " + post + ")(?: saved| shared)" + from + "? about (.+)", text)
      ?? match("(?:did|have) i (?:saved?|shared?|sent|send)(?: you)? (?:anything|something|any " + post + "|any " + other + "|a " + post + ") about (.+)", text)
    {
      return Ask(found[1], opens: false)
    }
    // “What I saved about boats”, “what have I saved”, “do I have a reel about boats?”
    if let found = match("(?:(?:find|show|open|list|get)(?: me)? )?(?:what|everything|anything|all|all the things|the things|stuff|the stuff)" + by + " about (.+)", text)
      ?? match("do i have (?:a |an |any |some )?" + post + " about (.+)", text)
    {
      return Ask(found[1], opens: false)
    }
    if match("what (?:did|have) i (?:just )?(?:saved?|shared?)(?: (?:to |with )?(?:you|swoop))?", text) != nil { return Ask("", opens: false) }
    if let found = match("what (?:was|is|s) that (" + post + ") " + about + " (.+?)" + by + "?", text) { return Ask(found[2], place: place(found[1])) }
    let newest = "(?:the |my )?(?:last|latest|newest|most recent)"
    // “Open the latest post” is about the website in front.
    if let found = match("(?=.*\\b(?:my|saved?|shared?|sent|send|put)\\b)(?:" + verb + "|what is|what s|what was) " + newest + " (?:saved |shared )?(" + post + ")" + by + "?" + from + "?", text)
      ?? match("(?:" + verb + "|what is|what s|what was) " + newest + " (?:saved|shared) (" + other + ")" + from + "?", text) ?? match("(?:" + verb + "|what is|what s|what was) " + newest + " (" + other + ")" + gave, text)
    {
      return Ask("", place: place(found[1]))
    }
    // “That sourdough reel”, “the sourdough post I saved”
    if let found = match(verb + " " + which + "(?:(?:saved|shared|old) )*((?:(?!(?:last|latest|newest|recent|next|previous|new|top|first|other|same|whole) )[a-z0-9]+ ){1,4}?)(" + post + ")(" + by + ")?" + from + "?", text),
      !found[3].isEmpty || found[2].contains("reel") || found[2].contains("tok")
    {
      let topic = found[1].trimmingCharacters(in: .whitespaces)
      if !["instagram", "insta", "tiktok", "tik tok", "youtube", "blog", "video", "facebook"].contains(topic) { return Ask(topic, place: place(found[2])) }
    }
    return nil
  }
  private static func place(_ word: String) -> PostLink.Place? {
    if word.contains("tik") { return .tiktok }
    if word.contains("reel") || word.contains("insta") || word.hasPrefix("ig ") { return .instagram }
    if word.contains("youtube") { return .youtube }
    return word.contains("repo") ? .github : word.contains("pdf") || word.contains("file") || word.contains("photo") || word.contains("picture") || word.contains("screenshot") ? .file : nil
  }

  public struct Item: Sendable {
    /// `kind` is what its note is about, like “app design”.
    public var title, text, kind: String
    public var place: PostLink.Place
    public init(title: String, text: String, kind: String = "", place: PostLink.Place) { (self.title, self.text, self.kind, self.place) = (title, text, kind, place) }
  }
  private static func set(_ words: String) -> Set<String> { Set(words.split(separator: " ").map(String.init)) }
  /// What people call something from there.
  private static let sites: [(PostLink.Place, Set<String>)] = [
    (.instagram, set("instagram insta ig reel reels")), (.tiktok, set("tiktok tiktoks")), (.youtube, set("youtube")), (.github, set("github repo repos repository repositories")),
    (.file, set("file files pdf pdfs")),
  ]
  /// These say what it looked like, and seldom what it was about.
  private static let general = set("video videos clip clips page pages website websites site sites article articles").union(anything).union(sites.flatMap(\.1)).subtracting(["instagram", "insta", "ig", "tiktok", "tiktoks", "youtube", "github"])
  /// These say nothing about it.
  private static let anything = set("post posts link links note notes item items everything anything something all recent recently latest newest last new saved shared save share")
  /// What people call things from there, also when others are called that too.
  private static func looks(_ place: PostLink.Place) -> Set<String> {
    let names = (sites.first { $0.0 == place }?.1 ?? []).union(place.isPlayed || place == .youtube ? ["video", "clip"] : place == .other ? ["website", "site", "page", "article"] : [])
    return Set(names.map { stem($0[...]) })
  }
  private static let small: Set = [
    "the", "a", "an", "of", "for", "to", "in", "on", "and", "or", "with", "my", "that", "this", "how", "is", "are", "was", "it", "some", "any", "about", "i", "you", "from", "at", "by", "like", "stuff", "thing", "things", "use", "using", "your",
  ]
  /// “cards” is also a “card”.
  private static func stem(_ word: Substring) -> String { word.count > 3 && word.hasSuffix("s") && !word.hasSuffix("ss") ? String(word.dropLast()) : String(word) }
  private static func words(_ text: String) -> [String] { Rules.normal(text).split(separator: " ").map(stem) }
  /// The numbers of the ones that fit, best first. `items` has the newest first.
  public static func rank(_ ask: Ask, in items: [Item]) -> [Int] {
    let all = Rules.normal(ask.words).split(separator: " ").map(String.init), plain = all.filter { !small.contains($0) }, telling = plain.filter { !general.contains($0) }
    guard !all.isEmpty else { return items.indices.filter { ask.place == nil || items[$0].place == ask.place } }
    // “Websites” and “recent videos” ask for one kind of thing, the newest first.
    if ask.isLoose, telling.isEmpty {
      let kinds = Set(plain.filter { !anything.contains($0) }.map { stem($0[...]) })
      let same = items.indices.filter { !kinds.isEmpty && kinds.isSubset(of: looks(items[$0].place).union(words(items[$0].kind))) }
      if !same.isEmpty { return same }
    }
    // “App design” is what a note is about, also when it never says so. So is where it is from.
    let read = items.map { item in
      (title: words(item.title), text: words(item.text), about: Set(words(item.kind) + (sites.first { $0.0 == item.place }?.1 ?? []).map { stem($0[...]) }))
    }
    func look(_ wanted: [String], _ extra: [String] = []) -> [(n: Int, hits: Int, score: Double)] {
      items.indices.map { n in
        let (title, text, about) = read[n]
        func fits(_ word: String) -> Double {
          func has(_ other: String) -> Bool { other == word || word.count > 3 && other.hasPrefix(word) || other.count > 4 && word.hasPrefix(other) }
          let inTitle = title.contains(where: has), count = text.lazy.filter(has).prefix(5).count
          return (inTitle ? 3 : 0) + (count > 0 ? 1 : 0) + Double(count) * 0.2 + (about.contains(word) ? 0.5 : 0)
        }
        let scores = wanted.map(fits)
        return (n, scores.filter { $0 > 0 }.count, scores.reduce(0, +) + extra.map { min(fits($0), 0.5) }.reduce(0, +) + (ask.place == items[n].place ? 1.5 : 0))
      }
    }
    // One small word of many isn't what they meant. When it could be about a website too, all of them have to fit.
    func good(_ found: [(n: Int, hits: Int, score: Double)], of count: Int) -> [(n: Int, hits: Int, score: Double)] {
      found.filter { $0.hits == count || ask.isSure && $0.hits * 2 > count }
    }
    func stems(_ words: [String]) -> [String] { words.map { stem($0[...]) } }
    var wanted = stems(plain.isEmpty ? all : plain), found = look(wanted), best = good(found, of: wanted.count)
    if best.isEmpty, ask.isLoose {
      // Claude's “sourdough video” can be about a note that never says that it was one.
      if !telling.isEmpty, telling.count < plain.count {
        wanted = stems(telling)
        found = look(wanted, stems(plain.filter(general.contains)))
        best = good(found, of: wanted.count)
      }
      if best.isEmpty { best = found.filter { $0.hits > 0 && $0.hits * 2 >= wanted.count } }
    }
    return best.sorted { ($0.hits, $0.score, -$0.n) > ($1.hits, $1.score, -$1.n) }.map(\.n)
  }
}
