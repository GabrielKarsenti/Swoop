import Foundation

/// Where to look for something Swoop can’t know by itself.
public enum Places {
  public struct Place: Equatable, Sendable {
    public let name: String
    public let url: URL
    public init(name: String, url: URL) {
      self.name = name
      self.url = url
    }
  }
  private struct Rule {
    let about: [String]
    let topics: Set<String>
    let name, url: String
  }
  private static let usage: Set<String> = [
    "usage", "use", "used", "limit", "limits", "left", "remaining", "quota", "hours", "reset",
    "resets", "credits", "messages",
  ]
  private static let billing: Set<String> = [
    "billing", "plan", "subscription", "invoice", "invoices", "paying", "cost", "renew", "renews",
  ]
  private static let rules = [
    Rule(
      about: ["claude", "claude code", "clod", "cloud code"], topics: usage, name: "Claude usage",
      url: "https://claude.ai/settings/usage"),
    Rule(
      about: ["claude", "claude code"], topics: billing, name: "Claude billing",
      url: "https://claude.ai/settings/billing"),
    Rule(
      about: ["codex", "skydive", "chatgpt", "chat gpt", "openai"], topics: usage,
      name: "ChatGPT usage", url: "https://chatgpt.com/settings/usage"),
    Rule(
      about: ["chatgpt", "chat gpt", "openai", "codex", "skydive"], topics: billing,
      name: "ChatGPT plan", url: "https://chatgpt.com/#settings/Subscription"),
    Rule(
      about: ["github"], topics: ["notifications", "notification", "mentions"],
      name: "GitHub notifications", url: "https://github.com/notifications"),
    Rule(
      about: ["github"], topics: ["pull", "pr", "prs"], name: "GitHub pull requests",
      url: "https://github.com/pulls"),
    Rule(
      about: ["email", "emails", "emailed", "gmail", "inbox", "mail"],
      topics: [
        "unread", "new", "latest", "last", "recent", "today", "any", "many", "me", "from", "did",
      ], name: "Gmail", url: "https://mail.google.com/mail/#inbox"),
    Rule(
      about: ["package", "packages", "delivery", "shipment", "order"],
      topics: [
        "arrive", "arrives", "arriving", "come", "coming", "tracking", "shipped", "delivered",
        "here",
      ], name: "Gmail", url: "https://mail.google.com/mail/#search/shipped"),
    Rule(
      about: ["class", "classes", "exam", "appointment", "event", "events"],
      topics: ["next", "today", "tomorrow", "tonight", "week", "morning", "afternoon", "when"],
      name: "Google Calendar", url: "https://calendar.google.com/calendar/r/week"),
    Rule(
      about: ["calendar", "schedule", "meeting", "meetings", "agenda", "appointments"],
      topics: [
        "my", "today", "tomorrow", "next", "week", "do", "tonight", "morning", "afternoon",
      ], name: "Google Calendar", url: "https://calendar.google.com/calendar/r/week"),
    Rule(
      about: ["google drive", "google storage", "google account"],
      topics: ["storage", "space", "left", "full"], name: "Google storage",
      url: "https://one.google.com/storage"),
  ]
  /// Sites Swoop may open on its own idea. Anything else becomes a web search.
  private static let trusted: Set<String> = [
    "claude.ai", "chatgpt.com", "github.com", "mail.google.com", "calendar.google.com",
    "drive.google.com", "docs.google.com", "one.google.com", "myaccount.google.com",
    "photos.google.com", "www.google.com", "www.youtube.com", "www.linkedin.com", "www.reddit.com",
    "en.wikipedia.org", "www.wikipedia.org", "www.netflix.com", "www.amazon.com",
    "platform.claude.com", "console.anthropic.com", "platform.openai.com", "status.claude.com",
    "status.openai.com", "support.apple.com", "account.apple.com", "www.icloud.com",
    "open.spotify.com", "vercel.com", "supabase.com",
  ]
  public static func trusts(_ url: URL) -> Bool {
    ActionPolicy.safeWebsite(url) && url.host.map { trusted.contains($0.lowercased()) } == true
  }

