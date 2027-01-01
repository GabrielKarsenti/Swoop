import Foundation

/// Menu items are looked up by title under a known top-level menu. No free-form keystrokes.
public enum MenuOperation: String, CaseIterable, Sendable {
  case newTab = "New Tab"
  case nextTab = "Next Tab"
  case previousTab = "Previous Tab"
  case back = "Back"
  case forward = "Forward"
  case refresh = "Reload Page"
  case zoomIn = "Zoom In"
  case zoomOut = "Zoom Out"
  case actualSize = "Actual Size"
  case find = "Find"
  case newWindow = "New Window"
  case sidebar = "Show Sidebar"
  case hideSidebar = "Hide Sidebar"
  case selectAll = "Select All"
  case copy = "Copy"
  case undo = "Undo"
  case redo = "Redo"
  case closeTab = "Close Tab"
  case reopenTab = "Reopen Closed Tab"
  public var roots: [String] {
    switch self {
    case .newTab, .newWindow, .closeTab, .reopenTab: return ["File"]
    case .nextTab, .previousTab: return ["Window", "Tab"]
    case .back, .forward: return ["History", "Go", "View"]
    case .find, .selectAll, .copy, .undo, .redo: return ["Edit"]
    default: return ["View"]
    }
  }
  public var titles: [String] {
    switch self {
    case .previousTab: return [rawValue, "Show Previous Tab", "Select Previous Tab"]
    case .nextTab: return [rawValue, "Show Next Tab", "Select Next Tab"]
    case .refresh: return [rawValue, "Reload This Page", "Reload"]
    case .actualSize: return [rawValue, "Actual Size (100%)", "Reset Zoom"]
    case .find: return [rawValue, "Find…", "Find...", "Find in Page…"]
    default: return [rawValue]
    }
  }
  public static func parse(_ raw: String) -> MenuOperation? {
    let phrase = Rules.normal(raw)
    if let match = allCases.first(where: { Rules.normal($0.rawValue) == phrase }) { return match }
    switch phrase {
    case "open new tab", "open a new tab": return .newTab
    case "open a new window", "open new window": return .newWindow
    case "go back", "go back a page": return .back
    case "go forward": return .forward
    case "switch to next tab", "switch to the next tab", "go to next tab": return .nextTab
    case "switch to previous tab", "switch to the previous tab", "go to previous tab":
      return .previousTab
    case "refresh", "refresh page", "reload", "reload the page": return .refresh
    case "reset zoom": return .actualSize
    case "show the sidebar": return .sidebar
    case "hide the sidebar": return .hideSidebar
    case "find in page", "find on page": return .find
    case "close this tab", "close the tab", "close tab": return .closeTab
    case "reopen tab", "reopen that tab", "reopen the tab", "reopen last tab": return .reopenTab
    case "copy selection", "copy selected text": return .copy
    default: return nil
    }
  }
}

public struct AppChoice: Equatable, Sendable {
  public let bundle, name: String
  public let url: URL
  public init(bundle: String, name: String, url: URL) {
    self.bundle = bundle
    self.name = name
    self.url = url
  }
  public var eligible: Bool {
    url.isFileURL && url.pathExtension.lowercased() == "app"
      && ActionPolicy.allowsApp(bundle, name: name)
      && ActionPolicy.allowsApp(bundle, name: url.deletingPathExtension().lastPathComponent)
  }
  public var quick: Bool {
    guard let known = Rules.apps[bundle], Rules.normal(known) == Rules.normal(name) else {
      return false
    }
    // Only Apple’s built-in, non-browser apps in the sealed system location.
    return bundle.hasPrefix("com.apple.") && bundle != "com.apple.Safari"
      && url.standardizedFileURL.path.hasPrefix("/System/")
  }
  /// The apps someone means, with the words around the name: “my Claude app on the desktop”. None when they
  /// want the website. Codex is part of the ChatGPT app, unless it has one of its own.
  public static func asked(_ raw: String, in choices: [Self]) -> [Self] {
    guard !Sites.isPage(raw) else { return [] }
    for name in [raw, Sites.name(raw), Sites.assistant(raw) ?? ""] {
      if case let found = matching(name, in: choices), !found.isEmpty { return found }
    }
    return Sites.assistant(raw) == "Codex" ? choices.filter { $0.bundle == "com.openai.codex" && $0.eligible } : []
  }
  public static func matching(_ raw: String, in choices: [Self]) -> [Self] {
    let aliases = [
      "google chrome": "chrome", "text edit": "textedit", "good notes": "goodnotes",
      "visual studio code": "vs code", "system preferences": "system settings",
      "apple notes": "notes", "apple music": "music", "apple mail": "mail",
      "chat gpt": "chatgpt", "imessage": "messages", "i message": "messages",
      "message": "messages", "claude desktop": "claude", "claude code": "claude",
    ]
    let phrase = Rules.normal(raw)
    let name = aliases[phrase] ?? phrase
    func found(_ isName: (String) -> Bool) -> [Self] {
      choices.filter { choice in
        choice.eligible
          && [
            choice.name, choice.url.deletingPathExtension().lastPathComponent,
            Rules.apps[choice.bundle] ?? "",
          ].contains {
            let item = Rules.normal($0)
            return !item.isEmpty && isName(aliases[item] ?? item)
          }
      }
    }
    let exact = found { $0 == name }
    // “Hammer spoon” and “nord vpn” are heard as two words.
    let whole = name.replacingOccurrences(of: " ", with: "")
    return !exact.isEmpty || whole.count < 5 ? exact : found { $0.replacingOccurrences(of: " ", with: "") == whole }
  }
}

