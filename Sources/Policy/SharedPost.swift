import Foundation

/// A link or a file somebody shared from their phone.
public struct PostLink: Codable, Equatable, Hashable, Sendable {
  public enum Place: String, Codable, Sendable {
    case instagram, tiktok, youtube, github, other, file
    public var title: String {
      switch self {
      case .instagram: return "Instagram"
      case .tiktok: return "TikTok"
      case .youtube: return "YouTube"
      case .github: return "GitHub"
      case .other: return "the web"
      case .file: return "your iPhone"
      }
    }
    var host: String? {
      switch self {
      case .instagram: return "instagram.com"
      case .tiktok: return "tiktok.com"
      case .youtube: return "youtube.com"
      case .github: return "github.com"
      case .other, .file: return nil
      }
    }
    /// Whether an address belongs to this place. A post’s page may not lead anywhere else, and a website
    /// may only lead to another public one.
    public func owns(_ url: URL) -> Bool {
      guard url.scheme == "https", self != .file, let name = url.host?.lowercased() else { return false }
      guard let host else { return PostLink.isPublic(name) }
      return name == host || name.hasSuffix("." + host)
    }
    /// Its posts are played, not read.
    public var isPlayed: Bool { [.instagram, .tiktok, .youtube].contains(self) }
    /// Places that notice visitors, so Swoop stops there after a warning.
    var watches: Bool { [.instagram, .tiktok, .youtube].contains(self) }
  }
  public enum Kind: String, Codable, Sendable {
    /// Something to look at, played once.
    case post
    /// Only says which post it is once it is opened.
    case short
    /// Something to read: a website, a repository or a file.
    case text
    /// Nothing single to read, like a profile.
    case page
  }
  /// Never something in the person’s own network, like a router’s page.
  static func isPublic(_ host: String) -> Bool {
    let parts = host.split(separator: ".")
    guard parts.count > 1, let last = parts.last, last.contains(where: \.isLetter), !host.contains(":") else { return false }
    return !["local", "localhost", "internal", "lan", "home", "arpa", "test", "invalid", "onion"].contains(String(last))
  }
  public let place: Place
  public let kind: Kind
  /// The address without anything that tells who shared it.
  public let url: URL
  /// The same each time somebody shares the same post.
  public let key: String
  /// Where it is from, in a few words.
  public var from: String {
    guard place == .other, let host = url.host?.lowercased() else { return place.title }
    return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
  }
  /// A file that came without a link. `mark` tells it from others.
  public init(file: URL, mark: String) { (place, kind, url, key) = (.file, .text, file, "file/" + mark) }