  /// Large sites run by one company, where a visit can't pass anything on to a stranger. The
  /// brain may go to these while it works on a request.
  private static let popular: Set<String> = [
    "google.com", "youtube.com", "wikipedia.org", "amazon.com", "ebay.com", "etsy.com", "target.com",
    "walmart.com", "bestbuy.com", "ikea.com", "costco.com", "apple.com", "microsoft.com", "github.com",
    "stackoverflow.com", "stackexchange.com", "reddit.com", "linkedin.com", "x.com", "instagram.com",
    "facebook.com", "tiktok.com", "pinterest.com", "discord.com", "slack.com", "zoom.us", "notion.so",
    "notion.com", "figma.com", "canva.com", "dropbox.com", "overleaf.com", "desmos.com",
    "wolframalpha.com", "khanacademy.org", "coursera.org", "quizlet.com", "gradescope.com",
    "instructure.com", "kayak.com", "expedia.com", "skyscanner.com", "booking.com", "airbnb.com",
    "hotels.com", "tripadvisor.com", "delta.com", "united.com", "aa.com", "jetblue.com", "southwest.com",
    "amtrak.com", "uber.com", "lyft.com", "doordash.com", "ubereats.com", "opentable.com", "yelp.com",
    "netflix.com", "hulu.com", "max.com", "disneyplus.com", "spotify.com", "twitch.tv", "imdb.com",
    "rottentomatoes.com", "letterboxd.com", "goodreads.com", "espn.com", "nba.com", "nfl.com", "mlb.com",
    "nytimes.com", "washingtonpost.com", "theguardian.com", "bbc.com", "cnn.com", "npr.org", "reuters.com",
    "apnews.com", "bloomberg.com", "weather.com", "weather.gov", "accuweather.com", "allrecipes.com",
    "usps.com", "ups.com", "fedex.com", "nasa.gov", "nih.gov", "arxiv.org", "openai.com", "chatgpt.com",
    "claude.ai", "claude.com", "anthropic.com", "vercel.com", "supabase.com",
  ]
  public static func popular(_ host: String) -> Bool {
    let parts = host.lowercased().split(separator: ".")
    return (2...max(2, parts.count)).contains { popular.contains(parts.suffix($0).joined(separator: ".")) }
  }

