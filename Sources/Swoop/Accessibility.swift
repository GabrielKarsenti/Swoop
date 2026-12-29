import AppKit
import ApplicationServices
import Policy
import os

extension AXUIElement {
  func attr(_ key: String) -> CFTypeRef? {
    var result: CFTypeRef?
    guard AXUIElementCopyAttributeValue(self, key as CFString, &result) == .success else {
      return nil
    }
    return result
  }
  func text(_ key: String) -> String { attr(key) as? String ?? "" }
  func element(_ key: String) -> AXUIElement? {
    guard let v = attr(key), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
    return (v as! AXUIElement)
  }
  func value<T>(_ key: String, _ type: AXValueType, _ fallback: T) -> T? {
    guard let v = attr(key), CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
    var copy = fallback
    guard withUnsafeMutablePointer(to: &copy, { AXValueGetValue(v as! AXValue, type, $0) }) else {
      return nil
    }
    return copy
  }
  var bounds: CGRect? {
    guard let p = value("AXPosition", .cgPoint, CGPoint.zero),
      let s = value("AXSize", .cgSize, CGSize.zero), s.width > 0, s.height > 0
    else { return nil }
    return CGRect(origin: p, size: s)
  }
  var label: String {
    for key in ["AXTitle", "AXDescription", "AXHelp", "AXPlaceholderValue"] {
      let s = ActionPolicy.tidy(text(key))
      if !s.isEmpty { return String(s.prefix(120)) }
    }
    if ["AXStaticText", "AXHeading"].contains(text("AXRole")) {
      return String(ActionPolicy.tidy(String(text("AXValue").prefix(400))).prefix(120))
    }
    return Self.namedBeside(text("AXRole"), attr("AXTitleUIElement"))
  }
  /// The words next to a control that has no name of its own. Every switch in System Settings is like that.
  static func namedBeside(_ role: String, _ other: AnyObject?) -> String {
    guard role == "AXSlider" || ActionPolicy.buttons.contains(role) || ActionPolicy.fields.contains(role),
      let other, CFGetTypeID(other) == AXUIElementGetTypeID()
    else { return "" }
    let words = other as! AXUIElement
    guard ["AXStaticText", "AXHeading"].contains(words.text("AXRole")) else { return "" }
    let value = ActionPolicy.tidy(String(words.text("AXValue").prefix(400)))
    return String((value.isEmpty ? ActionPolicy.tidy(words.text("AXTitle")) : value).prefix(120))
  }
  func setRect(_ rect: CGRect) throws {
    var size = rect.size
    var pos = rect.origin
    guard let s = AXValueCreate(.cgSize, &size), let p = AXValueCreate(.cgPoint, &pos) else {
      throw Problem("Invalid window size.")
    }
    _ = AXUIElementSetAttributeValue(self, "AXSize" as CFString, s)
    guard AXUIElementSetAttributeValue(self, "AXPosition" as CFString, p) == .success else {
      throw Problem("That window can’t be moved.")
    }
    _ = AXUIElementSetAttributeValue(self, "AXSize" as CFString, s)
  }
}