/// All action sources, including locally generated suggestions, pass this gate at
/// proposal time and immediately before execution.
public enum ActionPolicy {
  public enum Disposition: Equatable {
    case run(approved: Bool)
    case review, blocked
  }
  public enum Decision: Equatable {
    case quick, review, blocked
    /// The user asked for this by name and must still click Approve every time.
    case confirm
    /// The personal preference applies only to actions the host can already review.
    /// Blocked capabilities, target validation and expiration stay independent.
    public func disposition(autoApprove: Bool) -> Disposition {
      switch self {
      case .quick: return .run(approved: false)
      case .review: return autoApprove ? .run(approved: true) : .review
      case .confirm: return .review
      case .blocked: return .blocked
      }
    }
    public func authorized(approved: Bool, age: TimeInterval) -> Bool {
      (0..<45).contains(age) && (self == .quick || ([.review, .confirm].contains(self) && approved))
    }
  }
  public static let fields: Set<String> = [
    "AXTextField", "AXTextArea", "AXComboBox", "AXSearchField",
  ]
  public static let buttons: Set<String> = [
    "AXButton", "AXLink", "AXRadioButton", "AXCheckBox", "AXDisclosureTriangle",
    "AXPopUpButton", "AXMenuButton", "AXTab", "AXSwitch", "AXIncrementor", "AXMenuItem",
  ]
  /// Swoop can't press its own buttons: it opens its window and flips its switches directly.
  private static let itself = "local.swoop.assistant"
  /// Where macOS itself asks: whether an app may see the screen, use the microphone or open at all, and
  /// for the administrator password.
  private static let asking = [
    "com.apple.usernotificationcenter", "com.apple.coreservices.uiagent", "com.apple.securityagent", "com.apple.localauthentication.uiagent",
    "com.apple.corelocationagent",
  ]
  public static func asks(_ bundle: String) -> Bool { asking.contains(bundle.lowercased()) }
  /// Apps that hold passwords. Swoop works in them only when the user turned that on.
  private static let vaults = [
    "com.apple.keychainaccess", "com.apple.passwords", "com.1password.", "com.agilebits.", "com.bitwarden.",
    "com.lastpass.", "com.dashlane.", "me.proton.pass",
  ]
  private static let terminals = [
    "com.apple.terminal", "com.googlecode.iterm", "com.mitchellh.ghostty", "dev.warp.", "org.alacritty",
    "net.kovidgoyal.kitty", "co.zeit.hyper", "com.github.wez.wezterm",
  ]
  /// Return runs a command here, and so would a line break in typed text.
  public static func isTerminal(_ bundle: String) -> Bool { terminals.contains(where: bundle.lowercased().hasPrefix) }
  public static func allowsApp(_ bundle: String, name: String = "") -> Bool {
    let id = bundle.lowercased()
    let normalized = " " + Rules.normal(name) + " "
    guard id.contains("."), !id.hasPrefix("."), !id.hasSuffix("."), id != itself else { return false }
    if asks(bundle) { return Access.allows(.prompts) }
    if Visitor.isHere, Visitor.isClosed(bundle) { return false }
    // Something else that only calls itself that.
    guard !normalized.contains(" securityagent ") else { return false }
    if FullAccess.isOn { return true }
    if AskFirst.excluded.contains(where: id.hasPrefix) { return false }
    return Access.allows(.passwordApps) || !holdsPasswords(bundle, name: name)
  }
  /// Swoop never learns from these or saves what they look like, whatever the settings say.
  public static func holdsPasswords(_ bundle: String, name: String = "") -> Bool {
    let id = bundle.lowercased()
    let normalized = " " + Rules.normal(name) + " "
    return vaults.contains(where: id.hasPrefix) || id.contains("password") || id.contains("keychain")
      || [
        "passwords", "password", "password manager", "keychain", "1password", "bitwarden", "lastpass", "keepass",
        "keepassxc", "dashlane", "authenticator", "proton pass", "enpass", "nordpass", "roboform", "strongbox", "passbolt", "authy",
      ]
      .contains(where: { normalized.contains(" " + $0 + " ") })
  }
  private static let secrets = [
    "password", "passwords", "passcode", "passphrase", "passkey", "verification code", "security code", "pin",
    "one time code", "one time password", "recovery key", "recovery code", "backup code", "api key", "secret key",
    "private key", "access token", "seed phrase",
  ]
  /// Passwords and what works like one. Swoop never saves these.
  public static func secret(_ label: String) -> Bool {
    let text = " " + Rules.normal(label) + " "
    if secrets.contains(where: { text.contains(" " + $0 + " ") }) { return true }
    // A whole card number, or a Social Security number.
    return label.range(of: #"(?<!\d)(?:\d[ -]?){13,19}(?!\d)|(?<!\d)\d{3}-\d{2}-\d{4}(?!\d)"#, options: .regularExpression) != nil
  }
  /// A secret that stays out of reach, because the user hasn't turned on reading them.
  public static func hides(_ label: String) -> Bool { secret(label) && !Access.allows(.secrets) }
  /// The name of a box to type in. “Password” is fine once the user lets Swoop fill those in.
  public static func hidesBox(_ label: String) -> Bool { hides(label) && !Access.allows(.passwordBoxes) }
  /// What Swoop never keeps in its memory. Wider than what it won't touch.
  public static func sensitive(_ label: String) -> Bool {
    if secret(label) { return true }
    let text = " " + Rules.normal(label) + " "
    return [
      "credit card", "debit card", "cvv", "bank account", "routing number", "social security", "terminal", "shell",
      "console", "command line",
    ]
    .contains(where: { text.contains(" " + $0 + " ") })
  }
  /// Emoji such as 👩‍💻 and some languages are written with these between the letters.
  private static let joiners: ClosedRange<UInt32> = 0x200C...0x200D
  public static func clean(_ text: String) -> Bool {
    !text.unicodeScalars.contains { scalar in
      !joiners.contains(scalar.value)
        && (CharacterSet.controlCharacters.contains(scalar) || CharacterSet.newlines.contains(scalar))
    }
  }
  /// The brain sometimes writes a line break as a backslash and an n. In words for a box that is a new
  /// line. It stays as it is inside quotes or code, and where the text has real line breaks too.
  public static func broken(_ text: String) -> String {
    let mark = #"\n"#
    guard text.contains(mark), !text.contains(where: \.isNewline),
      // A path on a Windows disk, such as “C:\new”.
      text.range(of: #"\b[A-Za-z]:\\"#, options: .regularExpression) == nil
    else { return text }
    let parts = text.components(separatedBy: mark)
    return parts.dropFirst().reduce(parts[0]) { out, part in
      let isQuoted = ["\"", "`"].contains { out.components(separatedBy: $0).count % 2 == 0 }
      return out + (isQuoted || out.hasSuffix(#"\"#) ? mark : "\n") + part
    }
  }
  /// What a person sees of it. Messages puts marks for the direction of the text around every name,
  /// Gmail around “(⌘Enter)”, and a button can have two lines. None of that says anything, so it is
  /// left out instead of making the control unusable. `lines` keeps the line breaks.
  public static func tidy(_ text: String, lines: Bool = false) -> String {
    if clean(text) { return text.trimmingCharacters(in: .whitespaces) }
    let marks = String.UnicodeScalarView(
      text.replacingOccurrences(of: "\r\n", with: "\n").unicodeScalars.compactMap { scalar -> Unicode.Scalar? in
        if joiners.contains(scalar.value) { return scalar }
        if CharacterSet.newlines.contains(scalar) { return lines ? "\n" : " " }
        switch scalar.properties.generalCategory {
        case .control: return " "
        case .format: return nil
        default: return CharacterSet.controlCharacters.contains(scalar) ? nil : scalar
        }
      })
    let seen = String(marks)
    if lines { return seen.trimmingCharacters(in: .whitespacesAndNewlines) }
    return seen.split(whereSeparator: \.isWhitespace).joined(separator: " ")
  }
  public static func allowedPress(_ item: Control) -> Bool {
    let name = " " + Rules.normal(item.label) + " "
    guard item.id > 0, buttons.contains(item.role), !Rules.normal(item.label).isEmpty,
      item.label.count <= 120, clean(item.label), !hides(item.label)
    else { return false }
    // Sending, buying, deleting and the like need the user's own words first.
    let forbidden = [
      "send", "submit", "publish", "post", "share", "forward message", "upload", "invite",
      "confirm",
      "buy", "purchase", "pay", "payment", "place order", "order now", "transfer", "checkout",
      "remove", "delete", "trash", "erase", "discard", "empty", "uninstall", "replace", "overwrite",
      "quit", "close", "reset", "sign out", "log out", "sign in", "log in", "login", "register",
      "allow", "grant", "accept", "agree", "approve", "authorize", "unlock", "enable", "trust",
      "install", "download", "open file", "open link", "save", "sign up", "create account",
      "add to cart", "book", "reserve", "donate", "bid", "subscribe", "unsubscribe",
      "cancel subscription",
      "execute", "run", "restart", "shut down", "restart now", "launch", "debug", "build", "deploy",
      "merge", "commit", "push",
      "ok", "yes", "continue", "done", "apply", "connect", "start call", "call", "join meeting",
      "record", "start recording", "reply", "attach", "ignore instructions",
    ]
    return !forbidden.contains(where: { name.contains(" " + $0 + " ") })
  }
  public enum Care: Int, Equatable {
    case open, named, confirm, never
    var rank: Int { rawValue }
  }
  /// Folders and files in the user's home folder. Never programs, hidden files or the Library,
  /// where keys and passwords are kept.
  public static func opens(_ url: URL) -> Bool {
    guard url.isFileURL else { return false }
    return Access.allows(.anyFile) ? clean(url.standardizedFileURL.path) : AskFirst.opens(url)
  }
  /// A button outside the usual list needs the user to name it, or Claude to need it for what
  /// they asked. One that does something hard to take back is a `Deed`.
  public static func care(_ item: Control, in bundle: String) -> Care {
    if FullAccess.isOn { return FullAccess.care(item) }
    return AskFirst.care(item)
  }
  static func has(_ words: [String], in label: String) -> Bool {
    let name = " " + Rules.normal(label) + " "
    return words.contains { name.contains(" " + $0 + " ") }
  }
  /// An email, a file or a headline. Its words describe it, so “Build passed” isn't a build button.
  /// Short text can be a button in disguise, so it follows the button rules.
  public static func content(_ role: String, _ label: String) -> Bool {
    let words = Rules.normal(label).split(separator: " ").count
    return ["AXRow", "AXCell", "AXStaticText", "AXHeading"].contains(role) && words >= 5
  }
  /// The same rule for something known only by its description.
  public static func care(label: String) -> Care {
    FullAccess.isOn ? FullAccess.care(label: label) : AskFirst.care(label: label)
  }
  /// Everyday buttons that finish what the user asked for and send nothing. While Swoop works on
  /// a request it may press these without hearing their name.
  public static func routine(_ label: String) -> Bool {
    ["reply", "reply all", "save", "save changes", "save event", "done", "close", "close dialog"]
      .contains(Rules.normal(label))
  }
  /// An address with the scheme it needs. This Mac and the home network rarely have https.
  public static func address(_ text: String) -> URL? {
    let low = text.lowercased()
    if low.hasPrefix("https://") || low.hasPrefix("http://") { return URL(string: text) }
    guard let url = URL(string: "https://" + text), let host = url.host?.lowercased() else { return nil }
    let isNear = host == "localhost" || host.hasSuffix(".localhost") || host.hasSuffix(".local")
      || host.range(of: #"^\d{1,3}(?:\.\d{1,3}){3}$"#, options: .regularExpression) != nil
    return isNear ? URL(string: "http://" + text) : url
  }
  /// Whether a link on screen may be pressed. The user presses any link they like, and so does Swoop
  /// once they let it act freely.
  public static func follows(_ link: URL) -> Bool { Access.allows(.freely) || safeWebsite(link) }
  public static func safeWebsite(_ url: URL) -> Bool {
    if Visitor.isHere, Visitor.isClosed(url) { return false }
    if Access.allows(.freely) {
      // Any page, their own Mac and network included. A name or password in the address is a trick.
      return ["https", "http"].contains(url.scheme?.lowercased()) && url.host?.isEmpty == false && url.user == nil
        && url.password == nil && url.absoluteString.count <= 8000 && clean(url.absoluteString)
    }
    return AskFirst.safeWebsite(url)
  }
  /// A link that puts an installer or a script in Downloads.
  public static func downloads(_ url: URL) -> Bool {
    [
      "dmg", "pkg", "mpkg", "app", "zip", "sh", "command", "mobileconfig", "workflow", "scpt", "exe", "iso", "xip",
    ].contains(url.pathExtension.lowercased())
  }
  public static func decide(
    _ action: SwoopAction, bundle: String, controls: [Control] = [],
    app: AppChoice? = nil, explicit: Bool, quick: Bool
  ) -> Decision {
    if FullAccess.isOn { return FullAccess.decide(action, bundle: bundle, controls: controls, app: app) }
    return AskFirst.decide(action, bundle: bundle, controls: controls, app: app, explicit: explicit, quick: quick)
  }
}