  public init?(_ text: String) {
    guard let parts = URLComponents(string: text), let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
      let host = parts.host?.lowercased(), host.contains(".")
    else { return nil }
    let path = parts.path.split(separator: "/").map(String.init)
    func matches(_ text: String, _ pattern: String) -> Bool { text.range(of: "^" + pattern + "$", options: .regularExpression) != nil }
    func make(_ place: Place, _ kind: Kind, _ address: String, _ key: String) -> (Place, Kind, URL, String)? {
      URL(string: address).map { (place, kind, $0, place.rawValue + "/" + key) }
    }
    var found: (Place, Kind, URL, String)?
    if host == "instagram.com" || host.hasSuffix(".instagram.com") {
      let kinds = ["reel": "reel", "reels": "reel", "p": "p", "tv": "tv"]
      if path.first == "share", let code = path.last, path.count > 1, matches(code, "[\\w-]{5,40}") {
        found = make(.instagram, .short, "https://www.instagram.com/" + path.joined(separator: "/") + "/", path.joined(separator: "/"))
      } else if let at = path.prefix(2).firstIndex(where: { kinds[$0] != nil }), path.count > at + 1, matches(path[at + 1], "[\\w-]{5,40}"), path[at + 1] != "audio" {
        found = make(.instagram, .post, "https://www.instagram.com/\(kinds[path[at]]!)/\(path[at + 1])/", path[at + 1])
      } else {
        found = make(.instagram, .page, "https://www.instagram.com" + parts.percentEncodedPath, path.joined(separator: "/"))
      }
    } else if host == "tiktok.com" || host.hasSuffix(".tiktok.com") {
      // A short link often leads to an address without the name, and the page adds it later.
      if path.count >= 3, matches(path[0], "@[\\w.]{0,40}"), ["video", "photo"].contains(path[1]), matches(path[2], "\\d{8,25}") {
        found = make(.tiktok, .post, "https://www.tiktok.com/\(path[0])/\(path[1])/\(path[2])", path[2])
      } else if path.count == 1, ["vm.tiktok.com", "vt.tiktok.com"].contains(host), matches(path[0], "[\\w-]{5,40}") {
        found = make(.tiktok, .short, "https://\(host)/\(path[0])/", path[0])
      } else if path.count == 2, path[0] == "t", matches(path[1], "[\\w-]{5,40}") {
        found = make(.tiktok, .short, "https://www.tiktok.com/t/\(path[1])/", path[1])
      } else {
        found = make(.tiktok, .page, "https://www.tiktok.com" + parts.percentEncodedPath, path.joined(separator: "/"))
      }
    } else if host == "youtu.be" || host == "youtube.com" || host.hasSuffix(".youtube.com") {
      func asked(_ name: String) -> String? { parts.queryItems?.first { $0.name == name }?.value }
      let id = host == "youtu.be" ? path.first : path.count > 1 && ["shorts", "live", "embed"].contains(path[0]) ? path[1] : path.first == "watch" ? asked("v") : nil
      if let id, matches(id, "[\\w-]{11}") {
        let isShort = path.first == "shorts"
        // The place in the video that they shared stays in the link.
        let spot = isShort ? nil : asked("t").flatMap { matches($0, "(\\d{1,3}h)?(\\d{1,3}m)?(\\d{1,6}s?)?") && !$0.isEmpty ? "&t=" + $0 : nil }
        found = make(.youtube, .post, "https://www.youtube.com/" + (isShort ? "shorts/" : "watch?v=") + id + (spot ?? ""), id)
      } else {
        // Which playlist it is stands behind the question mark.
        let which = Self.kept(parts, host: host, except: ["feature", "pp", "app"]).map { "?" + $0 } ?? ""
        found = make(.youtube, .page, "https://www.youtube.com" + (host == "youtu.be" ? "/" : parts.percentEncodedPath) + which, (host == "youtu.be" ? "" : path.joined(separator: "/")) + which)
      }
    } else if ["github.com", "www.github.com"].contains(host), path.count >= 2, path.count < 4 || !["issues", "pull", "discussions"].contains(path[2]) || !matches(path[3], "\\d+"), matches(path[0], "[A-Za-z0-9][A-Za-z0-9-]{0,38}"), matches(path[1], "[\\w.-]{1,100}"),
      !["about", "apps", "collections", "features", "login", "marketplace", "orgs", "search", "settings", "sponsors", "topics", "trending", "users", "resources", "solutions", "enterprise", "customer-stories", "readme", "security", "team", "events", "organizations", "stars", "codespaces", "explore", "education", "partners"].contains(path[0].lowercased())
    {
      let name = path[1].hasSuffix(".git") ? String(path[1].dropLast(4)) : path[1]
      found = make(.github, .text, "https://github.com/\(path[0])/\(name)", (path[0] + "/" + name).lowercased())
    } else {
      var clean = parts
      clean.scheme = "https"
      clean.user = nil
      clean.password = nil
      clean.encodedHost = ["twitter.com", "www.twitter.com", "mobile.twitter.com", "www.x.com"].contains(host) ? "x.com" : parts.encodedHost?.lowercased()
      // Some pages keep what they show behind the “#”, or the key to it. It can look like the name of a place on the
      // page, so it stays in the address, but only what is clearly a part makes it another page.
      let mark = parts.percentEncodedFragment?.components(separatedBy: ":~:")[0] ?? ""
      let isCount = mark.isEmpty || ["utm_", "xtor=", "heading="].contains(where: mark.hasPrefix)
      let isPart = !isCount && (mark.contains { "/=!".contains($0) } || host.hasSuffix("mega.nz") || path.isEmpty && Self.isKey(mark) || !host.hasSuffix("github.com") && Self.isJumble(mark))
      clean.percentEncodedFragment = isPart ? mark : nil
      clean.percentEncodedQuery = Self.kept(parts, host: host)
      if parts.port == (scheme == "https" ? 443 : 80) { clean.port = nil }
      let isOpen = Self.isPublic(host) && clean.port == nil, page = clean.url
      if !isCount { clean.percentEncodedFragment = mark }
      found = clean.url.flatMap { make(.other, isOpen ? .text : .page, $0.absoluteString, (page ?? $0).absoluteString) }
    }
    guard let found else { return nil }
    (place, kind, url, key) = found
  }
  /// “k3yk3yk3y” or “Xf7-Kq2_9aBc” opens something. “section-2”, “comments” and “L120” are places on a page.
  private static func isKey(_ mark: String) -> Bool {
    func has(_ kind: (Character) -> Bool) -> Bool { mark.contains(where: kind) }
    return mark.count >= 8 && !has { !$0.isLetter && !$0.isNumber && !"-_".contains($0) } && has(\.isNumber) && has(\.isLetter) && (!has { "-_".contains($0) } || has(\.isUppercase) && has(\.isLowercase))
  }
  /// “B0aGWZuqDGLnl9C” is a shared album and never the name of a place on a page, whatever comes before it. In names
  /// like “Version2Changes” the kind of letter seldom changes.
  private static func isJumble(_ mark: String) -> Bool {
    let kinds = mark.unicodeScalars.compactMap { ("a"..."z").contains($0) ? 0 : ("A"..."Z").contains($0) ? 1 : ("0"..."9").contains($0) ? 2 : nil }
    return kinds.count >= 12 && Set(kinds).count == 3 && zip(kinds, kinds.dropFirst()).filter { $0 != $1 }.count * 3 > kinds.count
  }
  /// What an address asks for, without the parts that tell who shared it, where and when.
  private static func kept(_ parts: URLComponents, host: String, except more: Set<String> = []) -> String? {
    let isX = ["x.com", "twitter.com"].contains { host == $0 || host.hasSuffix("." + $0) }
    let kept = (parts.percentEncodedQueryItems ?? []).filter { item in
      !item.name.hasPrefix("utm_") && !personal.union(more).contains(item.name.lowercased()) && !(isX && ["s", "t"].contains(item.name)) && !(host.hasSuffix("reddit.com") && ["share_id", "rdt"].contains(item.name))
    }
    guard !kept.isEmpty else { return nil }
    return kept.map { $0.name + ($0.value.map { "=" + $0 } ?? "") }.joined(separator: "&")
  }
  private static let personal: Set = [
    "fbclid", "gclid", "gbraid", "wbraid", "dclid", "msclkid", "ttclid", "twclid", "yclid", "igsh", "igshid", "si", "rcm", "trk", "lipi", "xmt", "mibextid", "ref_src", "ref_url", "g_st", "mc_cid", "mc_eid", "_hsenc", "_hsmi",
  ]