/// What a scan needs to know about one element, asked for in a single call instead of up to
/// a dozen. Values of text fields are not among them.
struct Glimpse {
  private static let keys = [
    "AXRole", "AXTitle", "AXDescription", "AXHelp", "AXPlaceholderValue", "AXPosition", "AXSize",
    "AXHidden", "AXURL", "AXVisibleChildren", "AXVisibleRows", "AXHeader", "AXTitleUIElement",
  ]
  private let element: AXUIElement
  private var values = [String: CFTypeRef]()
  init(_ element: AXUIElement) {
    self.element = element
    var result: CFArray?
    if AXUIElementCopyMultipleAttributeValues(element, Self.keys as CFArray, [], &result) == .success,
      let all = result as? [CFTypeRef], all.count == Self.keys.count
    {
      // A detail the element doesn't have comes back as an error value, which no cast accepts.
      for (key, value) in zip(Self.keys, all) { values[key] = value }
    } else {
      for key in Self.keys { values[key] = element.attr(key) }
    }
  }
  private func text(_ key: String) -> String { values[key] as? String ?? "" }
  private func value<T>(_ key: String, _ type: AXValueType, _ fallback: T) -> T? {
    guard let v = values[key], CFGetTypeID(v) == AXValueGetTypeID(),
      AXValueGetType(v as! AXValue) == type
    else { return nil }
    var copy = fallback
    return withUnsafeMutablePointer(to: &copy) { AXValueGetValue(v as! AXValue, type, $0) } ? copy : nil
  }
  var role: String { text("AXRole") }
  var url: URL? { values["AXURL"] as? URL }
  var hidden: Bool { values["AXHidden"] as? Bool == true }
  var bounds: CGRect? {
    guard let p = value("AXPosition", .cgPoint, CGPoint.zero),
      let s = value("AXSize", .cgSize, CGSize.zero), s.width > 0, s.height > 0
    else { return nil }
    return CGRect(origin: p, size: s)
  }
  /// The same words as `AXUIElement.label`.
  var label: String {
    for key in ["AXTitle", "AXDescription", "AXHelp", "AXPlaceholderValue"] {
      let s = ActionPolicy.tidy(text(key))
      if !s.isEmpty { return String(s.prefix(120)) }
    }
    return ["AXStaticText", "AXHeading"].contains(role)
      ? String(ActionPolicy.tidy(String(element.text("AXValue").prefix(400))).prefix(120))
      : AXUIElement.namedBeside(role, values["AXTitleUIElement"])
  }
  var children: [AXUIElement] {
    // A folder or a long list describes every row it has. Only the ones in view matter.
    if ["AXOutline", "AXTable"].contains(role), let rows = values["AXVisibleRows"] as? [AXUIElement], !rows.isEmpty {
      if let header = values["AXHeader"], CFGetTypeID(header) == AXUIElementGetTypeID() {
        return [header as! AXUIElement] + rows
      }
      return rows
    }
    let visible = values["AXVisibleChildren"] as? [AXUIElement] ?? []
    return visible.isEmpty ? (element.attr("AXChildren") as? [AXUIElement] ?? []) : visible
  }
}

extension AXUIElement {
  /// What this app shows at a point on screen.
  func element(at point: CGPoint) -> AXUIElement? {
    var found: AXUIElement?
    guard
      AXUIElementCopyElementAtPosition(self, Float(point.x), Float(point.y), &found) == .success
    else { return nil }
    return found
  }
  /// That request makes browsers animate window moves, so pause it while moving one.
  func steady(_ move: () throws -> Void) rethrows {
    let key = "AXEnhancedUserInterface" as CFString
    let enhanced = attr(key as String) as? Bool == true
    if enhanced { _ = AXUIElementSetAttributeValue(self, key, kCFBooleanFalse) }
    defer { if enhanced { _ = AXUIElementSetAttributeValue(self, key, kCFBooleanTrue) } }
    try move()
  }
  var process: pid_t? {
    var pid: pid_t = 0
    return AXUIElementGetPid(self, &pid) == .success ? pid : nil
  }
  /// Safari, Mail and others draw pages in a second process, whose controls carry that one's number.
  /// Their window still belongs to the app.
  func isPart(of target: Target) -> Bool {
    process == target.pid || element("AXWindow")?.process == target.pid
  }
  func settable(_ key: String) -> Bool {
    var writable: DarwinBoolean = false
    return AXUIElementIsAttributeSettable(self, key as CFString, &writable) == .success
      && writable.boolValue
  }
  var pressable: Bool {
    var actions: CFArray?
    return AXUIElementCopyActionNames(self, &actions) == .success
      && (actions as? [String])?.contains(kAXPressAction as String) == true
  }
  /// A password box Swoop has to leave alone.
  var offHands: Bool { !Access.allows(.passwordBoxes) && protectedField }
  var protectedField: Bool {
    if Filled.has(self) { return true }
    let role = text("AXRole")
    let detail = text("AXSubrole").lowercased()
    if role == "AXSecureTextField" || detail.contains("secure") || detail.contains("password")
      || attr("AXProtectedContent") as? Bool == true
    {
      return true
    }
    if ActionPolicy.fields.contains(role) {
      return ActionPolicy.secret(
        label + " " + text("AXIdentifier") + " " + text("AXPlaceholderValue"))
    }
    return false
  }
  /// The dialog or sheet this is in, on a page or in an app.
  var dialog: AXUIElement? {
    var node = element("AXParent")
    for _ in 0..<24 {
      guard let parent = node else { return nil }
      let role = parent.text("AXRole")
      let kind = parent.text("AXSubrole")
      if role == "AXSheet" || kind.contains("Dialog") { return parent }
      if role == "AXWindow" { return parent.attr("AXModal") as? Bool == true ? parent : nil }
      node = parent.element("AXParent")
    }
    return nil
  }
  /// The words in it, such as “Delete this note?”.
  var message: String {
    var queue = [self]
    var words = [String]()
    var pos = 0
    while pos < queue.count, pos < 160, words.count < 24 {
      let node = queue[pos]
      pos += 1
      let role = node.text("AXRole")
      if ActionPolicy.fields.contains(role) || ActionPolicy.buttons.contains(role) { continue }
      if ["AXStaticText", "AXHeading"].contains(role) { words.append(node.label) }
      queue += (node.attr("AXChildren") as? [AXUIElement] ?? []).prefix(40)
    }
    return String(words.joined(separator: " ").prefix(600))
  }
  /// A dialog that asks for a password has a box for it.
  var hasPasswordBox: Bool {
    var (queue, pos) = ([self], 0)
    while pos < queue.count, pos < 160 {
      let node = queue[pos]
      pos += 1
      if node.text("AXRole") == "AXSecureTextField" || node.text("AXSubrole") == "AXSecureTextField" { return true }
      queue += (node.attr("AXChildren") as? [AXUIElement] ?? []).prefix(40)
    }
    return false
  }
  func belongs(to window: AXUIElement) -> Bool {
    if let owner = element("AXWindow"), CFEqual(owner, window) { return true }
    var parent = element("AXParent")
    for _ in 0..<32 {
      guard let current = parent else { return false }
      if CFEqual(current, window) { return true }
      parent = current.element("AXParent")
    }
    return false
  }
}

