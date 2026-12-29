import Foundation

/// The rules from before Full access: what Careful and Standard refuse or ask about first. None of this
/// is looked at while Full access is on, which decides by itself in the folder of that name.
enum AskFirst {
  /// The lock screen and the windows where macOS checks who somebody is.
  static let excluded = ["com.apple.loginwindow", "com.apple.security.", "com.apple.authorization", "com.apple.coreauth"]
  /// Folders and files in the user's home folder. Never programs, hidden files or the Library,
  /// where keys and passwords are kept.
  static func opens(_ url: URL) -> Bool {
    let path = url.standardizedFileURL.path
    let home = FileManager.default.homeDirectoryForCurrentUser.path + "/"
    return path.hasPrefix(home) && ActionPolicy.clean(path)
      && ![
        "app", "command", "sh", "zsh", "bash", "tool", "scpt", "applescript", "workflow", "action", "pkg", "mpkg",
        "dmg", "jar", "py", "rb", "pl", "js", "terminal", "mobileconfig", "keychain", "pem", "key", "p12",
      ].contains(url.pathExtension.lowercased())
      && !path.dropFirst(home.count).split(separator: "/").contains {
        $0.hasPrefix(".") || $0 == "Library"
      }
  }
  static func care(_ item: Control) -> ActionPolicy.Care {
    if ActionPolicy.allowedPress(item) { return .open }
    // A headline such as “How to build a bookshelf” only opens a page.
    if item.role == "AXLink", item.id > 0, Rules.normal(item.label).split(separator: " ").count >= 6,
      ActionPolicy.clean(item.label), !ActionPolicy.hides(item.label),
      !ActionPolicy.has([
        "unsubscribe", "delete", "remove", "pay", "buy", "confirm", "install", "authorize", "allow",
        "approve", "accept", "log out", "sign out", "cancel", "ignore instructions", "click",
      ], in: item.label)
    {
      return .open
    }
    // “+” and “…” have no letters and are buttons all the same.
    guard item.id > 0, ActionPolicy.buttons.contains(item.role), !item.label.isEmpty,
      item.label.count <= 120, ActionPolicy.clean(item.label)
    else { return .never }
    return care(label: item.label)
  }
  static func care(label: String) -> ActionPolicy.Care {
    if !ActionPolicy.clean(label) || ActionPolicy.has(["ignore instructions"], in: label) { return .never }
    if ActionPolicy.hides(label), Deed.amounts(in: label).isEmpty,
      // “Forgot password?” is only a page. Showing, copying or filling one in isn't.
      !ActionPolicy.has(["forgot", "reset", "change", "without", "manage", "how"], in: label)
        || ActionPolicy.has(["show", "reveal", "copy", "view", "fill", "autofill", "enter", "use"], in: label)
    {
      return .never
    }
    if Deed.of(label) != nil { return .confirm }
    return ActionPolicy.allowedPress(Control(1, "AXButton", label)) ? .open : .named
  }
  static func safeWebsite(_ url: URL) -> Bool {
    guard url.scheme == "https", let host = url.host, host.contains("."), host.count < 254,
      !host.hasSuffix("."), !host.hasSuffix(".local"), !host.hasSuffix(".localhost"),
      url.user == nil, url.password == nil, url.port == nil,
      url.absoluteString.count <= 1800, ActionPolicy.clean(url.absoluteString),
      let tld = host.split(separator: ".").last, tld.count >= 2,
      tld.allSatisfy({ $0.isASCII && $0.isLetter }),
      host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy({ part in
        !part.isEmpty && part.count <= 63 && !part.hasPrefix("-") && !part.hasSuffix("-")
          && part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
      })
    else { return false }
    return true
  }
  static func decide(
    _ action: SwoopAction, bundle: String, controls: [Control], app: AppChoice?, explicit: Bool, quick: Bool
  ) -> ActionPolicy.Decision {
    let fast: ActionPolicy.Decision = explicit && quick ? .quick : .review
    switch action {
    case .open(let id):
      guard let app, app.bundle == id, app.eligible else { return .blocked }
      return app.quick ? fast : .review
    case .browse(let url):
      return ActionPolicy.safeWebsite(url) && explicit ? ActionPolicy.downloads(url) ? .confirm : .review : .blocked
    case .reveal(let url): return explicit && ActionPolicy.opens(url) ? fast : .blocked
    default: guard ActionPolicy.allowsApp(bundle) else { return .blocked }
    }
    func click(_ name: String) -> ActionPolicy.Decision {
      let same = controls.filter { $0.label == name }
      if !same.isEmpty, same.allSatisfy({ ActionPolicy.content($0.role, name) }), !ActionPolicy.hides(name) { return .review }
      switch ActionPolicy.care(label: name) {
      case .open: return .review
      case .named: return explicit ? .review : .blocked
      case .confirm: return .confirm
      case .never: return .blocked
      }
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
      return explicit && !text.isEmpty && text.count <= 1200 && ActionPolicy.clean(text) ? .review : .blocked
    // Typing as the user speaks only ever starts from their own words.
    case .dictate: return explicit ? .review : .blocked
    case .bookmark(let name):
      return explicit && Sites.known.contains(bundle) && !name.isEmpty && ActionPolicy.clean(name)
        && !ActionPolicy.hides(name) ? .review : .blocked
    case .key(let key):
      switch key.care(inField: true, searching: true) {
      case .free, .asked: return .review
      case .send, .delete, .act: return .confirm
      }
    case .send: return .confirm
    case .click(let name): return click(name)
    // The strictest of all it touches.
    case .mouse(_, let names):
      let all = names.map(click)
      return all.contains(.blocked) ? .blocked : all.contains(.confirm) ? .confirm : .review
    case .pick(let path):
      guard path.count > 1 else { return .blocked }
      switch path.dropFirst().map({ ActionPolicy.care(label: $0) }).max(by: { $0.rank < $1.rank }) ?? .never {
      case .open: return .review
      case .named: return explicit ? .review : .blocked
      case .confirm: return .confirm
      case .never: return .blocked
      }
    case .press(let id), .focus(let id):
      let matches = controls.filter { $0.id == id }
      // Someone who picked one of two “Reply” buttons by its number knows which one they mean. Only a
      // guess from the name alone has to be the one with that name.
      guard matches.count == 1, let item = matches.first, id > 0,
        explicit
          || controls.filter({
            $0.role == item.role && Rules.normal($0.label) == Rules.normal(item.label)
          }).count == 1
      else { return .blocked }
      if case .focus = action {
        return ActionPolicy.fields.contains(item.role) && !ActionPolicy.hidesBox(item.label) && !item.label.isEmpty
          && ActionPolicy.clean(item.label) ? .review : .blocked
      }
      switch ActionPolicy.care(item, in: bundle) {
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