  /// The links in what an app shared, which is often a sentence around one.
  public static func all(in text: String) -> [PostLink] { apart(text).links }
  /// The links, and the words without them.
  static func apart(_ text: String) -> (links: [PostLink], rest: String) {
    var (seen, links, rest, end, passed) = (Set<String>(), [PostLink](), "", text.startIndex, text.startIndex)
    for match in starts.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
      // An address can have another one in it.
      guard let start = Range(match.range, in: text), start.lowerBound >= passed else { continue }
      let address = bare(whole(text, start))
      passed = max(address.endIndex, start.upperBound)
      guard let link = PostLink(String(address)) else { continue }
      if seen.insert(link.key).inserted { links.append(link) }
      rest += text[end..<start.lowerBound]
      end = address.endIndex
    }
    return (links, rest + text[end...])
  }
  private static let starts = try! NSRegularExpression(pattern: "https?://", options: .caseInsensitive)
  /// No address has these in it. Other languages often write them right behind a link, without a space.
  private static let stops = Set<Character>("<>\"“”„`—，。、；：！？（）「」『』【】《》«»‹›،؛؟۔।॥\u{200B}\u{200E}\u{200F}\u{2060}\u{FEFF}")
  /// From where an address starts to where it can't go on.
  private static func whole(_ text: String, _ start: Range<String.Index>) -> Substring {
    // “(https://…)” ends at its bracket, whatever stands right behind it.
    let isInside = start.lowerBound > text.startIndex && text[text.index(before: start.lowerBound)] == "("
    var at = start.upperBound, open = 0
    while at < text.endIndex {
      let sign = text[at], next = text.index(after: at)
      if sign.isWhitespace || stops.contains(sign) || !sign.isASCII && sign.unicodeScalars.contains(where: { $0.properties.isEmojiPresentation || $0.value == 0xFE0F }) { break }
      if sign == "(" { open += 1 }
      if sign == ")" {
        if isInside, open == 0 { break }
        open = max(open - 1, 0)
      }
      // Another one begins right behind it.
      if ",;|)".contains(sign), text[next...].hasPrefix("http://") || text[next...].hasPrefix("https://") { break }
      at = next
    }
    return text[start.lowerBound..<at]
  }
  /// Without the signs that end a sentence. A bracket belongs to the link when it was opened in it.
  private static func bare(_ text: Substring) -> Substring {
    let pairs: [(open: Character, close: Character)] = [("(", ")"), ("[", "]"), ("{", "}")]
    var text = text, extra = [Character: Int]()
    for sign in text {
      if let pair = pairs.first(where: { $0.close == sign || $0.open == sign }) { extra[pair.close, default: 0] += sign == pair.close ? 1 : -1 }
    }
    while let last = text.last {
      if pairs.contains(where: { $0.close == last }) {
        guard extra[last, default: 0] > 0 else { break }
        extra[last, default: 0] -= 1
      } else if !".,;:!?’'*…".contains(last) {
        break
      }
      text.removeLast()
    }
    return text
  }
  /// The address in a file that only holds one. macOS makes “webloc” and Windows makes “url”.
  public static func address(in file: Data) -> String? {
    if let list = (try? PropertyListSerialization.propertyList(from: file, format: nil)) as? [String: Any] { return list["URL"] as? String }
    guard let text = String(data: file, encoding: .utf8) ?? String(data: file, encoding: .isoLatin1) else { return nil }
    // It can name a picture for itself too, so not just any address in it.
    let named = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.first { $0.uppercased().hasPrefix("URL=") }
    return named.map { String($0.dropFirst(4)).trimmingCharacters(in: .whitespaces) } ?? all(in: text).first?.url.absoluteString
  }
  public static func inside(_ file: Data) -> PostLink? { address(in: file).flatMap { PostLink($0) } }
}

