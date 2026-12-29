import Foundation

/// Web apps people ask for by name. Installed apps with the same name win.
public enum Sites {
  private static let pages = [
    "gmail": "https://mail.google.com/mail/",
    "gmail inbox": "https://mail.google.com/mail/#inbox",
    "google calendar": "https://calendar.google.com/",
    "google drive": "https://drive.google.com/",
    "google docs": "https://docs.google.com/document/",
    "google sheets": "https://docs.google.com/spreadsheets/",
    "google slides": "https://docs.google.com/presentation/",
    "google maps": "https://www.google.com/maps",
    "google photos": "https://photos.google.com/",
    "google": "https://www.google.com/",
    "youtube": "https://www.youtube.com/",
    "github": "https://github.com/",
    "linkedin": "https://www.linkedin.com/",
    "reddit": "https://www.reddit.com/",
    "wikipedia": "https://www.wikipedia.org/",
    "netflix": "https://www.netflix.com/",
    "amazon": "https://www.amazon.com/",
    "outlook": "https://outlook.office.com/mail/",
    "outlook calendar": "https://outlook.office.com/calendar/",
    "onedrive": "https://onedrive.live.com/",
    "chatgpt": "https://chatgpt.com/",
    "claude": "https://claude.ai/",
    "gemini": "https://gemini.google.com/",
    "perplexity": "https://www.perplexity.ai/",
    "google classroom": "https://classroom.google.com/",
    "google meet": "https://meet.google.com/",
    "google translate": "https://translate.google.com/",
    "google news": "https://news.google.com/",
    "google scholar": "https://scholar.google.com/",
    "notion": "https://www.notion.so/",
    "figma": "https://www.figma.com/",
    "canva": "https://www.canva.com/",
    "spotify": "https://open.spotify.com/",
    "whatsapp": "https://web.whatsapp.com/",
    "discord": "https://discord.com/app",
    "slack": "https://app.slack.com/",
    "instagram": "https://www.instagram.com/",
    "facebook": "https://www.facebook.com/",
    "twitter": "https://x.com/",
    "tiktok": "https://www.tiktok.com/",
    "twitch": "https://www.twitch.tv/",
    "pinterest": "https://www.pinterest.com/",
    "stack overflow": "https://stackoverflow.com/",
    "hacker news": "https://news.ycombinator.com/",
    "ebay": "https://www.ebay.com/",
    "espn": "https://www.espn.com/",
    "icloud": "https://www.icloud.com/",
  ]
  /// Host to name, such as github.com to GitHub.
  static let names: [String: String] = {
    var names = [String: String]()
    let written = [
      "youtube": "YouTube", "github": "GitHub", "linkedin": "LinkedIn", "chatgpt": "ChatGPT", "whatsapp": "WhatsApp",
      "tiktok": "TikTok", "ebay": "eBay", "espn": "ESPN", "icloud": "iCloud", "onedrive": "OneDrive", "twitter": "X",
    ]
    for (name, page) in pages.sorted(by: { $0.key.count > $1.key.count }) {
      if let host = URL(string: page)?.host { names[host] = written[name] ?? name.capitalized }
    }
    return names
  }()
  private static let aliases = [
    "inbox in gmail": "gmail inbox", "google mail": "gmail", "g mail": "gmail",
    "google inbox": "gmail inbox", "gmail email": "gmail inbox", "gmail emails": "gmail inbox",
    "g mail inbox": "gmail inbox", "you tube": "youtube", "git hub": "github",
    "outlook mail": "outlook", "outlook email": "outlook", "outlook emails": "outlook",
    "outlook inbox": "outlook", "one drive": "onedrive", "chat gpt": "chatgpt", "claude dot ai": "claude", "chatgpt dot com": "chatgpt", "what s app": "whatsapp",
  ]
  private static let browsers = [
    "chrome": "com.google.Chrome", "google chrome": "com.google.Chrome",
    "safari": "com.apple.Safari",
  ]
  private static let place = try! NSRegularExpression(
    pattern: "^(.+?) (?:in|on|using|with|from|inside) (?:my |the )?(google chrome|chrome|safari)(?: browser)?$")
  /// Browsers Swoop may keep using when one is already in front.
  public static let known: Set<String> = [
    "com.google.Chrome", "com.apple.Safari", "com.microsoft.edgemac", "org.mozilla.firefox",
    "com.brave.Browser", "company.thebrowser.Browser",
  ]
  /// These build a page's accessibility tree only after an assistive app asks for it.
  public static let chromium: Set<String> = [
    "com.google.Chrome", "com.microsoft.edgemac", "com.brave.Browser",
    "company.thebrowser.Browser",
  ]

  /// Drop filler around a name: “my Gmail inbox page” becomes “gmail inbox”.
  public static func name(_ raw: String) -> String {
    var words = Rules.normal(raw).split(separator: " ").map(String.init)
    while words.count > 1, ["my", "the", "a", "up"].contains(words[0]) { words.removeFirst() }
    while words.count > 1, ["app", "website", "site", "page", "homepage"].contains(words.last!) {
      words.removeLast()
    }
    return words.joined(separator: " ")
  }

  /// Claude, ChatGPT and Codex are apps on this Mac, however they are asked for: “Claude”, “the ChatGPT app
  /// on my desktop”. Nil for anything else, and for their websites: “the Claude website”, “Claude in Chrome”.
  public static func assistant(_ raw: String) -> String? {
    let phrase = Rules.normal(raw)
    guard let found = helper.firstMatch(in: phrase, range: NSRange(phrase.startIndex..., in: phrase)),
      let name = Range(found.range(at: 1), in: phrase)
    else { return nil }
    return ["claude": "Claude", "codex": "Codex"][String(phrase[name])] ?? "ChatGPT"
  }
  private static let helper = try! NSRegularExpression(
    pattern: "^(?:(?:my|the|up) )*(claude|codex|chatgpt|chat gpt)(?: (?:desktop|mac))?(?: (?:app|application|window))?"
      + "(?: (?:on|in|from) (?:(?:my|the|this) )?(?:desktop|mac|macbook|computer|laptop))?(?: (?:for me|please|right now|now|again))*$")
  /// “The Claude website” and “ChatGPT online” are pages, even with the app installed.
  public static func isPage(_ raw: String) -> Bool {
    Rules.normal(raw).range(of: online, options: .regularExpression) != nil && find(raw) != nil
  }
  private static let online = " (?:website|web ?site|site|web ?page|homepage|web app|web version|on the web|online)$"

  public static func find(_ raw: String) -> (url: URL, browser: String?)? {
    var phrase = name(Rules.normal(raw).replacingOccurrences(of: online, with: "", options: .regularExpression))
    var browser: String?
    // “Outlook in my Google Chrome”, “Gmail on the Chrome browser”.
    if let found = place.firstMatch(in: phrase, range: NSRange(phrase.startIndex..., in: phrase)),
      let thing = Range(found.range(at: 1), in: phrase), let label = Range(found.range(at: 2), in: phrase)
    {
      browser = browsers[String(phrase[label])]
      phrase = name(String(phrase[thing]))
    }
    guard let page = pages[aliases[phrase] ?? phrase], let url = URL(string: page) else {
      return nil
    }
    return (url, browser)
  }
}
