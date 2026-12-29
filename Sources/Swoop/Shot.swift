import AppKit
import Policy
import ScreenCaptureKit

/// Quick pictures for Claude: one window, or everything. They stay in memory.
enum Shot {
  /// A window of this app, also when it is behind others. No other window is in the picture.
  static func window(_ pid: pid_t, at frame: CGRect) async -> Data? {
    guard CGPreflightScreenCaptureAccess(), !Filled.isShown(in: pid),
      let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
    else { return nil }
    let own = content.windows.filter { $0.owningApplication?.processID == pid && $0.frame.width > 40 }
    let near = own.first {
      abs($0.frame.minX - frame.minX) < 8 && abs($0.frame.minY - frame.minY) < 8 && abs($0.frame.width - frame.width) < 12
        && abs($0.frame.height - frame.height) < 12
    }
    guard let window = near else { return nil }
    return await take(SCContentFilter(desktopIndependentWindow: window), window.frame.size, side: 1344)
  }
  /// Every display, without password apps or Swoop itself, and the windows in front-to-back order.
  /// `frames` is where each display lies, so a spot in its picture can be found again.
  static func desktop() async -> (pictures: [(name: String, jpeg: Data)], windows: [String], frames: [CGRect]) {
    guard CGPreflightScreenCaptureAccess(), !Filled.isShown(),
      let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
    else { return ([], [], []) }
    let hidden = content.applications.filter {
      $0.processID == getpid() || !ActionPolicy.allowsApp($0.bundleIdentifier, name: $0.applicationName)
    }
    let off = Set(hidden.map(\.processID))
    var pictures = [(name: String, jpeg: Data)]()
    for (i, display) in content.displays.prefix(3).enumerated() {
      let filter = SCContentFilter(display: display, excludingApplications: hidden, exceptingWindows: [])
      let size = CGSize(width: display.width, height: display.height)
      if let data = await take(filter, size, side: 1568) {
        let name = (content.displays.count > 1 ? "DISPLAY \(i + 1)" : "THE WHOLE DISPLAY") + " (a spot in it is “display \(i + 1) X Y NAME”, X from 0 to 1000 left to right and Y from 0 to 1000 top to bottom, never pixels. Point and circle don’t work on it)"
        pictures.append((name, data))
      }
    }
    // ScreenCaptureKit gives the windows in no order that can be relied on. The window server knows which is on top.
    let onTop = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? [])
      .compactMap { $0[kCGWindowNumber as String] as? CGWindowID }
    let order = Dictionary(onTop.enumerated().map { ($1, $0) }, uniquingKeysWith: min)
    let sorted = content.windows.sorted { order[$0.windowID] ?? .max < order[$1.windowID] ?? .max }
    let windows = sorted.compactMap { window -> String? in
      guard let app = window.owningApplication, window.windowLayer == 0, window.frame.width > 80, window.frame.height > 60,
        !off.contains(app.processID), let title = window.title, !title.isEmpty
      else { return nil }
      return app.applicationName + " — " + String(title.prefix(90))
    }
    return (pictures, Array(windows.prefix(25)), content.displays.prefix(3).map(\.frame))
  }
  /// The picture as 24 × 16 grays, to tell whether anything in it moved.
  static func gist(_ jpeg: Data) -> [UInt8] {
    guard let image = NSBitmapImageRep(data: jpeg)?.cgImage else { return [] }
    var grays = [UInt8](repeating: 0, count: 24 * 16)
    grays.withUnsafeMutableBytes { raw in
      let area = CGContext(
        data: raw.baseAddress, width: 24, height: 16, bitsPerComponent: 8, bytesPerRow: 24, space: CGColorSpaceCreateDeviceGray(),
        bitmapInfo: CGImageAlphaInfo.none.rawValue)
      area?.interpolationQuality = .medium
      area?.draw(image, in: CGRect(x: 0, y: 0, width: 24, height: 16))
    }
    return grays
  }
  static func moved(_ a: [UInt8], _ b: [UInt8]) -> Bool {
    guard a.count == b.count, !a.isEmpty else { return true }
    return zip(a, b).contains { abs(Int($0) - Int($1)) > 5 }
  }
  private static func take(_ filter: SCContentFilter, _ size: CGSize, side: CGFloat) async -> Data? {
    let config = SCStreamConfiguration()
    let scale = min(2, side / max(size.width, size.height))
    config.width = Int(size.width * scale)
    config.height = Int(size.height * scale)
    config.showsCursor = false
    config.ignoreShadowsSingleWindow = true
    guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) else { return nil }
    return NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.62])
  }
}