  /// A page known to answer this question.
  public static func find(_ question: String) -> Place? {
    let text = " " + Rules.normal(question) + " "
    let words = Set(text.split(separator: " ").map(String.init))
    // “How do I use Claude?” is not about an account.
    let owned = !words.isDisjoint(with: ["i", "my", "me", "we", "our", "left", "remaining", "any"])
    guard owned, !text.contains(" how do i use "), !text.contains(" how to ") else { return nil }
    for rule in rules
    where rule.about.contains(where: { text.contains(" " + $0 + " ") })
      && !words.isDisjoint(with: rule.topics)
    {
      return Place(name: rule.name, url: URL(string: rule.url)!)
    }
    return nil
  }
  public static func search(_ question: String) -> Place? {
    var parts = URLComponents(string: "https://www.google.com/search")!
    parts.queryItems = [URLQueryItem(name: "q", value: question)]
    guard question.count <= 300, !ActionPolicy.sensitive(question), let url = parts.url,
      ActionPolicy.safeWebsite(url)
    else { return nil }
    return Place(name: "Google", url: url)
  }
  /// A real answer, without a stray suggestion after it. Nil means go and look.
  public static func settled(_ reply: String) -> String? {
    let kept = reply.components(separatedBy: .newlines).filter { !$0.contains("LOOK:") }
      .joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    return kept.isEmpty || kept.hasPrefix("LOOK") || givesUp(kept) ? nil : kept
  }
  /// The local model answers LOOK with a page or search words. It can only reach trusted
  /// sites, so an invented address turns into a search for the user's own question.
  public static func suggested(_ reply: String, for question: String) -> Place? {
    let line = reply.components(separatedBy: .newlines).first { $0.contains("LOOK") } ?? ""
    // An answer that gave up without naming a place still gets a search.
    let mark = line.range(of: "LOOK")
    guard mark != nil || givesUp(reply) else { return nil }
    let place = mark.map { line[$0.upperBound...] }?.trimmingCharacters(
      in: CharacterSet(charactersIn: " :.\"“”`<>")) ?? ""
    if !place.contains(where: \.isWhitespace), place.contains("."),
      let url = URL(string: place.lowercased().hasPrefix("https://") ? place : "https://" + place),
      trusts(url)
    {
      return Place(name: url.host ?? "that page", url: url)
    }
    // A web search can't see the user's own accounts. Better to ask where to look.
    guard !personal(question) else { return nil }
    if place.lowercased().hasPrefix("search "), place.count <= 160,
      let found = search(String(place.dropFirst(7)))
    {
      return found
    }
    return search(question)
  }
  /// About the user's own accounts. Never sent to a search engine unless they ask for that.
  public static func personal(_ question: String) -> Bool {
    let asked = " " + Rules.normal(question) + " "
    return [" my ", " mine ", " do i have ", " have i ", " did i ", " am i "]
      .contains(where: asked.contains)
  }
  /// What a lookup may press by itself: links and page tabs, never buttons, which can buy,
  /// reset or change things. Away from search results it stays on the same site.
  public static func step(role: String, subrole: String, link: URL?, from page: URL?) -> Bool {
    if role == "AXRadioButton" { return subrole == "AXTabButton" }
    guard role == "AXLink", let link, let page, ActionPolicy.safeWebsite(link) else { return false }
    func site(_ url: URL) -> String {
      (url.host ?? "").lowercased().split(separator: ".").suffix(2).joined(separator: ".")
    }
    return site(link) == site(page) || (site(page) == "google.com" && page.path == "/search")
  }
  /// Answers that give up. Swoop goes and looks instead.
  public static func givesUp(_ answer: String) -> Bool {
    let text = " " + answer.lowercased().replacingOccurrences(of: "’", with: "'")
    return [
      " don't have access", " do not have access", " can't access", " cannot access",
      " unable to access", " don't have the ability", " don't have real-time",
      " do not have real-time", " don't have information about your", " can't check",
      " cannot check", " can't see your", " cannot see your", " no access to", " can't view",
      " cannot view", " don't know your", " don't have your", " i'm not able to", " i am not able to",
      " can't provide real-time", " cannot provide real-time", " can't look up", " can't browse",
      " cannot browse", " as an offline", " cannot provide the", " can't provide the",
      " cannot determine", " can't determine", " cannot see the number", " do not have your",
      " i cannot tell you", " do not know your",
    ].contains(where: text.contains)
  }
}

/// Things this Mac already knows.
public enum Fact: Equatable, Sendable {
  case battery, storage, time, date, version
  public static func parse(_ raw: String) -> Fact? {
    let text = " " + Rules.normal(raw) + " "
    func has(_ words: [String]) -> Bool { words.contains { text.contains(" " + $0 + " ") } }
    let elsewhere = has([
      "iphone", "phone", "ipad", "watch", "airpods", "google", "icloud", "drive", "in", "claude",
      "chatgpt", "codex", "why", "how do i", "how can i",
      // What uses it is another question than how much is left.
      "using", "uses", "taking", "draining", "eating",
    ])
    if !elsewhere, has(["battery"]),
      has(["how much", "what s", "what is", "level", "left", "percentage", "percent"])
    {
      return .battery
    }
    if !elsewhere, has(["storage", "disk space", "free space", "hard drive space"]),
      has(["how much", "what s", "what is", "left", "free", "available"])
    {
      return .storage
    }
    if [
      " what time is it ", " what s the time ", " what is the time ", " tell me the time ",
      " what time is it now ", " what time is it right now ",
    ].contains(text) {
      return .time
    }
    if [
      " what day is it ", " what s the date ", " what is the date ", " what s today s date ",
      " what is today s date ", " what day is it today ", " what is the date today ",
      " what s the date today ", " what day is today ",
    ].contains(text) {
      return .date
    }
    if text.contains(" version of macos ") || text.contains(" macos version ") { return .version }
    return nil
  }
}