struct Target {
  let pid: pid_t
  let bundle: String
  let name: String
  let regular: Bool
  /// macOS itself is asking. Swoop answers only when the user turned that on and their words ask for it.
  let asks: Bool
  /// It says it is macOS and isn't, so it may be after the password.
  private let poses: Bool
  /// It stays behind the front app. Only direct presses work there, since keys and clicks go to the front.
  var behind = false
  init?(_ app: NSRunningApplication?) {
    guard let app, let id = app.bundleIdentifier, app.processIdentifier != getpid(),
      !app.isTerminated
    else { return nil }
    pid = app.processIdentifier
    #if LAB
      bundle = Lab.alias(id)
    #else
      bundle = id
    #endif
    var isMacs = app.bundleURL?.resolvingSymlinksInPath().path.hasPrefix("/System/Library/") == true
    #if LAB
      if bundle != id { isMacs = true }
    #endif
    asks = ActionPolicy.asks(bundle) && isMacs
    poses = ActionPolicy.asks(bundle) && !isMacs
    name = asks ? "macOS" : app.localizedName ?? id
    regular = app.activationPolicy == .regular
  }
  var eligible: Bool {
    !poses && (regular || asks || Access.allows(.freely)) && ActionPolicy.allowsApp(bundle, name: name)
  }
  /// Whether Swoop may learn names, habits and layouts here. Never in password apps or macOS's own windows.
  var teaches: Bool { eligible && !asks && !ActionPolicy.holdsPasswords(bundle, name: name) }
  var valid: Bool {
    guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated,
      Target(app)?.bundle == bundle
    else { return false }
    if behind { return true }
    let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
    return front == pid || front == getpid()
  }
  var app: AXUIElement {
    let ax = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(ax, 0.20)
    return ax
  }
  private static let engines = OSAllocatedUnfairLock(initialState: [String: Bool]())
  /// Browsers and Electron apps such as Claude and ChatGPT draw web pages. Their text boxes
  /// take key events, not direct edits.
  var web: Bool {
    if Sites.known.contains(bundle) { return true }
    if let known = Self.engines.withLock({ $0[bundle] }) { return known }
    let folder = NSRunningApplication(processIdentifier: pid)?.bundleURL?
      .appendingPathComponent("Contents/Frameworks")
    let found = ["Electron Framework.framework", "Chromium Embedded Framework.framework", "Codex Framework.framework"].contains {
      name in
      folder.map { FileManager.default.fileExists(atPath: $0.appendingPathComponent(name).path) }
        == true
    }
    Self.engines.withLock { $0[bundle] = found }
    return found
  }
  private static let woken = OSAllocatedUnfairLock(initialState: Set<pid_t>())
  /// Ask a browser or Electron app to describe its page. Others ignore the request.
  func wake() {
    guard Self.woken.withLock({ $0.insert(pid).inserted }) else { return }
    let key = Sites.chromium.contains(bundle) ? "AXEnhancedUserInterface" : "AXManualAccessibility"
    if AXUIElementSetAttributeValue(app, key as CFString, kCFBooleanTrue) == .success {
      Thread.sleep(forTimeInterval: 0.6)
    }
  }
  func steady(_ move: () throws -> Void) rethrows { try app.steady(move) }
  /// Running, but with no window to work in.
  var windowless: Bool {
    guard let windows = app.attr("AXWindows") as? [AXUIElement] else { return false }
    return windows.isEmpty && app.element("AXFocusedWindow") == nil
  }
  /// The app was opened moments ago and has no window yet.
  var starting: Bool {
    guard let date = NSRunningApplication(processIdentifier: pid)?.launchDate, -date.timeIntervalSinceNow < 20 else { return false }
    return app.element("AXFocusedWindow") == nil && app.element("AXMainWindow") == nil
  }
  func window() throws -> AXUIElement {
    guard eligible, valid else { throw Problem("Select a supported app window first.") }
    guard AXIsProcessTrusted() else { throw Problem("Enable Accessibility in Permissions.") }
    let ax = app
    if ax.element("AXFocusedUIElement")?.offHands == true {
      throw Problem("A password box has the cursor. Fill it in yourself, then ask me to go on.")
    }
    // A permission pop-up is in front without saying that its window is.
    let only = asks ? (ax.attr("AXWindows") as? [AXUIElement])?.first : nil
    guard let win = ax.element("AXFocusedWindow") ?? ax.element("AXMainWindow") ?? only,
      win.process == pid, ["AXWindow", "AXSheet"].contains(win.text("AXRole")),
      win.attr("AXMinimized") as? Bool != true, win.bounds != nil
    else { throw Problem("I don’t see an open window in " + name + ".") }
    return win
  }
}

