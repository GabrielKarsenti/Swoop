import CoreGraphics
import Foundation

/// What an app or site looks like, kept as a picture and a list of places in its note.
/// The picture is blurred. Only controls with ordinary names stay sharp, so nothing private
/// is ever part of it.
public struct Look: Equatable, Sendable {
  /// Where one thing is: points from the left and top of a window of a certain size.
  public struct Pin: Equatable, Sendable {
    public let name: String
    public let also: [String]
    public let x, y, width, height: Double
    public init(name: String, also: [String] = [], x: Double, y: Double, width: Double, height: Double) {
      self.name = name
      self.also = also
      self.x = x
      self.y = y
      self.width = width
      self.height = height
    }
    /// Where to look now. In a window of another size it could be near either edge.
    public func places(in window: CGRect) -> [CGPoint] {
      if abs(window.width - width) < 3, abs(window.height - height) < 3 {
        return [CGPoint(x: window.minX + x, y: window.minY + y)]
      }
      return LayoutMemory.places(
        LayoutMemory.Spot(role: "", label: "", x: x, y: y, width: width, height: height, hits: 0, used: .distantPast),
        in: window)
    }
  }
  public let pins: [Pin]
  public init(pins: [Pin]) { self.pins = pins }
  /// A text box whose own name could be private.
  public static let box = "Text box"

  /// The name of a control that the app itself doesn't name, from where it is.
  public func name(at point: CGPoint, in window: CGRect) -> String? {
    let near = pins.filter { pin in
      pin.places(in: window).contains { abs($0.x - point.x) < 7 && abs($0.y - point.y) < 7 }
    }
    return near.count == 1 ? near[0].name : nil
  }
  public func pin(for thing: String) -> Pin? {
    let wanted = Set(Vault.tokens(thing)).subtracting(["button", "icon", "click", "press"])
    guard !wanted.isEmpty else { return nil }
    let same = pins.filter { pin in ([pin.name] + pin.also).contains { Set(Vault.tokens($0)) == wanted } }
    return same.count == 1 ? same[0] : nil
  }

  // MARK: Names that are safe to keep

