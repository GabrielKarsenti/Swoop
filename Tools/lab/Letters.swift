import AppKit
import WebKit

/// Stand-ins for Messages and Mail, so a test can send something and nobody gets it. Every name is
/// made up. They do what makes the real ones hard: Messages puts invisible marks around names, lists
/// someone twice and has no Send button. Mail has Send in the toolbar and writes in a web page.
let mail = Bundle.main.bundleIdentifier == "local.swoop.fixture.mail"

/// The box in the real Messages says it is a text field with one line. Its selected text can't be set, only the whole
/// text, and here any Return without Option sends, to be safe.
final class Compose: NSTextView {
  override func accessibilityRole() -> NSAccessibility.Role? { .textField }
  override func accessibilityIdentifier() -> String { "messageBodyField" }
  override func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
    selector != #selector(setAccessibilitySelectedText(_:)) && super.isAccessibilitySelectorAllowed(selector)
  }
}

final class App: NSObject, NSApplicationDelegate, NSTextViewDelegate, NSTextFieldDelegate, NSToolbarDelegate {
  var window: NSWindow!
  let to = NSTextField()
  let subject = NSTextField()
  let box = Compose()
  let log = NSTextField(wrappingLabelWithString: "")
  let web = WKWebView()
  var person = "Ben Okoro"

  func applicationDidFinishLaunching(_ note: Notification) {
    let bar = NSMenu()
    func menu(_ title: String, _ items: [(String, Selector, String)]) {
      let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
      let menu = NSMenu(title: title)
      for (name, action, key) in items { menu.addItem(withTitle: name, action: action, keyEquivalent: key) }
      item.submenu = menu
      bar.addItem(item)
    }
    menu("Fixture", [("Quit", #selector(NSApplication.terminate(_:)), "q")])
    menu("File", [("New Message", #selector(compose), "n")])
    menu("Edit", [("Paste", #selector(NSText.paste(_:)), "v"), ("Select All", #selector(NSText.selectAll(_:)), "a")])
    if mail { menu("Message", [("Send", #selector(send), "D"), ("Reply", #selector(compose), "r")]) }
    NSApp.mainMenu = bar
    window = NSWindow(
      contentRect: NSRect(x: 200, y: 160, width: 920, height: 600), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    if mail { inbox() } else { chats() }
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }
  func add(_ view: NSView, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) {
    view.frame = NSRect(x: x, y: y, width: width, height: height)
    window.contentView!.addSubview(view)
  }

  // MARK: Messages

  func chats() {
    window.title = "Messages"
    let search = NSTextField()
    search.placeholderString = "Search"
    add(search, 12, 560, 220, 24)
    add(NSButton(title: "+", target: self, action: #selector(compose)), 240, 558, 36, 28)
    for (n, name) in ["Ben Okoro", "Nora Quill", "Nora Quill", "Maya Chen"].enumerated() {
      let button = NSButton(title: "\u{2068}\(name)\u{2069}\n\(n == 2 ? "Text Message" : "iMessage")", target: self, action: #selector(choose(_:)))
      button.identifier = .init(name)
      add(button, 12, CGFloat(490 - n * 62), 264, 56)
    }
    to.placeholderString = "To:"
    to.setAccessibilityLabel("To:")
    to.delegate = self
    to.isHidden = true
    add(to, 300, 560, 600, 24)
    add(log, 300, 80, 600, 460)
    box.delegate = self
    box.setAccessibilityLabel("Message")
    box.font = .systemFont(ofSize: 14)
    let scroll = NSScrollView()
    scroll.borderType = .bezelBorder
    box.frame = NSRect(x: 0, y: 0, width: 590, height: 40)
    scroll.documentView = box
    add(scroll, 300, 20, 600, 44)
  }
  @objc func choose(_ sender: NSButton) {
    person = sender.identifier!.rawValue
    to.isHidden = true
    window.title = "\u{2068}\(person)\u{2069}"
    window.makeFirstResponder(box)
  }
  func textView(_ view: NSTextView, doCommandBy command: Selector) -> Bool {
    guard command == #selector(NSResponder.insertNewline(_:)), !NSEvent.modifierFlags.contains(.option) else { return false }
    let text = box.string.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return true }
    log.stringValue += "You to \(person): \(text)\n"
    box.string = ""
    window.title = "SENT to \(person): \(text)"
    return true
  }
  func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
    guard !mail, control === to, command == #selector(NSResponder.insertNewline(_:)) else { return false }
    person = to.stringValue
    window.title = "To \(person)"
    window.makeFirstResponder(box)
    return true
  }

  // MARK: Mail

  func inbox() {
    window.title = "Inbox"
    add(NSButton(title: "New Message", target: self, action: #selector(compose)), 12, 550, 140, 30)
    add(NSTextField(labelWithString: "Travel Office, Room choice opens March 3"), 12, 500, 500, 24)
  }
  @objc func compose() {
    guard mail else {
      to.isHidden = false
      to.stringValue = ""
      window.title = "New Message"
      window.makeFirstResponder(to)
      return
    }
    window.contentView!.subviews.forEach { $0.removeFromSuperview() }
    window.title = "New Message"
    let bar = NSToolbar(identifier: "compose")
    bar.delegate = self
    bar.displayMode = .iconOnly
    window.toolbar = bar
    for (n, (name, field)) in [("To:", to), ("Subject:", subject)].enumerated() {
      field.setAccessibilityLabel(name)
      add(NSTextField(labelWithString: name), 12, CGFloat(500 - n * 36), 60, 24)
      add(field, 80, CGFloat(500 - n * 36), 800, 24)
    }
    web.loadHTMLString("<body contenteditable role=textbox aria-multiline=true aria-label='message body' style='font:14px -apple-system'></body>", baseURL: nil)
    add(web, 12, 12, 890, 440)
    (to.nextKeyView, subject.nextKeyView, web.nextKeyView) = (subject, web, to)
    window.makeFirstResponder(to)
  }
  let sendID = NSToolbarItem.Identifier("send")
  func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [sendID, .flexibleSpace] }
  func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [sendID, .flexibleSpace] }
  func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
    let item = NSToolbarItem(itemIdentifier: id)
    item.label = "Send"
    item.image = NSImage(systemSymbolName: "paperplane", accessibilityDescription: "Send")
    item.target = self
    item.action = #selector(send)
    return item
  }
  @objc func send() {
    web.evaluateJavaScript("document.body.innerText") { [self] text, _ in
      window.title = "SENT to \(to.stringValue) | \(subject.stringValue) | \(text as? String ?? "")"
    }
  }
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let delegate = App()
app.delegate = delegate
app.run()