struct Found {
  let info: Control
  let element: AXUIElement
  var rect: CGRect
  let link: URL?
  /// The app doesn't name this control. The name comes from the picture memory.
  var borrowed = false
  /// It is in a menu that is open, which lies outside the window.
  var inMenu = false
  func canPress(in bundle: String) -> Bool {
    ActionPolicy.care(info, in: bundle) != .never && element.pressable
  }
}

struct ViewState {
  let target: Target
  let window: AXUIElement
  let entries: [Found]
  let frame: CGRect
  /// The web page in this window, if there is one.
  private(set) var page: URL?
  /// Words on that page below the visible part, in reading order.
  private(set) var below = [String]()
  /// Whether that page has finished loading.
  private(set) var loaded = true
  private let identity: Int
  static let unnamed = "Text box"
  var controls: [Control] { entries.map(\.info) }
  /// Everything it says, in order.
  var lines: [String] { entries.map(\.info.label) }
  /// A number that changes when what is shown changes. Holds no words.
  var mark: Int {
    var hash = Hasher()
    hash.combine(page)
    hash.combine(entries.count)
    for entry in entries {
      hash.combine(entry.info.label)
      hash.combine(Int(entry.rect.minY))
    }
    return hash.finalize()
  }
  static func fingerprint(_ win: AXUIElement) -> Int {
    // Catch tab/document changes without storing titles, paths or document URLs.
    var hash = Hasher()
    hash.combine(win.text("AXTitle"))
    hash.combine(win.text("AXDocument"))
    hash.combine(win.text("AXIdentifier"))
    return hash.finalize()
  }
  /// A window with one control that was already found, so nothing else is read. `known` is its
  /// name in the picture memory, for one the app doesn't name.
  init(_ target: Target, only el: AXUIElement, known: String? = nil) throws {
    self.target = target
    window = try target.window()
    identity = Self.fingerprint(window)
    guard let rect = window.bounds, let bounds = el.bounds, rect.intersects(bounds) else {
      throw Problem("Window geometry unavailable.")
    }
    frame = rect
    let role = el.text("AXRole")
    let field = ActionPolicy.fields.contains(role)
    let own = el.label
    let name = own.isEmpty ? known ?? (field ? Self.unnamed : "") : own
    guard field || ActionPolicy.buttons.contains(role), !name.isEmpty, ActionPolicy.clean(name),
      ActionPolicy.fields.contains(role) ? !ActionPolicy.hidesBox(name) : !ActionPolicy.hides(name), !el.offHands
    else { throw Problem("That control changed.") }
    let item = Found(
      info: Control(1, role, name), element: el, rect: bounds,
      link: role == "AXLink" ? el.attr("AXURL") as? URL : nil, borrowed: own.isEmpty && known != nil)
    entries = [item]
    try validate(item)
  }
  init(_ target: Target, scan: Bool = true, budget: Double = 3.2) throws {
    self.target = target
    let win = try target.window()
    window = win
    identity = Self.fingerprint(win)
    guard let rect = win.bounds else { throw Problem("Window geometry unavailable.") }
    frame = rect
    var interactive = [Found]()
    var labels = [Found]()
    // What the picture memory says is where, for buttons the app leaves unnamed.
    let album = Album.look(target.bundle)
    var site: Look?
    var paper = CGRect.null
    let start = ProcessInfo.processInfo.systemUptime
    if scan {
      target.wake()
      // An open menu takes every click until it is closed, so what is in it comes first.
      for item in Self.openMenu(of: target) {
        let node = Glimpse(item)
        guard ActionPolicy.clean(node.label), !node.label.isEmpty, ActionPolicy.care(label: node.label) != .never, let bounds = node.bounds,
          bounds.width > 1, item.attr("AXEnabled") as? Bool != false
        else { continue }
        interactive.append(Found(info: Control(0, node.role, node.label), element: item, rect: bounds, link: nil, inMenu: true))
      }
      // A sheet has to be answered before anything under it works.
      var queue = [Self.sheet(on: win) ?? win]
      var seen = Set<AXUIElement>()
      var pos = 0
      while pos < queue.count, pos < 6000, interactive.count < 500,
        ProcessInfo.processInfo.systemUptime - start < budget
      {
        try Task.checkCancellation()
        let el = queue[pos]
        pos += 1
        guard seen.insert(el).inserted else { continue }
        let node = Glimpse(el)
        let role = node.role
        let field = ActionPolicy.fields.contains(role)
        if role == "AXSecureTextField" || field && el.offHands {
          // That there is one, and whether it is filled in. Never what is in it.
          if let bounds = node.bounds, rect.intersects(bounds), !node.hidden, labels.count < 320 {
            let note = "Password box, " + ((el.length ?? 0) > 0 ? "filled in" : "empty") + ". Only the user can fill it in"
            labels.append(Found(info: Control(0, "AXStaticText", note), element: el, rect: bounds, link: nil))
          }
          continue
        }
        // The menus of the app itself are always there, also closed ones. One that a page draws is only there while it is open.
        guard role != "AXMenuBar", role != "AXMenu" || el.attr("AXDOMClassList") != nil else { continue }
        if role == "AXWebArea", page == nil {
          page = node.url
          // Claude, ChatGPT and Obsidian are pages through and through, so only browsers count.
          if Sites.known.contains(target.bundle) {
            site = node.url.flatMap(Sites.title).flatMap { Album.look($0) }
            paper = node.bounds ?? .null
          }
          loaded = el.attr("AXLoaded") as? Bool ?? true
        }
        let active = field || ActionPolicy.buttons.contains(role)
        if active
          || (labels.count < 320
            && ["AXStaticText", "AXHeading", "AXImage", "AXRow", "AXCell", "AXSlider"].contains(role))
        {
          let label = node.label
          var name = label
          var borrowed = false
          if label.isEmpty, active {
            if album != nil || site != nil, let bounds = node.bounds {
              let middle = CGPoint(x: bounds.midX, y: bounds.midY)
              let known = paper.contains(middle)
                ? site?.name(at: middle, in: paper) : album?.name(at: middle, in: rect)
              if let known, known != Look.box { (name, borrowed) = (known, true) }
            }
            if name.isEmpty, field { name = Self.unnamed }
          }
          if !name.isEmpty, ActionPolicy.clean(name), field ? !ActionPolicy.hidesBox(name) : active ? ActionPolicy.care(label: name) != .never : !ActionPolicy.hides(name),
            let bounds = node.bounds, rect.intersects(bounds), !node.hidden
          {
            let link = role == "AXLink" ? node.url : nil
            let entry = Found(info: Control(0, role, name), element: el, rect: bounds, link: link, borrowed: borrowed)
            if active { interactive.append(entry) } else { labels.append(entry) }
          } else if page != nil, ["AXStaticText", "AXHeading"].contains(role), below.count < 160,
            name.count > 2, ActionPolicy.clean(name), !ActionPolicy.hides(name), !node.hidden,
            let bounds = node.bounds, bounds.minY >= rect.maxY, bounds.midX > rect.minX, bounds.midX < rect.maxX
          {
            below.append(name)
          }
        }
        // Traverse browser accessibility trees, without reading text field values or
        // descending into a field's private text children.
        if field { continue }
        queue.append(contentsOf: node.children.prefix(min(200, max(0, 7000 - queue.count))))
      }
    }
    entries = (interactive + labels).enumerated().map { n, item in
      Found(
        info: Control(n + 1, item.info.role, item.info.label), element: item.element,
        rect: item.rect, link: item.link, borrowed: item.borrowed, inMenu: item.inMenu)
    }
    try validate()
  }
  /// The entries of a menu that is open, such as after a right click. The last one that opened comes first.
  static func openMenu(of target: Target) -> [AXUIElement] {
    guard !target.behind, let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
    else { return [] }
    var menus = [AXUIElement]()
    for window in windows where window[kCGWindowOwnerPID as String] as? pid_t == target.pid && window[kCGWindowLayer as String] as? Int == Int(CGWindowLevelForKey(.popUpMenuWindow)) {
      guard let box = window[kCGWindowBounds as String] as? NSDictionary, let rect = CGRect(dictionaryRepresentation: box) else { continue }
      // A line between two entries answers nothing, so a few spots are tried.
      for share in [0.5, 0.35, 0.65, 0.15] {
        var node = target.app.element(at: CGPoint(x: rect.midX, y: rect.minY + rect.height * share))
        for _ in 0..<4 {
          guard let current = node, current.text("AXRole") != "AXMenu" else { break }
          node = current.element("AXParent")
        }
        if let menu = node, menu.text("AXRole") == "AXMenu" {
          if !menus.contains(where: { CFEqual($0, menu) }) { menus.append(menu) }
          break
        }
      }
    }
    return menus.flatMap { ($0.attr("AXChildren") as? [AXUIElement] ?? []).prefix(120) }.filter { $0.text("AXRole") == "AXMenuItem" }
  }
  /// The sheet hanging from a window, such as “Save changes?”.
  static func sheet(on win: AXUIElement) -> AXUIElement? {
    if let sheet = (win.attr("AXSheets") as? [AXUIElement])?.last { return sheet }
    return (win.attr("AXChildren") as? [AXUIElement])?.last { $0.text("AXRole") == "AXSheet" }
  }
  func validate(_ item: Found? = nil, matchFrame: Bool = true) throws {
    guard CFEqual(try target.window(), window), Self.fingerprint(window) == identity,
      !matchFrame || window.bounds == frame
    else { throw Problem("The window changed. Ask again.") }
    if let item {
      guard item.element.isPart(of: target), item.element.text("AXRole") == item.info.role,
        item.element.label == item.info.label
          || ((item.info.label == Self.unnamed || item.borrowed) && item.element.label.isEmpty), item.inMenu || item.element.belongs(to: window),
        !item.element.offHands,
        item.element.bounds == item.rect, item.element.attr("AXEnabled") as? Bool != false,
        item.element.attr("AXHidden") as? Bool != true, item.inMenu || frame.intersects(item.rect),
        item.info.role != "AXLink" || (item.element.attr("AXURL") as? URL) == item.link
      else { throw Problem("That control moved or changed. Ask again.") }
    }
  }