/// Words that came from the phone: links with what was said around them, or a text of its own.
public struct SharedWords: Equatable, Sendable {
  /// None when it is a text of its own, also when there are links in it.
  public let links: [PostLink]
  /// What stood around the links, without what apps put there by themselves.
  public let said: String
  /// The Shortcut writes the links below the words again, since one may stand behind a word where nobody sees it.
  /// Those that are in the words anyway go.
  public static func once(_ text: String) -> String {
    var lines = text.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\n")
    let links = lines.map { line in line.contains("://") ? PostLink.all(in: line).map(\.key) : [] }
    var left = [String: Int]()
    for key in links.joined() { left[key, default: 0] += 1 }
    while lines.count > 1, let last = lines.last?.trimmingCharacters(in: .whitespacesAndNewlines) {
      if !last.isEmpty {
        // One that is the beginning of another isn't the same.
        guard last.hasPrefix("http"), !last.contains(" "), let key = links[lines.count - 1].first, left[key, default: 0] > 1 else { break }
        left[key, default: 0] -= 1
      }
      lines.removeLast()
    }
    return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
  }
  public init(_ text: String) {
    let all = PostLink.all(in: text), lines = text.split(whereSeparator: \.isNewline).map { PostLink.apart(String($0)) }
    let words = Self.tidy(Self.joined(lines.map(\.rest))), letters = words.filter(\.isLetter).count
    // An app puts a line or two around a link, and people name each one, beside it or in the line above. What is
    // left after that is a plan or a list that only mentions some, so a text of its own.
    let alone = lines.reduce(0) { sum, line in
      let says = line.rest.filter(\.isLetter).count >= 3
      return sum + (line.links.isEmpty ? says ? 1 : 0 : says ? 0 : -1)
    }
    // Nothing can be read behind a profile or an address at home, so the words are what they wanted to keep.
    let isText = words.count > 700 || alone > 3 || all.count > 60 || letters >= 12 && all.allSatisfy { $0.kind == .page }
    links = isText ? [] : all
    guard !isText, words.contains(where: { $0.isLetter || $0.isNumber }), !Self.isUsual(words) else {
      said = ""
      return
    }
    // In the middle of a sentence, the address of a website is one of its words.
    let whole = zip(text.split(whereSeparator: \.isNewline).map(String.init), lines).map { line, parts in
      guard parts.links.count == 1, parts.links[0].kind == .text, line.range(of: #"\p{L}.*\shttps?://\S+\s.*\p{L}"#, options: [.regularExpression, .caseInsensitive]) != nil else { return parts.rest }
      return line.replacingOccurrences(of: #"https?://(www\.)?"#, with: "", options: [.regularExpression, .caseInsensitive])
    }
    said = Self.tidy(Self.joined(whole))
  }
  /// Without the numbers in front of links, like “1.” and “2)”.
  private static func joined(_ lines: [String]) -> String {
    lines.filter { $0.range(of: #"^\s*\(?\d{1,3}[.):]\s*$"#, options: .regularExpression) == nil }.joined(separator: " ")
  }
  private static func tidy(_ text: String) -> String {
    // What is left of “[a name](its link)” and “(its link)”.
    let swaps = [(#"\[([^\[\]\n]*)\]\(\s*\)"#, "$1 "), (#"\(\s*\)|\[\s*\]|<\s*>|«\s*»|»\s*«|‹\s*›|「\s*」|（\s*）"#, ""), (#"\s+"#, " "), (#" (?=[)\]])"#, "")]
    var text = swaps.reduce(text) { $0.replacingOccurrences(of: $1.0, with: $1.1, options: .regularExpression) }
    // A sign that led to the link. “O-” and “-5” end and begin with theirs.
    text = text.replacingOccurrences(of: #"^(?:[ :;,|]|[-–—>*•]+(?= |$))+|(?:[ :;,|]|(?<![^ ])[-–—>*•.]+)+$"#, with: "", options: .regularExpression)
    for (open, close) in [("(", ")"), ("[", "]")] as [(Character, Character)] {
      let extra = text.count { $0 == open } - text.count { $0 == close }
      if extra > 0, text.first == open { text.removeFirst() }
      if extra < 0, text.last == close { text.removeLast() }
    }
    return text.trimmingCharacters(in: .whitespaces)
  }
  /// What apps write next to a link by themselves. Anything more is from the person.
  private static func isUsual(_ words: String) -> Bool {
    let app = "(?:instagram|insta|ig|tik ?tok|you ?tube|facebook|threads|reddit|pinterest|linkedin|snapchat|x)"
    let what = "(?:videos?|posts?|reels?|shorts?|photos?|pictures?|pages?|articles?|links?|tiktoks?|profiles?|accounts?|stor(?:y|ies))"
    let who = "(?: (?:by|from) (?:@[\\w.]{1,40}|[\\w .]{1,40}(?= on \(app))|\\w[\\w]*[._][\\w.]*))?(?: on \(app))?"
    return words.range(of: "^(?:hey[,!]? )?(?:check (?:this|it) out|(?:check out|look at|watch|see) (?:this|my|the|these) (?:\(app) )?\(what)\(who))[!:. ]*$", options: [.regularExpression, .caseInsensitive]) != nil
  }
}

/// Why a post didn’t open.
public enum PostTrouble: String, Codable, Sendable {
  /// The site asks for something, or says that something looks odd. Swoop stops there.
  case warning
  case signIn
  case gone
  /// What the page shows instead of a post. A post’s own words never count. `shared` is the address they sent.
  public static func on(_ url: URL, words: String, hasPost: Bool, shared: URL? = nil) -> PostTrouble? {
    let path = url.path.lowercased(), words = words.lowercased().replacingOccurrences(of: "’", with: "'")
    func says(_ any: [String]) -> Bool { any.contains(where: words.contains) }
    guard [PostLink.Place.instagram, .tiktok, .youtube].contains(where: { $0.owns(url) }) else {
      func asks(_ path: String) -> Bool { path.range(of: #"/(?:log[-_]?in|sign[-_]?in|authwall|oauth2?|sso)(?:/|$)"#, options: .regularExpression) != nil }
      // A private page leads to the website's own page for signing in, which can say a lot.
      if asks(path), let shared, !asks(shared.path.lowercased()) { return .signIn }
      // A website can have a page about challenges or accounts, and a short one can say “Sign up at the door”.
      guard !hasPost else { return nil }
      if says(["confirm you're human", "verify you are human", "verify that you are human", "are you a robot", "not a robot", "unusual traffic", "unusual activity", "checking your browser", "too many requests"]) { return .warning }
      if words.range(of: #"\b(?:page|article|story|post|video|site|content|listing)\b[^.!?\n]{0,30}\b(?:no longer available|(?:has been|was) removed|not found|doesn't exist|(?:can't|cannot|could not|couldn't) be found|isn't available|is not available)"#, options: .regularExpression) != nil { return .gone }
      return asks(path) || words.range(of: #"\b(?:log|sign) ?in to (?:continue|view|see|read|access)|\bplease (?:log|sign) ?in\b|\b(?:must|need to|have to) (?:be (?:logged|signed) in|log ?in|sign ?in)\b"#, options: .regularExpression) != nil ? .signIn : nil
    }
    if path.hasPrefix("/challenge") || path.hasPrefix("/accounts/suspended") { return .warning }
    if path.hasPrefix("/accounts") || path.hasPrefix("/login") { return .signIn }
    guard !hasPost else { return nil }
    if says(["suspicious", "unusual activity", "wait a few minutes", "confirm you're human", "you're not a bot", "captcha", "verify to continue", "drag the slider", "too many requests"]) { return .warning }
    if says(["isn't available", "currently unavailable", "not available", "couldn't find", "has been removed"]) { return .gone }
    // A short link that leads nowhere any more ends on TikTok's front page, which also says “Log in”.
    if url.host?.lowercased().hasSuffix("tiktok.com") == true, ["", "/", "/en", "/en/", "/explore", "/foryou"].contains(path) { return .gone }
    return says(["log in", "sign up"]) ? .signIn : nil
  }
}

/// What was read from a post, before it is a note.
public struct PostText: Codable, Equatable, Sendable {
  public var handle: String
  public var caption: String
  public var speech: String
  /// The lines in each picture, in order.
  public var screen: [[String]]
  /// Tiny text in a video, like the buttons of an app it shows. It can hold a name, never a step.
  public var small: [[String]]
  /// What a website, a file or a repository says. Posts leave it empty.
  public var page = ""
  /// Its own title, where it has one.
  public var title = ""
  /// Facts Swoop looked up itself, like how many stars a repository has. They go into the note as they are.
  public var facts = [String]()
  /// Only the beginning was read, because it is long.
  public var isCut: Bool
  public init(handle: String, caption: String, speech: String = "", screen: [[String]] = [], small: [[String]] = [], isCut: Bool = false) {
    (self.handle, self.caption, self.speech, self.screen, self.small, self.isCut) = (handle, caption, speech, screen, small, isCut)
  }
  /// What the person wrote on TikTok. “caption” is what stands below the video. The rest can be missing at first,
  /// or say what TikTok says when the person wrote nothing.
  public static func tiktok(_ meta: [String: String]) -> String {
    ["og:description", "caption", "description"].compactMap { meta[$0] }.first {
      !$0.isEmpty && !$0.hasPrefix("Log in or sign up for ") && $0.range(of: #"^.{1,120}?['’]s short video with ♬[^\n]*$"#, options: .regularExpression) == nil
    } ?? ""
  }
  /// Who posted it and what they wrote, from what the page says about itself.
  public init(_ link: PostLink, meta: [String: String]) {
    let about = meta["og:description"] ?? meta["description"] ?? ""
    let plain = meta["description"] ?? about
    func first(_ pattern: String, in text: String) -> String? {
      guard let finder = try? NSRegularExpression(pattern: pattern), let match = finder.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
        let range = Range(match.range(at: 1), in: text)
      else { return nil }
      return String(text[range])
    }
    switch link.place {
    case .tiktok:
      self.init(handle: first("/@([\\w.]+)/", in: link.url.path) ?? "", caption: Self.tiktok(meta))
    default:
      self.init(handle: first("- ([\\w.]+) on ", in: plain) ?? first("- ([\\w.]+) on ", in: about) ?? "", caption: meta["og:title"] ?? about)
    }
  }
  /// Something to read, not a post.
  public init(title: String, handle: String = "", about: String = "", page: String, facts: [String] = []) {
    self.init(handle: handle, caption: about)
    (self.title, self.page, self.facts, isCut) = (title, String(page.prefix(Self.room)), facts, page.count > Self.room)
  }
  /// How much of a long text the writing model gets.
  public static let room = 24_000
  /// There is nothing to sum up in a few words. They go into the note as they are.
  public var isBrief: Bool { title.isEmpty && caption.isEmpty && speech.isEmpty && screen.isEmpty && page.count < 280 }
  /// What the writing model gets. The post’s words can’t look like the model’s own markers.
  public func prompt(_ link: PostLink) -> String {
    guard link.kind == .text || link.place == .youtube else { return prompt }
    let what = [.github: "a code repository", .youtube: "a video", .file: "a file from their phone"][link.place] ?? "a web page"
    let seen = (screen + small).flatMap { $0 }.joined(separator: " / ")
    let parts = [
      ("KIND", what), ("TITLE", title), ("FROM", handle.isEmpty ? link.place == .file ? "" : link.from : handle), ("ABOUT", String(caption.prefix(4000))),
      ("TEXT", String(page.prefix(Self.room))), ("SPEECH", String(speech.prefix(9000))), ("TEXT READ FROM PICTURES", String(seen.prefix(12000))),
    ]
    let all = parts.filter { !$0.1.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.map { $0.0 + ":\n" + $0.1 }.joined(separator: "\n\n")
    return Self.safe(all)
  }
  /// The model's helper counts signs its own way: in Hindi or Tamil a letter is often two or three of them.
  private static func safe(_ text: String) -> String {
    String(String.UnicodeScalarView(text.replacingOccurrences(of: "<|", with: "< |").replacingOccurrences(of: "|>", with: "| >").unicodeScalars.prefix(34_000)))
  }
  var prompt: String {
    var seen = Set<String>()
    func lines(_ pictures: [[String]]) -> String {
      pictures.enumerated().compactMap { n, picture in
        let new = picture.filter { line in
          let key = PostNote.letters(line)
          return key.count > 2 && seen.insert(key).inserted
        }
        return new.isEmpty ? nil : "[\(n + 1)] " + new.joined(separator: " / ")
      }.joined(separator: "\n")
    }
    let large = lines(screen), tiny = lines(small)
    func part(_ text: String, _ limit: Int) -> String { text.isEmpty ? "none" : String(text.prefix(limit)) }
    return Self.safe(
      "CAPTION:\n\(part(caption.trimmingCharacters(in: .whitespacesAndNewlines), 5000))\n\nSPEECH:\n\(part(speech.trimmingCharacters(in: .whitespacesAndNewlines), 9000))\n\nTEXT ON SCREEN:\n\(part(large, 13000))"
        + (tiny.isEmpty ? "" : "\n\nSMALL TEXT ON SCREEN:\n" + tiny.prefix(6000)))
  }
}

/// One shared post on its way to a note.
public struct SharedPost: Codable, Equatable, Identifiable, Sendable {
  public enum State: String, Codable, Sendable { case waiting, ready, needsYou, failed }
  public var id = UUID()
  public var link: PostLink
  public var added: Date
  public var state = State.waiting
  /// Why it isn’t a note yet, in words for the person.
  public var why = ""
  public var trouble: PostTrouble?
  public var title = ""
  public var handle = ""
  /// Where its note is on this Mac.
  public var note: String?
  /// Where the original of a shared file is on this Mac.
  public var original: String?
  /// What stood around the link when it was shared, a line for each time.
  public var said: String?
  /// Kept only until the note is written, so nothing has to be played twice.
  public var text: PostText?
  public var tries = 0
  /// Not again before this.
  public var after: Date?
  /// Taken off the list. It is still known, so sharing it again doesn’t make a second note.
  public var isHidden = false
  public init(_ link: PostLink, at now: Date) { (self.link, added) = (link, now) }
  /// Keeps their words too, and gives back what is new in them.
  @discardableResult
  public mutating func say(_ words: String) -> String {
    let known = said?.components(separatedBy: "\n") ?? []
    let more = words.split(whereSeparator: \.isNewline).map(String.init).filter { !known.contains($0) }
    if !more.isEmpty { said = (known + more).joined(separator: "\n") }
    return more.joined(separator: "\n")
  }
  /// Their words, as long as no note holds them.
  public var unwritten: String? { state == .ready || said?.isEmpty != false ? nil : said?.replacingOccurrences(of: "\n", with: " · ") }
}

/// Everything that was shared, newest first.
public struct SharedList: Codable, Equatable, Sendable {
  public private(set) var posts = [SharedPost]()
  public init() {}
  public var shown: [SharedPost] { posts.filter { !$0.isHidden } }
  public subscript(_ id: UUID) -> SharedPost? { posts.first { $0.id == id } }

  /// Returns false when the post was shared before.
  @discardableResult
  public mutating func add(_ link: PostLink, at now: Date) -> Bool {
    if let known = posts.firstIndex(where: { $0.link.key == link.key }) {
      var post = posts.remove(at: known)
      (post.added, post.isHidden) = (now, false)
      if [.failed, .needsYou].contains(post.state), link.kind != .page { post = Self.fresh(post) }
      posts.insert(post, at: 0)
      return false
    }
    var post = SharedPost(link, at: now)
    if link.kind == .page {
      (post.state, post.why) = (.failed, link.place == .other ? "This address isn’t on the public web, so Swoop doesn’t open it." : "This isn’t a single post, so there is nothing to read.")
    }
    posts.insert(post, at: 0)
    // Nothing that still waits falls off its end.
    while posts.count > 500, let old = posts.lastIndex(where: { $0.state != .waiting }) { posts.remove(at: old) }
    return true
  }
  public mutating func change(_ id: UUID, _ edit: (inout SharedPost) -> Void) {
    if let at = posts.firstIndex(where: { $0.id == id }) { edit(&posts[at]) }
  }
  private static func fresh(_ post: SharedPost) -> SharedPost {
    var post = post
    // The post was gone and only their words became a note. That one stays.
    (post.state, post.why, post.trouble, post.tries, post.after, post.note) = (.waiting, "", nil, 0, nil, post.trouble == .gone ? post.note : nil)
    return post
  }
  /// The person wants it read again. That also ends a stop after a warning.
  public mutating func again(_ id: UUID) {
    guard let place = self[id]?.link.place else { return }
    anew(id)
    for at in posts.indices where posts[at].link.place == place && posts[at].trouble != .gone { posts[at].trouble = nil }
  }
  /// Reads only this one again, for example because its note is gone. A place that asked for something still waits.
  public mutating func anew(_ id: UUID) { change(id) { $0 = Self.fresh($0) } }
  /// A short link turned out to be this post. False when that one is on the list already.
  public mutating func found(_ id: UUID, _ link: PostLink) -> Bool {
    if let other = posts.firstIndex(where: { $0.link.key == link.key && $0.id != id }) {
      if let added = self[id]?.added { posts[other].added = max(posts[other].added, added) }
      posts[other].isHidden = false
      posts.removeAll { $0.id == id }
      posts.sort { $0.added > $1.added }
      return false
    }
    change(id) { $0.link = link }
    return true
  }
  /// It didn’t work this time, for a reason that can go away by itself.
  public mutating func later(_ id: UUID, _ why: String, at now: Date) {
    change(id) { post in
      post.tries += 1
      if post.tries >= 4 { (post.state, post.why, post.after) = (.failed, why, nil) } else { (post.why, post.after) = (why, now.addingTimeInterval(Double(post.tries) * 300)) }
    }
  }
  /// After a warning, or two posts in a row that wanted a sign-in, nothing more is opened there until
  /// the person says so.
  public func holds(_ place: PostLink.Place) -> Bool {
    guard place.watches else { return false }
    // They took care of one that they took off the list. One that is gone says nothing about the others, also when
    // its words became a note.
    let here = posts.filter { $0.link.place == place && $0.trouble != .gone && ($0.state == .ready || $0.trouble != nil && !$0.isHidden) }
    if here.contains(where: { $0.trouble == .warning }) { return true }
    let last = here.sorted { ($0.after ?? $0.added) > ($1.after ?? $1.added) }.prefix(2)
    return last.count == 2 && last.allSatisfy { $0.trouble == .signIn }
  }
  /// What to read now, oldest first. A post that was already played only needs its note.
  public func next(at now: Date) -> SharedPost? {
    let open = posts.filter { $0.state == .waiting && ($0.after ?? .distantPast) <= now && ($0.text != nil || !holds($0.link.place)) }
    return open.last { $0.text != nil } ?? open.last
  }
  /// When something may be read next, if nothing can be read now.
  public var due: Date? { posts.filter { $0.state == .waiting }.compactMap(\.after).min() }
}

/// Where a window can stand so that only its corner is on a screen. macOS then still counts it as
/// visible, and nothing covers what the person is doing.
public enum Corner {
  public static func place(_ size: CGSize, on screens: [CGRect], showing: CGFloat = 4) -> CGRect {
    var best = CGRect(origin: screens.first?.origin ?? .zero, size: size), least = CGFloat.infinity
    for screen in screens {
      for x in [screen.maxX - showing, screen.minX - size.width + showing] {
        for y in [screen.minY - size.height + showing, screen.maxY - showing] {
          let frame = CGRect(x: x, y: y, width: size.width, height: size.height)
          let seen = screens.map { $0.intersection(frame) }.filter { !$0.isNull }.reduce(0) { $0 + $1.width * $1.height }
          if seen < least { (best, least) = (frame, seen) }
        }
      }
    }
    return best
  }
}
