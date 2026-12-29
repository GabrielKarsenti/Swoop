import AppKit

// A window to practise touch on. It writes down what reaches it, one line each, and does nothing else.
//   swiftc -O -o practice Tools/lab/Practice.swift && ./practice log.txt
let file = URL(fileURLWithPath: CommandLine.arguments[1])
func note(_ text: String) {
  let line = Data((String(format: "%.3f ", Date().timeIntervalSince1970) + text + "\n").utf8)
  if let handle = try? FileHandle(forWritingTo: file) {
    _ = try? handle.seekToEnd()
    try? handle.write(contentsOf: line)
    try? handle.close()
  } else {
    try? line.write(to: file)
  }
}
final class Practice: NSObject, NSApplicationDelegate, NSWindowDelegate, NSTextViewDelegate, NSToolbarDelegate {
  let window = NSWindow(contentRect: NSRect(x: 300, y: 260, width: 900, height: 620), styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
  let page = NSScrollView()
  let text = NSTextView()
  let slider = NSSlider(value: 20, minValue: 0, maxValue: 100, target: nil, action: nil)
  func applicationDidFinishLaunching(_: Notification) {
    window.title = "Practice"
    let menu = NSMenu(), first = NSMenuItem(), edit = NSMenuItem()
    first.submenu = NSMenu(title: "Practice")
    edit.submenu = NSMenu(title: "Edit")
    edit.submenu?.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
    menu.items = [first, edit]
    NSApp.mainMenu = menu
    window.delegate = self
    let bar = NSToolbar(identifier: "practice")
    window.toolbar = bar
    window.toolbarStyle = .unified
    let all = window.contentView!
    page.frame = NSRect(x: 0, y: 60, width: all.bounds.width, height: all.bounds.height - 60)
    page.autoresizingMask = [.width, .height]
    page.hasVerticalScroller = true
    text.frame = NSRect(x: 0, y: 0, width: all.bounds.width, height: 400)
    text.isVerticallyResizable = true
    text.autoresizingMask = .width
    text.delegate = self
    text.string = (1...400).map { "Line \($0) has a few words in it to scroll past and select." }.joined(separator: "\n")
    text.font = .systemFont(ofSize: 18)
    page.documentView = text
    all.addSubview(page)
    slider.frame = NSRect(x: 40, y: 15, width: 500, height: 30)
    slider.target = self
    slider.action = #selector(slid)
    all.addSubview(slider)
    page.contentView.postsBoundsChangedNotifications = true
    NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: page.contentView, queue: .main) { [self] _ in
      note("page \(Int(page.contentView.bounds.minY))")
    }
    NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .scrollWheel]) { event in
      let point = event.cgEvent?.location ?? .zero
      let keys = event.modifierFlags.intersection([.command, .shift, .option, .control]).rawValue
      if event.type == .scrollWheel {
        note("scroll \(Int(event.scrollingDeltaX)) \(Int(event.scrollingDeltaY)) phase \(event.phase.rawValue) momentum \(event.momentumPhase.rawValue) precise \(event.hasPreciseScrollingDeltas)")
      } else {
        note("mouse \(event.type.rawValue) at \(Int(point.x)),\(Int(point.y)) count \(event.type == .leftMouseDragged ? 0 : event.clickCount) keys \(keys)")
      }
      return event
    }
    window.level = .normal
    window.makeKeyAndOrderFront(nil)
    NSApp.activate()
    frame()
  }
  @objc func slid() { note("slider \(Int(slider.doubleValue))") }
  func textViewDidChangeSelection(_: Notification) { note("selected \(text.selectedRange().length)") }
  func frame() {
    let high = NSScreen.screens[0].frame.height
    note("window \(Int(window.frame.minX)),\(Int(high - window.frame.maxY)) \(Int(window.frame.width))x\(Int(window.frame.height))")
  }
  func windowDidMove(_: Notification) { frame() }
  func windowDidResize(_: Notification) { frame() }
  func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool { true }
}
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let practice = Practice()
app.delegate = practice
app.run()
