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
  ]
  private static let aliases = [
    "inbox in gmail": "gmail inbox", "google mail": "gmail", "g mail": "gmail",
    "google inbox": "gmail inbox", "gmail email": "gmail inbox", "gmail emails": "gmail inbox",
    "g mail inbox": "gmail inbox", "you tube": "youtube", "git hub": "github",
  ]
  private static let browsers = [
    "chrome": "com.google.Chrome", "google chrome": "com.google.Chrome",
    "safari": "com.apple.Safari",
  ]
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

  public static func find(_ raw: String) -> (url: URL, browser: String?)? {
    var phrase = name(raw)
    var browser: String?
    for (label, bundle) in browsers.sorted(by: { $0.key.count > $1.key.count })
    where phrase.hasSuffix(" in " + label) || phrase.hasSuffix(" on " + label) {
      phrase = name(String(phrase.dropLast(label.count + 4)))
      browser = bundle
      break
    }
    guard let page = pages[aliases[phrase] ?? phrase], let url = URL(string: page) else {
      return nil
    }
    return (url, browser)
  }
}
