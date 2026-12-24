import AppKit
import Policy
import SwiftUI

/// Swoop's window. The Dock icon and the menu bar are there while it is open. Closed, Swoop lives
/// in the menu bar again.
@MainActor
final class HubWindow: NSObject, NSWindowDelegate {
  let model: HubModel
  let window: NSWindow

  init(_ model: HubModel) {
    self.model = model
    window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 900, height: 640),
      styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
    super.init()
    let host = NSHostingController(rootView: HubView(model: model))
    host.sceneBridgingOptions = [.toolbars, .title]
    // The window keeps its own size. Its content doesn't push it around.
    host.sizingOptions = []
    window.contentViewController = host
    window.setContentSize(NSSize(width: 900, height: 640))
    window.contentMinSize = NSSize(width: 720, height: 480)
    window.title = "Swoop"
    window.toolbarStyle = .unified
    window.isReleasedWhenClosed = false
    window.tabbingMode = .disallowed
    window.delegate = self
    model.isShown = { [weak window] in window?.isVisible == true }
    window.center()
    window.setFrameAutosaveName("SwoopWindow")
  }
  /// `quietly` is for checks: the window opens out of sight and doesn't take over.
  func open(_ page: Hub?, quietly: Bool = false) {
    if let page { model.page = page }
    model.refresh()
    // The page only passes its title on once it changes.
    window.title = (model.page ?? .home).heading
    if quietly {
      window.setFrameAutosaveName("")
      window.setFrameOrigin(NSPoint(x: -4000, y: 0))
      return window.orderFrontRegardless()
    }
    if NSApp.mainMenu == nil { NSApp.mainMenu = Self.menu(self) }
    NSApp.setActivationPolicy(.regular)
    if window.isMiniaturized { window.deminiaturize(nil) }
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }
  func windowDidBecomeKey(_ notification: Notification) { model.refresh() }
  func windowWillClose(_ notification: Notification) {
    // Let it close first, so the app that comes forward is the one behind it.
    DispatchQueue.main.async { NSApp.setActivationPolicy(.accessory) }
  }
  /// Dictation into one of the window's own text fields.
  func insert(_ text: String) -> Bool {
    guard window.isKeyWindow, let editor = window.firstResponder as? NSTextView, editor.isEditable else { return false }
    let words = editor.isFieldEditor ? text.split(whereSeparator: \.isNewline).joined(separator: " ") : text
    editor.insertText(words, replacementRange: editor.selectedRange())
    return true
  }
  @objc private func settings() { model.page = .settings }

  private static func menu(_ owner: HubWindow) -> NSMenu {
    func add(_ title: String, to bar: NSMenu, _ items: [NSMenuItem]) {
      let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
      let menu = NSMenu(title: title)
      items.forEach(menu.addItem)
      item.submenu = menu
      bar.addItem(item)
    }
    func item(_ title: String, _ action: Selector, _ key: String, _ flags: NSEvent.ModifierFlags = .command, target: AnyObject? = nil) -> NSMenuItem {
      let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
      item.keyEquivalentModifierMask = flags
      item.target = target
      return item
    }
    let bar = NSMenu()
    add("Swoop", to: bar, [
      item("Settings…", #selector(settings), ",", target: owner), .separator(),
      item("Hide Swoop", #selector(NSApplication.hide(_:)), "h"),
      item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]), .separator(),
      item("Quit Swoop", #selector(NSApplication.terminate(_:)), "q"),
    ])
    add("Edit", to: bar, [
      item("Undo", Selector(("undo:")), "z"), item("Redo", Selector(("redo:")), "z", [.command, .shift]), .separator(),
      item("Cut", #selector(NSText.cut(_:)), "x"), item("Copy", #selector(NSText.copy(_:)), "c"),
      item("Paste", #selector(NSText.paste(_:)), "v"), item("Select All", #selector(NSText.selectAll(_:)), "a"),
    ])
    add("Window", to: bar, [
      item("Close", #selector(NSWindow.performClose(_:)), "w"), item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
      item("Zoom", #selector(NSWindow.performZoom(_:)), "", []),
    ])
    return bar
  }
}
