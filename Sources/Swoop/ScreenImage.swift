import AppKit
import Policy
import ScreenCaptureKit
import Vision

struct ScreenImage {
  let png: Data
  let ocr: String
  let rect: CGRect
  let windowID: CGWindowID
  let focusedWindow: AXUIElement?
  let capturedAt: TimeInterval
  /// A smaller copy for the brain.
  var jpeg: Data? {
    NSBitmapImageRep(data: png)?.representation(using: .jpeg, properties: [.compressionFactor: 0.62])
  }
  func validate(_ target: Target) throws {
    guard target.valid, target.eligible, CGPreflightScreenCaptureAccess() else {
      throw Problem("Sharing stopped. The active app or permission changed.")
    }
    if let focusedWindow {
      guard CFEqual(try target.window(), focusedWindow), let current = focusedWindow.bounds,
        abs(current.minX - rect.minX) < 8, abs(current.minY - rect.minY) < 8,
        abs(current.width - rect.width) < 12, abs(current.height - rect.height) < 12
      else { throw Problem("The shared window changed.") }
    }
  }
  static func capture(_ target: Target, pinned: AXUIElement? = nil, windowID: CGWindowID? = nil)
    async throws -> ScreenImage
  {
    guard target.eligible, target.valid else {
      throw Problem("This app isn’t enabled for window sharing.")
    }
    guard CGPreflightScreenCaptureAccess() else {
      throw Problem("Enable Screen Recording in Permissions to share a single window.")
    }
    guard !Filled.isShown(in: target.pid) else { throw Problem("Your password can be read in this window right now, so I didn’t take a picture. Hide it first.") }
    try Task.checkCancellation()
    let focused = AXIsProcessTrusted() ? try target.window() : nil
    if let pinned {
      guard let focused, CFEqual(focused, pinned) else {
        throw Problem("The shared window changed.")
      }
    }
    // A window that is still opening or sliding between Spaces is briefly in the wrong
    // place, so look again for up to two seconds before giving up.
    var found: SCWindow?
    var joined: (display: SCDisplay, windows: [SCWindow])?
    var visible = false
    for attempt in 0..<7 {
      if attempt > 0 { try await Task.sleep(for: .milliseconds(300)) }
      guard target.valid else { throw Problem("The active app changed.") }
      let content = try await SCShareableContent.excludingDesktopWindows(
        true, onScreenWindowsOnly: true)
      let windows = content.windows.filter { $0.owningApplication?.processID == target.pid }
      visible = !windows.isEmpty
      let candidates = windows.map {
        WindowCandidate(
          id: $0.windowID, pid: target.pid, frame: $0.frame, layer: Int($0.windowLayer))
      }
      if let chosen = WindowCandidate.select(
        candidates, pid: target.pid, focused: focused?.bounds),
        windowID == nil || windowID == chosen
      {
        found = windows.first { $0.windowID == chosen }
      }
      if found == nil, let frame = focused?.bounds {
        let parts = WindowCandidate.pieces(candidates, pid: target.pid, focused: frame)
        let largest = parts.max {
          $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height
        }
        if let largest, windowID == nil || windowID == largest.id,
          let display = content.displays.first(where: {
            $0.frame.contains(CGPoint(x: frame.midX, y: frame.midY))
          })
        {
          let ids = Set(parts.map(\.id))
          found = windows.first { $0.windowID == largest.id }
          joined = (display, windows.filter { ids.contains($0.windowID) })
        }
      }
      if found != nil { break }
    }
    guard let win = found else {
      if !visible {
        throw Problem("No shareable window in " + target.name + ". Bring it forward and try again.")
      }
      throw Problem(
        "Couldn’t isolate the active window. Bring one regular " + target.name + " window forward.")
    }
    try Task.checkCancellation()
    if let focused {
      guard CFEqual(try target.window(), focused) else { throw Problem("Sharing stopped.") }
    }
    guard target.valid else { throw Problem("The active app changed.") }
    let filter: SCContentFilter
    let config = SCStreamConfiguration()
    var area = win.frame
    if let joined, let frame = focused?.bounds {
      // Only this app’s windows are drawn. Anything else on the display stays out.
      area = frame
      filter = SCContentFilter(display: joined.display, including: joined.windows)
      config.sourceRect = frame.offsetBy(
        dx: -joined.display.frame.minX, dy: -joined.display.frame.minY)
    } else {
      filter = SCContentFilter(desktopIndependentWindow: win)
    }
    let scale = min(2, 1344 / max(area.width, area.height))
    config.width = Int(area.width * scale)
    config.height = Int(area.height * scale)
    config.showsCursor = false
    config.capturesAudio = false
    config.ignoreShadowsSingleWindow = true
    let image = try await SCScreenshotManager.captureImage(
      contentFilter: filter, configuration: config)
    try Task.checkCancellation()
    guard target.valid else { throw Problem("The active app changed during capture. Try again.") }
    if let focused {
      guard CFEqual(try target.window(), focused) else {
        throw Problem("The focused window changed. Try again.")
      }
    }
    guard let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    else { throw Problem("Couldn’t prepare the window image.") }
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .fast
    try VNImageRequestHandler(cgImage: image).perform([request])
    let ocr =
      request.results?.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
      ?? ""
    try Task.checkCancellation()
    let frame = ScreenImage(
      png: png, ocr: String(ocr.prefix(2500)), rect: area, windowID: win.windowID,
      focusedWindow: focused,
      capturedAt: ProcessInfo.processInfo.systemUptime)
    try frame.validate(target)
    return frame
  }
}
