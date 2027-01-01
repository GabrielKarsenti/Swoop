import AppKit
import Policy

/// Finds the questions ChatGPT and macOS ask, without bringing them to the front. It only reads, and it
/// presses a button only when `Overseer` says so.
enum Asking {
  struct Found: @unchecked Sendable {
    let question: Approval.Question
    let buttons: [AXUIElement]
    /// Tells one question from the next.
    var key: Int {
      var hash = Hasher()
      hash.combine(question.text)
      hash.combine(question.buttons)
      return hash.finalize()
    }
  }
  /// Words that a yes begins with. Asking for these is one call to the app, instead of reading all of its window.
  private static let starts = ["allow", "approve", "yes", "run", "accept"]

  // MARK: ChatGPT

  /// Whether its window can be read. A page that was covered since before Swoop looked for the first time says
  /// nothing until it was on the screen once, and macOS may not even list a window on another Space.
  enum Sight: Sendable { case none, seen, covered, away }
  /// Questions in ChatGPT's own page. Nothing inside a page within it counts, such as a widget or a website,
  /// since anybody could have made that.
  static func chatGPT(_ bundle: String = "com.openai.codex", only: pid_t? = nil) -> (found: [Found], sight: Sight) {
    guard AXIsProcessTrusted() else { return ([], .none) }
    var found = [Found]()
    var sight = Sight.none
    for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundle) where only == nil || only == app.processIdentifier {
      guard let target = Target(app) else { continue }
      target.wake()
      let main = target.app
      AXUIElementSetMessagingTimeout(main, 0.5)
      let all = windows(of: main).prefix(6)
      if all.isEmpty, sight == .none, hasWindow(app.processIdentifier) { sight = .away }
      for window in all {
        guard let page = page(in: window) else {
          // Small ones without a page are its own helpers.
          if sight != .seen, window.text("AXSubrole") == "AXStandardWindow", (window.bounds?.width ?? 0) > 300 { sight = .covered }
          continue
        }
        sight = .seen
        refresh(page)
        found += questions(in: page)
      }
    }
    return (found, sight)
  }
  /// Questions in Claude's own page, for the person to answer on their phone. Swoop never answers one of these itself, and
  /// only `ScreenAsks` looks for them.
  static func claude(_ bundle: String, only: pid_t? = nil) -> [Found] {
    guard AXIsProcessTrusted() else { return [] }
    return NSRunningApplication.runningApplications(withBundleIdentifier: bundle).filter { only == nil || only == $0.processIdentifier }.flatMap { app -> [Found] in
      guard let target = Target(app) else { return [] }
      target.wake()
      let main = target.app
      AXUIElementSetMessagingTimeout(main, 0.5)
      return windows(of: main).prefix(6).flatMap { window -> [Found] in
        // The app's own frame is around it, and the page in it comes from its site.
        guard let page = page(in: window, from: "claude.ai") else { return [] }
        refresh(page)
        // It doesn't always end in a question mark. The person reads it themself.
        return questions(in: page) { !$0.words.allSatisfy(\.isWhitespace) }
      }
    }
  }
  /// The window server knows the windows of all Spaces, but not what is in them.
  private static func hasWindow(_ pid: pid_t) -> Bool {
    (CGWindowListCopyWindowInfo([.excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []).contains { info in
      guard info[kCGWindowOwnerPID as String] as? pid_t == pid, info[kCGWindowLayer as String] as? Int == 0, info[kCGWindowAlpha as String] as? Double != 0 else { return false }
      let size = info[kCGWindowBounds as String] as? [String: Double] ?? [:]
      return size["Width"] ?? 0 > 300 && size["Height"] ?? 0 > 200
    }
  }
  /// A page nobody can see says nothing about what is new on it until it is asked to do something. This
  /// moves nothing, since the page fills its window and what scrolls is inside of it.
  static func refresh(_ page: AXUIElement) { AXUIElementPerformAction(page, "AXScrollToVisible" as CFString) }
  /// The first page in a window, a website or the app's own.
  static func web(in window: AXUIElement) -> AXUIElement? {
    var (queue, pos) = ([window], 0)
    while pos < queue.count, pos < 80 {
      if queue[pos].text("AXRole") == "AXWebArea" { return queue[pos] }
      queue += (queue[pos].attr("AXChildren") as? [AXUIElement] ?? []).prefix(20)
      pos += 1
    }
    return nil
  }
  /// macOS only lists the windows of the Space the person is on. The app still gives its main window when
  /// it is asked for that.
  static func windows(of app: AXUIElement) -> [AXUIElement] {
    var all = app.attr("AXWindows") as? [AXUIElement] ?? []
    for key in ["AXMainWindow", "AXFocusedWindow"] {
      if let window = app.element(key), !all.contains(where: { CFEqual($0, window) }) { all.append(window) }
    }
    return all
  }
  /// The app's own page, or with a host the page from there. Nothing inside another website counts.
  private static func page(in window: AXUIElement, from host: String? = nil) -> AXUIElement? {
    var queue = [window]
    var pos = 0
    while pos < queue.count, pos < 80 {
      let node = queue[pos]
      pos += 1
      if node.text("AXRole") == "AXWebArea" {
        let url = node.attr("AXURL") as? URL
        // A website an app shows has an address that starts with http.
        let isSite = ["http", "https", "data", "blob"].contains(url?.scheme?.lowercased() ?? "")
        if let host { if url?.scheme == "https", url?.host() == host { return node } } else if !isSite { return node }
        if isSite { continue }
      }
      queue += (node.attr("AXChildren") as? [AXUIElement] ?? []).prefix(20)
    }
    return nil
  }
  /// How ChatGPT's windows are built, without any of the words in them.
  static func shape(_ bundle: String = "com.openai.codex") -> [String] {
    NSRunningApplication.runningApplications(withBundleIdentifier: bundle).flatMap { app -> [String] in
      guard let target = Target(app) else { return ["not a target"] }
      let listed = (target.app.attr("AXWindows") as? [AXUIElement] ?? []).count
      let main = target.app.element("AXMainWindow") != nil, focused = target.app.element("AXFocusedWindow") != nil
      let kids = (target.app.attr("AXChildren") as? [AXUIElement] ?? []).map { $0.text("AXRole") }.joined(separator: " ")
      return ["listed: \(listed), main: \(main), focused: \(focused), children: " + kids] + windows(of: target.app).map { window in
        guard let page = page(in: window) else { return "a window without its own page" }
        var names: CFArray?
        let searches = AXUIElementCopyParameterizedAttributeNames(page, &names) == .success && (names as? [String])?.contains("AXUIElementsForSearchPredicate") == true
        // From the box one writes in up to the page: what each level is and how much it holds.
        func size(_ root: AXUIElement) -> Int {
          var (queue, pos) = ([root], 0)
          while pos < queue.count, pos < 700 {
            queue += queue[pos].attr("AXChildren") as? [AXUIElement] ?? []
            pos += 1
          }
          return pos
        }
        var (queue, pos, box) = ([page], 0, nil as AXUIElement?)
        while pos < queue.count, pos < 6000, box == nil {
          if queue[pos].text("AXRole") == "AXTextArea" { box = queue[pos] }
          queue += queue[pos].attr("AXChildren") as? [AXUIElement] ?? []
          pos += 1
        }
        var path = [String]()
        while let node = box, path.count < 30 {
          path.append(node.text("AXRole") + "(\((node.attr("AXChildren") as? [AXUIElement] ?? []).count), \(size(node)))")
          box = CFEqual(node, page) ? nil : node.element("AXParent")
        }
        return "page: " + ((page.attr("AXURL") as? URL)?.scheme ?? "no address") + ", quick search: \(searches), buttons that may be a yes: \(buttons(in: page).count), looked at \(pos)\n  " + path.joined(separator: " < ")
      }
    }
  }
  private static func questions(in page: AXUIElement, where asks: (Approval.Question) -> Bool = Approval.asks) -> [Found] {
    var taken = [AXUIElement]()
    var found = [Found]()
    for button in buttons(in: page) where Approval.offers(button.label) && !taken.contains(where: { CFEqual($0, button) }) {
      guard let box = box(around: button, in: page, where: asks) else { continue }
      taken += box.buttons
      found.append(box)
    }
    return found
  }
  /// Its buttons that may be a yes.
  private static func buttons(in page: AXUIElement) -> [AXUIElement] {
    var names: CFArray?
    if AXUIElementCopyParameterizedAttributeNames(page, &names) == .success, (names as? [String])?.contains("AXUIElementsForSearchPredicate") == true {
      var all = [AXUIElement]()
      for word in starts {
        let ask: [String: Any] = ["AXSearchKey": "AXButtonSearchKey", "AXSearchText": word, "AXResultsLimit": 12, "AXDirection": "AXDirectionNext", "AXImmediateDescendantsOnly": false]
        var result: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(page, "AXUIElementsForSearchPredicate" as CFString, ask as CFDictionary, &result) == .success else { continue }
        for item in result as? [AXUIElement] ?? [] where !all.contains(where: { CFEqual($0, item) }) { all.append(item) }
      }
      return all
    }
    var (queue, pos, all) = ([page], 0, [AXUIElement]())
    let start = ProcessInfo.processInfo.systemUptime
    while pos < queue.count, pos < 4000, ProcessInfo.processInfo.systemUptime - start < 1.2 {
      let node = Glimpse(queue[pos])
      if node.role == "AXWebArea", pos > 0 {
        pos += 1
        continue
      }
      if ActionPolicy.buttons.contains(node.role), Approval.offers(node.label) { all.append(queue[pos]) }
      pos += 1
      queue += node.children
    }
    return all
  }
  /// Whether nothing stands between the button and the app's own page. Chrome's quick search also finds the
  /// buttons of a website or a widget inside of it, and anybody could have made those.
  private static func isOwn(_ button: AXUIElement, of page: AXUIElement) -> Bool {
    var node = button
    for _ in 0..<120 {
      guard let parent = node.element("AXParent") else { return false }
      if CFEqual(parent, page) { return true }
      if parent.text("AXRole") == "AXWebArea" { return false }
      node = parent
    }
    return false
  }
  /// The smallest part of the page with this yes, a no, and words that say what it is about.
  private static func box(around button: AXUIElement, in page: AXUIElement, where asks: (Approval.Question) -> Bool) -> Found? {
    guard isOwn(button, of: page) else { return nil }
    var node = button
    for _ in 0..<12 {
      guard let parent = node.element("AXParent"), !CFEqual(parent, page), parent.text("AXRole") != "AXWebArea" else { return nil }
      node = parent
      guard let all = read(node) else { return nil }
      guard all.question.buttons.contains(where: Approval.isNo) else { continue }
      guard asks(all.question) else { continue }
      // Words around it with no buttons of their own belong to it too, such as the command.
      var whole = all
      for _ in 0..<3 {
        guard let parent = node.element("AXParent"), !CFEqual(parent, page), let more = read(parent), more.question.buttons == whole.question.buttons else { break }
        (node, whole) = (parent, more)
      }
      return whole
    }
    return nil
  }
  /// Every word and button in it. Nil when there is too much to judge.
  static func read(_ root: AXUIElement) -> Found? {
    var stack = [root]
    var (text, labels, elements) = ([String](), [String](), [AXUIElement]())
    var count = 0
    while let element = stack.popLast() {
      count += 1
      guard count < 500 else { return nil }
      let role = element.text("AXRole")
      if role == "AXWebArea" { return nil }
      if ActionPolicy.buttons.contains(role) {
        let words = element.label.isEmpty ? inside(element) : element.label
        labels.append(words)
        elements.append(element)
        continue
      }
      if ActionPolicy.fields.contains(role) {
        // A command may stand in a box. A password never does.
        if element.text("AXSubrole") == "AXSecureTextField" || Filled.has(element) { return nil }
        let words = element.text("AXValue")
        if !words.isEmpty { text.append(words) }
        continue
      }
      if ["AXStaticText", "AXHeading"].contains(role) {
        // The whole of it, and not the short version for lists. A danger may stand at the end.
        let words = [element.text("AXValue"), element.text("AXTitle"), element.text("AXDescription")].first { !$0.isEmpty } ?? ""
        if !words.isEmpty, text.last != words { text.append(words) }
        if role == "AXStaticText" || isWhole(words, element) { continue }
      }
      stack += (element.attr("AXChildren") as? [AXUIElement] ?? []).reversed()
    }
    return Found(question: .init(text: text, buttons: labels), buttons: elements)
  }
  /// Whether a heading said all of it already, and what is below it is only the same words again, in pieces.
  private static func isWhole(_ words: String, _ heading: AXUIElement) -> Bool {
    let kids = heading.attr("AXChildren") as? [AXUIElement] ?? []
    guard kids.count < 40, kids.allSatisfy({ $0.text("AXRole") == "AXStaticText" }) else { return false }
    return kids.map { $0.text("AXValue") }.joined().filter { !$0.isWhitespace } == words.filter { !$0.isWhitespace }
  }
  private static func inside(_ element: AXUIElement) -> String {
    (element.attr("AXChildren") as? [AXUIElement] ?? []).prefix(6).map { $0.text("AXValue").isEmpty ? $0.label : $0.text("AXValue") }.filter { !$0.isEmpty }.joined(separator: " ")
  }

  // MARK: macOS

  static let asker = "com.apple.usernotificationcenter"
  /// This one asks whether an app may know where the Mac is.
  private static let locator = "com.apple.corelocationagent"
  /// macOS's own pop-ups that are open now.
  static func mac(_ bundle: String = Asking.asker) -> [Found] {
    guard AXIsProcessTrusted() else { return [] }
    let shown = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []).compactMap { $0[kCGWindowOwnerPID as String] as? pid_t }
    return Set(shown).flatMap { pid -> [Found] in
      // The admin password window and the like aren't read at all.
      guard let target = Target(NSRunningApplication(processIdentifier: pid)), target.bundle.lowercased() == bundle || bundle == asker && target.bundle.lowercased() == locator, target.asks || bundle != asker else { return [] }
      return (target.app.attr("AXWindows") as? [AXUIElement] ?? []).prefix(6).compactMap(read)
    }
  }

  /// Presses it, unless anything changed since it was judged.
  static func press(_ number: Int, of found: Found) -> Bool {
    guard found.buttons.indices.contains(number) else { return false }
    let button = found.buttons[number]
    let label = button.label.isEmpty ? inside(button) : button.label
    guard label == found.question.buttons[number], button.attr("AXEnabled") as? Bool != false else { return false }
    return AXUIElementPerformAction(button, kAXPressAction as CFString) == .success
  }
}
