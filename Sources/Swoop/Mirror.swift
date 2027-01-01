#if LAB
  import AppKit

  /// Swoop's own windows and menus as another app sees them, so a check can use them like a person. macOS answers what an
  /// app asks about itself right there, so all of this has to be on the main thread.
  @MainActor
  enum Mirror {
    struct Thing {
      let element: AXUIElement
      let (role, label, value): (String, String, String)
      var isOn: Bool { value == "1" }
    }
    private static let me = AXUIElementCreateApplication(getpid())

    // MARK: Looking

    private static func text(_ value: CFTypeRef?) -> String {
      switch value {
      case let text as String: return text
      case let number as NSNumber: return number.stringValue
      default: return ""
      }
    }
    private static func children(_ of: AXUIElement) -> [AXUIElement] { of.attr("AXChildren") as? [AXUIElement] ?? [] }
    private static func walk(_ root: AXUIElement, _ depth: Int = 0, _ all: inout [(Int, Thing)]) {
      guard depth < 40, all.count < 3000 else { return }
      all.append((depth, Thing(element: root, role: root.text("AXRole"), label: root.label, value: String(text(root.attr("AXValue")).prefix(200)))))
      let below = children(root)
      // Of a long list only the first rows matter, and how many there are.
      let short = all.last?.1.role == "AXOutline" ? 12 : below.count
      below.prefix(short).forEach { walk($0, depth + 1, &all) }
      all += below.dropFirst(short).map { (depth + 1, Thing(element: $0, role: "AXRow", label: "", value: "")) }
    }
    /// The windows by title, what hangs from the menu bar, and open menus.
    private static func roots(_ window: String?) -> [AXUIElement] {
      let windows = children(me).filter { $0.text("AXRole") != "AXMenuBar" }
      if let window { return windows.filter { $0.text("AXTitle").hasPrefix(window) } }
      return windows + [me.element("AXExtrasMenuBar")].compactMap { $0 }
    }
    private static func all(_ window: String?) -> [(Int, Thing)] {
      var all = [(Int, Thing)]()
      roots(window).forEach { walk($0, 0, &all) }
      return all
    }
    static func things(in window: String? = nil) -> [Thing] { all(window).map(\.1) }
    static func dump(_ window: String? = nil) -> String {
      all(window).map { depth, thing in
        String(repeating: "  ", count: depth) + [thing.role, thing.label, thing.value].filter { !$0.isEmpty }.joined(separator: " | ")
      }.joined(separator: "\n")
    }

    // MARK: Using

    /// Not from the main queue, which would stand still while a menu is open.
    private static func soon(_ work: @escaping @MainActor @Sendable () -> Void) {
      RunLoop.main.perform(inModes: [.common]) { MainActor.assumeIsolated(work) }
    }
    static func act(_ thing: Thing, _ action: String = kAXPressAction) {
      soon { AXUIElementPerformAction(thing.element, action as CFString) }
    }
    private static func scrolls(_ view: NSView?) -> [NSScrollView] { (view as? NSScrollView).map { [$0] } ?? view?.subviews.flatMap(scrolls) ?? [] }
    /// Scrolls what is widest in a window, from 0 for the top to 1.
    static func scroll(_ window: NSWindow, to part: CGFloat) {
      guard let scroll = scrolls(window.contentView).max(by: { $0.frame.width < $1.frame.width }), let document = scroll.documentView else { return }
      let far = max(0, document.frame.height - scroll.contentView.bounds.height) * part
      scroll.contentView.scroll(to: NSPoint(x: 0, y: document.isFlipped ? far : document.frame.height - scroll.contentView.bounds.height - far))
      scroll.reflectScrolledClipView(scroll.contentView)
    }
    /// A click on something that Accessibility can’t press: the arrow of a group, this far from the window’s left edge.
    static func click(_ thing: Thing, _ inset: CGFloat) async {
      func place() -> (NSWindow, NSPoint)? {
        guard let corner = thing.element.value("AXPosition", .cgPoint, CGPoint.zero), let size = thing.element.value("AXSize", .cgSize, CGSize.zero),
          let height = NSScreen.screens.first?.frame.height, let window = NSApp.keyWindow
        else { return nil }
        return (window, window.convertPoint(fromScreen: NSPoint(x: window.frame.minX + inset, y: height - corner.y - size.height / 2)))
      }
      guard let (window, hidden) = place() else { return }
      let around = scrolls(window.contentView).first { let frame = $0.convert($0.bounds, to: nil); return frame.minX...frame.maxX ~= hidden.x }
      if let document = around?.documentView {
        document.scrollToVisible(NSRect(origin: document.convert(hidden, from: nil), size: .zero).insetBy(dx: 0, dy: -60))
        try? await Task.sleep(for: .milliseconds(400))
      }
      guard let (_, point) = place() else { return }
      for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        let event = NSEvent.mouseEvent(
          with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
          context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
        if let event { NSApp.postEvent(event, atStart: false) }
      }
    }
    static func set(_ thing: Thing, _ key: String, _ value: Bool = true) {
      AXUIElementSetAttributeValue(thing.element, key as CFString, value ? kCFBooleanTrue : kCFBooleanFalse)
    }
    private static func search(_ view: NSView?) -> NSSearchField? {
      view as? NSSearchField ?? view?.subviews.lazy.compactMap { search($0) }.first
    }
    /// Types over what is in a field.
    static func write(_ text: String, in thing: Thing) async {
      set(thing, "AXFocused")
      try? await Task.sleep(for: .milliseconds(250))
      func open() -> [NSTextView] { NSApp.windows.compactMap { $0.isVisible ? $0.firstResponder as? NSTextView : nil } }
      var editors = open()
      // macOS 27 doesn’t give a search field the focus that way, nor any field in a window that isn’t in front.
      if editors.isEmpty {
        for window in NSApp.windows where window.isVisible {
          if let field = search(window.contentView?.superview) { window.makeFirstResponder(field) }
        }
        editors = open()
      }
      guard let editor = editors.first(where: { $0.window?.isKeyWindow == true }) ?? editors.first else { return }
      editor.insertText(text, replacementRange: NSRange(location: 0, length: (editor.string as NSString).length))
    }
    /// Closes a menu that nobody picked from.
    static func dismissMenus() {
      let escape = NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0, context: nil,
        characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53)
      if let escape { NSApp.postEvent(escape, atStart: true) }
    }
    /// What SwiftUI drew in the menu bar.
    static func moon() -> NSView? {
      func find(_ view: NSView) -> NSView? { view.className.contains("StatusHostingView") ? view : view.subviews.lazy.compactMap(find).first }
      return NSApp.windows.lazy.compactMap { $0.contentView.flatMap(find) }.first
    }
    /// A real click on something that SwiftUI drew, such as the moon.
    static func click(_ view: NSView, right: Bool = false) {
      guard let window = view.window else { return }
      let point = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
      func event(_ type: NSEvent.EventType) -> NSEvent? {
        NSEvent.mouseEvent(
          with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
          context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
      }
      soon {
        for type in right ? [NSEvent.EventType.rightMouseDown, .rightMouseUp] : [.leftMouseDown, .leftMouseUp] {
          if let event = event(type) { window.sendEvent(event) }
        }
      }
    }

    // MARK: Pictures

    /// What is on screen of this app: the numbers of its windows, with menus and panels.
    static func windows() -> [(number: Int, layer: Int, bounds: CGRect)] {
      let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
      return all.compactMap { one in
        guard one["kCGWindowOwnerPID"] as? pid_t == getpid(), let number = one["kCGWindowNumber"] as? Int,
          let bounds = (one["kCGWindowBounds"] as? NSDictionary).flatMap({ CGRect(dictionaryRepresentation: $0) })
        else { return nil }
        return (number, one["kCGWindowLayer"] as? Int ?? 0, bounds)
      }
    }
    @discardableResult
    static func shoot(_ number: Int, _ file: URL) async -> Bool { await camera(["-x", "-o", "-l", String(number), file.path]) }
    @discardableResult
    static func shoot(_ rect: CGRect, _ file: URL) async -> Bool {
      await camera(["-x", "-R", [rect.minX, rect.minY, rect.width, rect.height].map { String(Int($0)) }.joined(separator: ","), file.path])
    }
    private static func camera(_ arguments: [String]) async -> Bool {
      let camera = Process()
      camera.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
      camera.arguments = arguments
      camera.standardError = FileHandle.nullDevice
      return await withCheckedContinuation { next in
        camera.terminationHandler = { next.resume(returning: $0.terminationStatus == 0) }
        do { try camera.run() } catch {
          camera.terminationHandler = nil
          next.resume(returning: false)
        }
      }
    }
  }
#endif