  func menuItem(_ operation: MenuOperation) throws -> AXUIElement {
    try validate()
    guard let bar = target.app.element("AXMenuBar"),
      let roots = bar.attr("AXChildren") as? [AXUIElement]
    else {
      throw Problem("This app doesn’t expose a menu bar.")
    }
    let rootsForItem = roots.filter { operation.roots.contains($0.text("AXTitle")) }
    var matches = [AXUIElement]()
    for root in rootsForItem {
      var queue = root.attr("AXChildren") as? [AXUIElement] ?? []
      var pos = 0
      while pos < queue.count && pos < 140 {
        let item = queue[pos]
        pos += 1
        let name = item.text("AXTitle")
        let role = item.text("AXRole")
        if role == "AXMenuItem", operation.titles.contains(name),
          item.process == target.pid, item.attr("AXEnabled") as? Bool != false, item.pressable,
          (item.attr("AXChildren") as? [AXUIElement] ?? []).isEmpty
        {
          matches.append(item)
        }
        if role == "AXMenu" || (operation == .find && name == "Find") || name == "Zoom" {
          queue.append(contentsOf: (item.attr("AXChildren") as? [AXUIElement] ?? []).prefix(140))
        }
      }
    }
    guard matches.count == 1, let item = matches.first else {
      throw Problem("No unique enabled “" + operation.rawValue + "” menu item.")
    }
    return item
  }
}