  /// Words that apps use for their own controls. A label made only of these says nothing about
  /// the person: “New message” yes, a contact, a chat title or a file name no.
  private static let words = Set(
    """
    a about account accounts actions activity add address alerts all and any app apps archive archived \
    arrow artifacts as ask at attach attachment attachments audio back backward bar blank bold bookmark \
    bookmarks bottom browse button by calendar call calls camera cancel categories change chat chats clear close code \
    codex collapse column command comment comments commands compose composer connectors contacts content continue control \
    conversation conversations copy cowork create current customize dark date day details dictate dictation direct \
    display document documents down download downloads drafts drive edit email emoji entire expand explore \
    extensions favorites feedback file files filter filters find folder folders font for format forward from \
    full gallery general get go gpts grid group groups guide help hide highlight history home icon icons \
    image images import important in inbox info inspector insert install italic items join junk keyboard \
    label labels language left library light like line link list lists live location mail main maps mark me media \
    menu message messages mic microphone minimize model mode month more move music mute my navigate navigation new next note \
    notebook notes notification notifications of off on open options or other outline page pages panel pause people \
    photo photos picker pin pinned places play plugins prompt post posts preview previous print profile projects promotions quick read recents \
    record recording redo refresh reload reminders replies reply right row rows save schedule screen scroll search section \
    select selector send sent settings share shared shopping shortcuts show shorts sidebar sign size snoozed social sort \
    source spam split starred start sticker stickers stop store stories style subscriptions switch tab table tabs tag \
    tags task tasks text theme this thread threads time title to today toggle toolbar tools top trash trending \
    turn type underline undo unread up update updates upload url use user video videos view views voice volume watch \
    web week window with work workspace write year you your zoom facetime imessage gmail google chrome chatgpt \
    claude gemini lens lucky feeling i m images doodle safari finder obsidian airdrop icloud
    """.split(separator: " ").map(String.init))
  /// A control's name when it is one the app came with, tidied up. Nil when it could be personal.
  public static func name(_ label: String, in bundle: String = "") -> String? {
    // “Search (⌘K)” and “Inbox 12 unread” lose their extras.
    var text = label.components(separatedBy: "\n")[0]
      .replacingOccurrences(of: #"\s*[(\[].*$"#, with: "", options: .regularExpression)
      .replacingOccurrences(of: #"[,:]?\s*\d[\d,.]*\+?( (?:unread|new|items?))?.*$"#, with: "", options: .regularExpression)
    text = text.trimmingCharacters(in: CharacterSet(charactersIn: " .…:,-–·"))
    let plain = Rules.normal(text)
    let parts = plain.split(separator: " ").map(String.init)
    // On their own these say nothing about what the button does.
    guard parts != ["other"], parts != ["read"], parts != ["all"], parts != ["text"], parts != ["your"], parts != ["my"],
      (1...5).contains(parts.count), text.count <= 40, parts.allSatisfy({ words.contains($0) }),
      Lessons.savable(text)
    else { return nil }
    // What people call it, when this app is a known one: “Compose” is “New message”.
    if let known = Layouts.names(in: bundle).first(where: { Layouts.labels(for: $0, in: bundle).contains(plain) }) {
      let box = bundle == "com.apple.MobileSMS" ? "message box" : "prompt box"
      let title = ["prompt", "message"].contains(known) ? box : known
      return title.prefix(1).uppercased() + title.dropFirst()
    }
    return text.prefix(1).uppercased() + text.dropFirst()
  }
  /// Whether a control may stay sharp in the picture. Anything with a face, a name or a count
  /// next to it stays blurred.
  public static func sharp(_ label: String, size: CGSize) -> Bool {
    guard name(label) != nil, !label.contains(where: \.isNumber), size.width <= 260, size.height <= 64 else { return false }
    return Set(Rules.normal(label).split(separator: " ").map(String.init))
      .isDisjoint(with: ["account", "accounts", "profile", "user", "you", "people", "contacts", "photo", "photos", "details", "group"])
  }
}

extension Vault {
  public static let looks = "What it looks like"
  /// One thing in the picture. A `spot` can be clicked. An `area` is a part of the window.
  public struct Mark: Equatable, Sendable {
    public let tag, name: String
    public let also: [String]
    public let rect: CGRect
    public let area: Bool
    public init(tag: String, name: String, also: [String] = [], rect: CGRect, area: Bool) {
      self.tag = tag
      self.name = name
      self.also = also
      self.rect = rect
      self.area = area
    }
  }

  /// What this app or site looks like, from the lines in its note.
  public func look(bundle: String? = nil, site: String? = nil) -> Look? {
    let note = notes.first { bundle != nil ? $0.bundle == bundle : $0.header["site"] == site && site != nil }
    guard let note else { return nil }
    let pins = note.facts.filter { $0.section == Self.looks }.compactMap(Self.pin)
    return pins.isEmpty ? nil : Look(pins: pins)
  }
  public func pictured(_ note: Note) -> Bool { note.facts.contains { $0.section == Self.looks } }
  static func pin(_ fact: Fact) -> Look.Pin? {
    guard !fact.name.isEmpty,
      let part = fact.parts.first(where: { $0.hasPrefix("spot ") }),
      let hit = try? NSRegularExpression(pattern: #"^spot (\d+), (\d+) of (\d+) × (\d+)$"#)
        .firstMatch(in: part, range: NSRange(part.startIndex..., in: part))
    else { return nil }
    let n = (1...4).compactMap { Range(hit.range(at: $0), in: part).flatMap { Double(part[$0]) } }
    guard n.count == 4, n[2] > 0, n[3] > 0, n[0] <= n[2], n[1] <= n[3] else { return nil }
    return Look.Pin(name: fact.name, also: fact.also, x: n[0], y: n[1], width: n[2], height: n[3])
  }
  private static func line(_ mark: Mark, _ window: CGSize, _ date: Date) -> String {
    let where_ = zone(x: mark.rect.midX / window.width, y: mark.rect.midY / window.height)
    let size = " of \(Int(window.width)) × \(Int(window.height))"
    let spot = mark.area
      ? "area \(Int(mark.rect.minX)), \(Int(mark.rect.minY)) to \(Int(mark.rect.maxX)), \(Int(mark.rect.maxY))" + size
      : "spot \(Int(mark.rect.midX)), \(Int(mark.rect.midY))" + size
    return "- **" + mark.name + "** · " + where_ + " · " + spot + (mark.tag.isEmpty ? "" : " · " + mark.tag + " in the picture")
      + (mark.also.isEmpty ? "" : " · also: " + mark.also.joined(separator: ", ")) + " · seen " + day(date)
  }
  public static func day(_ date: Date) -> String {
    let day = DateFormatter()
    day.locale = Locale(identifier: "en_US_POSIX")
    day.dateFormat = "yyyy-MM-dd"
    return day.string(from: date)
  }
  static let caption = "The picture is blurred on purpose."
  /// Put a new picture and its places in a note. Lines the person wrote or changed by hand (no
  /// “seen” at the end) stay, and win over a new line for the same thing or the same spot.
  /// With `file` nil, only the places are added to what is there.
  public static func picture(
    _ file: String?, window: CGSize, marks: [Mark], in markdown: String, at date: Date
  ) -> String {
    var lines = markdown.components(separatedBy: "\n")
    let title = "## " + looks
    var kept = [String]()
    var facts = [Fact]()
    var at = lines.count
    if let start = lines.firstIndex(of: title) {
      let end = lines[(start + 1)...].firstIndex { $0.hasPrefix("## ") } ?? lines.count
      for text in lines[(start + 1)..<end] where !text.trimmingCharacters(in: .whitespaces).isEmpty {
        let fact = Self.fact(text.trimmingCharacters(in: .whitespaces), note: "", section: "")
        if file != nil, text.hasPrefix("![[Swoop sees ") || text.hasPrefix(caption) || fact?.seen == true { continue }
        kept.append(text)
        if let fact { facts.append(fact) }
      }
      lines.removeSubrange(start..<end)
      at = start
    } else if let first = lines.firstIndex(where: { $0.hasPrefix("## ") }) {
      at = first
    }
    let fixed = facts.compactMap(pin)
    let fresh = marks.filter { mark in
      !mark.name.contains("*") && ActionPolicy.clean(mark.name) && !ActionPolicy.sensitive(mark.name)
        && !facts.contains { fact in fact.names.contains { Rules.normal($0) == Rules.normal(mark.name) } }
        && (mark.area || !fixed.contains { pin in
          abs(pin.width - window.width) < 3 && abs(pin.height - window.height) < 3
            && abs(pin.x - mark.rect.midX) < 10 && abs(pin.y - mark.rect.midY) < 10
        })
    }
    var body = [title, ""]
    if let file {
      body += [
        "![[" + file + "|760]]", "",
        caption + " Only the app’s own buttons are sharp. Swoop uses the places below to find them. Rename or move one and delete the “seen” part, and Swoop keeps your version.",
        "",
      ]
    }
    let old = file == nil ? kept.filter { !$0.hasPrefix("- ") && !$0.hasPrefix("* ") } : []
    for text in old { body += [text, ""] }
    body += kept.filter { !old.contains($0) } + fresh.map { line($0, window, date) } + [""]
    while at > 0, at <= lines.count, at == lines.count, lines.last?.isEmpty == true {
      lines.removeLast()
      at = lines.count
    }
    if at == lines.count { body.insert("", at: 0) }
    lines.insert(contentsOf: body, at: at)
    return lines.joined(separator: "\n")
  }
  /// One note with every picture, for a person to look through.
  public static func gallery(_ pictures: [(file: String, note: String, day: String)]) -> String {
    var text = """
      ---
      tags: [swoop, swoop-memory]
      ---
      # Pictures

      [[About Swoop]]

      What the apps and sites Swoop works in look like. Swoop writes this note itself. Everything private is blurred before a picture is saved. The places it clicks are in each app’s own note.

      """
    for item in pictures.sorted(by: { $0.note < $1.note }) {
      text += "\n## " + item.note + "\n\n[[" + item.note + "]] · " + item.day + "\n\n![[" + item.file + "|900]]\n"
    }
    return text
  }
}

extension Sites {
  /// The everyday name of a well-known site, or nil for any other page.
  public static func title(_ url: URL) -> String? {
    guard let host = url.host?.lowercased() else { return nil }
    // Several Google apps share one address.
    let path = url.path.lowercased()
    if host == "docs.google.com" {
      return path.hasPrefix("/spreadsheets") ? "Google Sheets" : path.hasPrefix("/presentation") ? "Google Slides" : "Google Docs"
    }
    if host == "www.google.com" { return path.hasPrefix("/maps") ? "Google Maps" : path == "/search" ? "Google Search" : path.count < 2 ? "Google" : nil }
    if host == "mail.google.com" { return "Gmail" }
    if host.hasPrefix("outlook.") { return path.hasPrefix("/calendar") ? "Outlook Calendar" : "Outlook" }
    if host == "calendar.google.com" { return "Google Calendar" }
    return names[host]
  }
}
