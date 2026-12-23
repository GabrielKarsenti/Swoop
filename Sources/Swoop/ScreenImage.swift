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
    try Task.checkCancellation()
    let focused = AXIsProcessTrusted() ? try target.window() : nil
    if let pinned {
      guard let focused, CFEqual(focused, pinned) else {
        throw Problem("The shared window changed.")
      }
    }
    let content = try await SCShareableContent.excludingDesktopWindows(
      true, onScreenWindowsOnly: true)
    let windows = content.windows.filter { $0.owningApplication?.processID == target.pid }
    let candidates = windows.map {
      WindowCandidate(id: $0.windowID, pid: target.pid, frame: $0.frame, layer: Int($0.windowLayer))
    }
    guard
      let chosen = WindowCandidate.select(candidates, pid: target.pid, focused: focused?.bounds),
      windowID == nil || windowID == chosen,
      let win = windows.first(where: { $0.windowID == chosen })
    else {
      if windows.isEmpty {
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
    let filter = SCContentFilter(desktopIndependentWindow: win)
    let config = SCStreamConfiguration()
    let scale = min(2, 1344 / max(win.frame.width, win.frame.height))
    config.width = Int(win.frame.width * scale)
    config.height = Int(win.frame.height * scale)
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
      png: png, ocr: String(ocr.prefix(2500)), rect: win.frame, windowID: win.windowID,
      focusedWindow: focused,
      capturedAt: ProcessInfo.processInfo.systemUptime)
    try frame.validate(target)
    return frame
  }
}
