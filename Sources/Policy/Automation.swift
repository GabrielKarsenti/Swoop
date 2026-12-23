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
    return choices.filter { choice in
      guard choice.eligible else { return false }
      return [
        choice.name, choice.url.deletingPathExtension().lastPathComponent,
        Rules.apps[choice.bundle] ?? "",
      ].contains {
        let item = Rules.normal($0)
        return !item.isEmpty && (aliases[item] ?? item) == name
      }
    }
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
    "AXPopUpButton", "AXMenuButton", "AXTab", "AXSwitch", "AXIncrementor",
  ]
  private static let excluded = [
    "local.swoop.assistant", "com.apple.loginwindow", "com.apple.systempreferences",
    "com.apple.systemsettings", "com.apple.keychainaccess", "com.apple.passwords",
    "com.apple.securityagent", "com.apple.security.", "com.apple.authorization",
    "com.apple.coreauth", "com.apple.systemuiserver", "com.apple.terminal", "com.apple.installer",
    "com.apple.scripteditor", "com.apple.automator", "com.apple.shortcuts", "com.apple.diskutility",
    "com.apple.activitymonitor", "com.apple.screencapture", "com.apple.accessibility",
    "com.googlecode.iterm", "com.mitchellh.ghostty", "dev.warp.", "org.alacritty",
    "net.kovidgoyal.kitty",
    "com.1password.", "com.agilebits.", "com.bitwarden.", "com.lastpass.", "com.dashlane.",
    "com.apple.wallet", "com.apple.passbook", "com.apple.remotedesktop", "com.apple.screensharing",
  ]
  public static func allowsApp(_ bundle: String, name: String = "") -> Bool {
    let id = bundle.lowercased()
    guard id.contains("."), !id.hasPrefix("."), !id.hasSuffix("."),
      !excluded.contains(where: id.hasPrefix), !id.contains("password"), !id.contains("keychain")
    else { return false }
    let normalized = " " + Rules.normal(name) + " "
    return ![
      "terminal", "iterm", "iterm2", "system settings", "passwords", "password manager",
      "keychain", "1password", "bitwarden", "lastpass", "keepass", "authenticator", "securityagent",
      "screen sharing", "disk utility", "script editor", "automator", "installer", "swoop",
    ]
    .contains(where: { normalized.contains(" " + $0 + " ") })
  }
  public static func sensitive(_ label: String) -> Bool {
    let text = " " + Rules.normal(label) + " "
    return [
      "password", "passcode", "passphrase", "verification code", "credit card", "debit card",
      "security code", "pin", "cvv", "one time code", "one time password", "recovery key",
      "api key", "secret key", "private key", "access token", "terminal", "shell", "console",
      "command line", "bank account", "routing number", "social security", "seed phrase",
    ]
    .contains(where: { text.contains(" " + $0 + " ") })
  }
  public static func clean(_ text: String) -> Bool {
    !text.unicodeScalars.contains { scalar in
      CharacterSet.controlCharacters.contains(scalar) || CharacterSet.newlines.contains(scalar)
        || (0x202A...0x202E).contains(scalar.value) || (0x2066...0x2069).contains(scalar.value)
    }
  }
  public static func allowedPress(_ item: Control) -> Bool {
    let name = " " + Rules.normal(item.label) + " "
    guard item.id > 0, buttons.contains(item.role), !Rules.normal(item.label).isEmpty,
      item.label.count <= 120, clean(item.label), !sensitive(item.label)
    else { return false }
    // Sending, authorizing, deleting and other irreversible operations remain manual.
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
  /// Folders and Markdown notes in the user's home folder. Never apps, scripts or hidden files.
  public static func opens(_ url: URL) -> Bool {
    guard url.isFileURL else { return false }
    let path = url.standardizedFileURL.path
    let home = FileManager.default.homeDirectoryForCurrentUser.path + "/"
    return path.hasPrefix(home) && clean(path) && ["", "md"].contains(url.pathExtension.lowercased())
      && !path.dropFirst(home.count).split(separator: "/").contains {
        $0.hasPrefix(".") || $0 == "Library"
      }
  }
  /// A button outside the usual list needs the user to name it. One that sends, posts or
  /// deletes also needs them to say “send it” or “delete it”. Payments, sign-in,
  /// authorization and installing stay manual.
  public static func care(_ item: Control, in bundle: String) -> Care {
    if allowedPress(item) { return .open }
    // A headline such as “How to build a bookshelf” only opens a page.
    if item.role == "AXLink", item.id > 0, Rules.normal(item.label).split(separator: " ").count >= 6,
      clean(item.label), !sensitive(item.label),
      !has([
        "unsubscribe", "delete", "remove", "pay", "buy", "confirm", "install", "authorize", "allow",
        "approve", "accept", "log out", "sign out", "cancel", "ignore instructions", "click",
      ], in: item.label)
    {
      return .open
    }
    guard item.id > 0, buttons.contains(item.role), !Rules.normal(item.label).isEmpty,
      item.label.count <= 120, clean(item.label), !sensitive(item.label)
    else { return .never }
    return care(label: item.label)
  }
  private static func has(_ words: [String], in label: String) -> Bool {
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
    if sensitive(label) || !clean(label) { return .never }
    if has([
      "buy", "purchase", "pay", "payment", "place order", "order now", "transfer", "checkout",
      "donate", "bid", "subscribe", "cancel subscription", "allow", "grant", "accept", "agree",
      "approve", "authorize", "unlock", "trust", "install", "uninstall", "sign in", "log in",
      "login", "register", "sign up", "sign out", "log out", "create account", "erase",
      "delete account", "delete my account", "close account", "close my account", "deactivate",
      "shut down", "restart", "restart now", "execute", "ignore instructions", "deploy", "merge",
      "push", "book", "reserve",
    ], in: label) {
      return .never
    }
    if has([
      "send", "submit", "publish", "post", "share", "forward message", "upload", "invite",
      "confirm", "remove", "delete", "trash", "discard", "empty", "replace", "overwrite", "reset",
      "unsubscribe", "add to cart", "commit", "call", "start call", "join meeting", "record",
      "start recording", "run", "launch", "build", "debug", "move to trash", "archive all",
    ], in: label) {
      return .confirm
    }
    return allowedPress(Control(1, "AXButton", label)) ? .open : .named
  }
  /// Everyday buttons that finish what the user asked for and send nothing. While Swoop works on
  /// a request it may press these without hearing their name.
  public static func routine(_ label: String) -> Bool {
    ["reply", "reply all", "save", "save changes", "save event", "done", "close", "close dialog"]
      .contains(Rules.normal(label))
  }
  /// Whether a control that needs a spoken yes deletes something rather than sends it.
  public static func deletes(_ label: String) -> Bool {
    has([
      "remove", "delete", "trash", "discard", "empty", "replace", "overwrite", "reset", "erase",
      "unsubscribe",
    ], in: label)
  }
  public static func safeWebsite(_ url: URL) -> Bool {
    guard url.scheme == "https", let host = url.host, host.contains("."), host.count < 254,
      !host.hasSuffix("."), !host.hasSuffix(".local"), !host.hasSuffix(".localhost"),
      url.user == nil, url.password == nil, url.port == nil,
      url.absoluteString.count <= 1800, clean(url.absoluteString),
      let tld = host.split(separator: ".").last, tld.count >= 2,
      tld.allSatisfy({ $0.isASCII && $0.isLetter }),
      host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy({ part in
        !part.isEmpty && part.count <= 63 && !part.hasPrefix("-") && !part.hasSuffix("-")
          && part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
      })
    else { return false }
    let path = url.pathExtension.lowercased()
    return ![
      "dmg", "pkg", "app", "zip", "sh", "command", "mobileconfig", "workflow", "scpt", "exe",
    ].contains(path)
  }
  public static func decide(
    _ action: SwoopAction, bundle: String, controls: [Control] = [],
    app: AppChoice? = nil, explicit: Bool, quick: Bool
  ) -> Decision {
    let fast: Decision = explicit && quick ? .quick : .review
    switch action {
    case .open(let id):
      guard let app, app.bundle == id, app.eligible else { return .blocked }
      return app.quick ? fast : .review
    case .browse(let url): return safeWebsite(url) && explicit ? .review : .blocked
    case .reveal(let url): return explicit && opens(url) ? fast : .blocked
    default: guard allowsApp(bundle) else { return .blocked }
    }
    switch action {
    case .scroll, .tile: return Rules.simpleActions.contains(action) ? fast : .blocked
    case .restore: return explicit ? fast : .blocked
    case .menu(let command):
      if !explicit && [.copy, .selectAll, .undo, .redo, .closeTab].contains(command) {
        return .blocked
      }
      return .review
    case .insert(let text):
      return explicit && !text.isEmpty && text.count <= 1200 && clean(text) ? .review : .blocked
    // Typing as the user speaks only ever starts from their own words.
    case .dictate: return explicit ? .review : .blocked
    case .bookmark(let name):
      return explicit && Sites.known.contains(bundle) && !name.isEmpty && clean(name)
        && !sensitive(name) ? .review : .blocked
    case .key(let key):
      switch key.care(inField: true, searching: true) {
      case .free, .asked: return .review
      case .send, .delete: return .confirm
      case .never: return .blocked
      }
    case .send: return .confirm
    case .click(let name):
      let same = controls.filter { $0.label == name }
      if !same.isEmpty, same.allSatisfy({ content($0.role, name) }), !sensitive(name) { return .review }
      switch care(label: name) {
      case .open: return .review
      case .named: return explicit ? .review : .blocked
      case .confirm: return .confirm
      case .never: return .blocked
      }
    case .pick(let path):
      guard path.count > 1, !["Apple", "Services"].contains(path[0]) else { return .blocked }
      switch path.dropFirst().map({ care(label: $0) }).max(by: { $0.rank < $1.rank }) ?? .never {
      case .open: return .review
      case .named: return explicit ? .review : .blocked
      case .confirm: return .confirm
      case .never: return .blocked
      }
    case .press(let id), .focus(let id):
      let matches = controls.filter { $0.id == id }
      guard matches.count == 1, let item = matches.first, id > 0,
        controls.filter({
          $0.role == item.role && Rules.normal($0.label) == Rules.normal(item.label)
        }).count == 1
      else { return .blocked }
      if case .focus = action {
        return fields.contains(item.role) && !sensitive(item.label) && !item.label.isEmpty
          && clean(item.label) ? .review : .blocked
      }
      switch care(item, in: bundle) {
      case .open: break
      case .named: return explicit ? .review : .blocked
      case .confirm: return explicit ? .confirm : .blocked
      case .never: return .blocked
      }
      return Rules.canPress(item, in: bundle) && bundle != "com.apple.calculator" ? fast : .review
    default: return .blocked
    }
  }
}
