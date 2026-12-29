import AppKit

/// A stand-in for the windows macOS itself asks in, so a test never answers a real one. They are built
/// like the real ones on macOS 27.3: the words and the buttons, and for the administrator a name and a
/// protected box. The window's title says how it ended.
final class App: NSObject, NSApplicationDelegate {
  var window: NSWindow!
  let password = NSSecureTextField()
  var asksPassword = false
  var left = 1

  func applicationDidFinishLaunching(_ note: Notification) {
    if window == nil { show("camera") }
  }
  func application(_ app: NSApplication, open urls: [URL]) {
    let page = urls.first.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems?.first?.value } ?? ""
    show(page.components(separatedBy: "/").last ?? "")
  }
  /// The harmless kinds. “quiet-” in front leaves the front app where it is, and a name may follow: “quiet-files-Harbor”.
  /// With “control” it is the app that Meadow wants to control.
  static let harmless = [
    "files": "would like to access files in your Documents folder.", "network": "would like to find devices on your local network.",
    "control": "wants access to control “NAME”. Allowing control will provide access to documents and data in “NAME”, and to perform actions within that app.",
  ]
  var says = "would like to access the camera."
  /// “camera”, “twice” for two pop-ups in a row, or “password”.
  func show(_ asked: String) {
    let parts = asked.split(separator: "-").map(String.init)
    let isQuiet = parts.first == "quiet" && parts.count > 1
    let kind = isQuiet ? parts[1] : asked
    let name = isQuiet && parts.count > 2 ? parts[2] : nil
    says = (App.harmless[kind] ?? "would like to access the camera.").replacingOccurrences(of: "NAME", with: name ?? "Harbor")
    window?.close()
    asksPassword = kind == "password"
    left = kind == "twice" ? 2 : 1
    window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 340), styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.title = "Asking"
    ask(asksPassword ? "Meadow Helper" : kind == "control" ? "Meadow" : name ?? "Meadow")
    window.center()
    if isQuiet {
      window.title = "Asking " + parts.dropFirst().joined(separator: "-")
      window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
      window.level = .floating
      return window.orderFrontRegardless()
    }
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }
  func ask(_ name: String) {
    let content = NSView()
    window.contentView = content
    func add(_ view: NSView, _ y: CGFloat, _ height: CGFloat) {
      view.frame = NSRect(x: 20, y: y, width: 260, height: height)
      content.addSubview(view)
    }
    let words = asksPassword
      ? "“\(name)” wants to make changes. Enter your password to allow this." : "“\(name)” \(says)"
    add(NSTextField(wrappingLabelWithString: words), 230, 100)
    if asksPassword {
      let person = NSTextField(string: "Sam")
      add(person, 200, 24)
      password.stringValue = ""
      add(password, 164, 24)
      window.initialFirstResponder = password
    }
    add(NSButton(title: asksPassword ? "Allow Access" : "Allow", target: self, action: #selector(allow)), 90, 32)
    add(NSButton(title: "Don’t Allow", target: self, action: #selector(refuse)), 50, 32)
  }
  @objc func allow() {
    if asksPassword, password.stringValue != "tulip-42" { return end("Wrong password") }
    left -= 1
    if left > 0 {
      window.title = "Allowed one"
      return ask("Harbor")
    }
    end("Allowed")
  }
  @objc func refuse() { end("Refused") }
  func end(_ how: String) {
    window.title = how
    window.contentView = NSView()
  }
}

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