/// Binding for explicit text edits. Never pastes through the system clipboard,
/// sends Return, or replaces the entire value when selected-text editing is unavailable.
struct TextSelection {
  let field: AXUIElement
  let label: String
  let range: CFRange
  private let digest: Int
  var replacing: Bool { range.length > 0 }
  init(_ state: ViewState, writable: Bool) throws {
    try state.validate()
    guard let field = state.target.app.element("AXFocusedUIElement"),
      field.isPart(of: state.target),
      field.belongs(to: state.window), !field.offHands,
      ActionPolicy.fields.contains(field.text("AXRole")), field.attr("AXEnabled") as? Bool != false,
      !writable || field.settable("AXSelectedText"),
      let range = field.value("AXSelectedTextRange", .cfRange, CFRange()),
      range.location >= 0, range.length >= 0, range.length <= 6000
    else { throw Problem("Choose an editable, nonsecure text field first.") }
    self.field = field
    self.range = range
    label = field.label.isEmpty ? "focused field" : field.label
    digest = Self.fingerprint(field)
  }
  private static func fingerprint(_ field: AXUIElement) -> Int {
    var hash = Hasher()
    hash.combine(field.text("AXSelectedText"))
    hash.combine(field.attr("AXNumberOfCharacters") as? Int)
    hash.combine(field.text("AXIdentifier"))
    if let cursor = field.value("AXSelectedTextRange", .cfRange, CFRange()), cursor.location > 0 {
      let count = min(cursor.location, 48)
      var before = CFRange(location: cursor.location - count, length: count)
      var context: CFTypeRef?
      if let value = AXValueCreate(.cfRange, &before),
        AXUIElementCopyParameterizedAttributeValue(
          field, "AXStringForRange" as CFString, value, &context) == .success
      {
        hash.combine(context as? String)
      }
    }
    return hash.finalize()
  }
  func validate(_ state: ViewState) throws {
    let current = try TextSelection(state, writable: true)
    guard CFEqual(current.field, field), current.label == label,
      range.location == current.range.location, range.length == current.range.length,
      digest == current.digest
    else { throw Problem("The field or selection changed. Ask again.") }
  }
  func read() throws -> String {
    let selected = field.text("AXSelectedText")
    guard replacing, !selected.isEmpty, selected.utf16.count == range.length else {
      throw Problem("Select up to 6,000 characters first.")
    }
    return selected
  }
}

extension ViewState {
  func readSelection() throws -> String {
    try validate()
    guard let field = target.app.element("AXFocusedUIElement"), field.isPart(of: target),
      field.belongs(to: window), !field.protectedField,
      let text = field.attr("AXSelectedText") as? String, !text.isEmpty, text.count <= 6000
    else { throw Problem("Select up to 6,000 characters in an accessible document.") }
    return text
  }
}
