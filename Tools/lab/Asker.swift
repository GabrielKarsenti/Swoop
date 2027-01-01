import AppKit
import WebKit

/// A stand-in for ChatGPT that asks the way its app does, with the same words and buttons, so a test never
/// answers a real question. `Asker FOLDER` shows the card named in FOLDER/card and writes what was pressed
/// to FOLDER/pressed. With an address in FOLDER/site the page says it comes from there. Nothing is loaded from it.
final class App: NSObject, NSApplicationDelegate, WKScriptMessageHandler {
  let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
  var window: NSWindow!
  var web: WKWebView!
  var shown = ""
  func applicationDidFinishLaunching(_ note: Notification) {
    let setup = WKWebViewConfiguration()
    setup.userContentController.add(self, name: "press")
    web = WKWebView(frame: NSRect(x: 0, y: 0, width: 560, height: 420), configuration: setup)
    window = NSWindow(contentRect: web.frame, styleMask: [.titled], backing: .buffered, defer: false)
    window.title = "Asker"
    window.contentView = web
    window.setFrameOrigin(NSPoint(x: CommandLine.arguments.count > 2 ? Double(CommandLine.arguments[2]) ?? 40 : 40, y: 40))
    // On every Space, also beside an app that fills the screen.
    window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    window.level = .floating
    window.orderFrontRegardless()
    Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in self?.look() }
  }
  func look() {
    guard let name = try? String(contentsOf: folder.appendingPathComponent("card"), encoding: .utf8), name != shown else { return }
    shown = name
    web.loadHTMLString((try? String(contentsOf: folder.appendingPathComponent("card.html"), encoding: .utf8)) ?? "", baseURL: (try? String(contentsOf: folder.appendingPathComponent("site"), encoding: .utf8)).flatMap(URL.init))
  }
  func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
    let file = folder.appendingPathComponent("pressed")
    let old = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
    try? (old + shown + ": " + (message.body as? String ?? "") + "\n").write(to: file, atomically: true, encoding: .utf8)
  }
}
let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
