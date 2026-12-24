import AppKit
import ImageIO
import Policy
import Vision

/// A picture the user pasted in the bar. It is only ever in memory.
struct PastedImage {
  let picture: CGImage
  /// How many can wait in the bar.
  static let most = 4
  /// The longest side. Claude sees no more than this, and the model on this Mac takes 2.5 million dots.
  private static let side = 1568

  static func read(_ board: NSPasteboard) -> [PastedImage] {
    // Files copied in Finder.
    let files =
      (board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? [])
      .filter { Clip.isPicture(file: $0.path) }
    if !files.isEmpty {
      return files.prefix(most).compactMap { CGImageSourceCreateWithURL($0 as CFURL, nil).flatMap(PastedImage.init) }
    }
    guard Clip.prefersImage(over: board.string(forType: .string)) else { return [] }
    for kind in ["public.png", "public.jpeg", "public.heic", "public.tiff", "com.compuserve.gif", "org.webmproject.webp"] {
      if let data = board.data(forType: .init(kind)), let source = CGImageSourceCreateWithData(data as CFData, nil),
        let image = PastedImage(source)
      {
        return [image]
      }
    }
    return []
  }
  init?(_ source: CGImageSource) {
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: Self.side,
    ]
    guard let small = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
      // Clear parts would come out black.
      let area = CGContext(
        data: nil, width: small.width, height: small.height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { return nil }
    let bounds = CGRect(x: 0, y: 0, width: small.width, height: small.height)
    area.setFillColor(.white)
    area.fill(bounds)
    area.draw(small, in: bounds)
    guard let flat = area.makeImage() else { return nil }
    picture = flat
  }
  var jpeg: Data? {
    NSBitmapImageRep(cgImage: picture).representation(using: .jpeg, properties: [.compressionFactor: 0.82])
  }
  var png: Data? { NSBitmapImageRep(cgImage: picture).representation(using: .png, properties: [:]) }
  /// The words in it, for the model on this Mac.
  var words: String {
    let request = VNRecognizeTextRequest()
    try? VNImageRequestHandler(cgImage: picture).perform([request])
    return request.results?.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n") ?? ""
  }
}

@MainActor
extension Session {
  /// The pictures waiting in the bar go with the request that is being sent.
  @discardableResult
  func attach() -> Bool {
    guard !pasted.isEmpty else { return false }
    let now = ProcessInfo.processInfo.systemUptime
    unsent += pasted
    about = (busy ? about : []) + pasted
    aboutSince = now
    broughtImages = true
    pasted = []
    return true
  }
  /// “What about the second one?” is still about the pictures from a moment ago.
  func recallImages() {
    let recent = ProcessInfo.processInfo.systemUptime - aboutSince < 600
    if !recent { about = [] }
    broughtImages = false
    unsent = about
  }
  func dropImages() {
    pasted = []
    unsent = []
    about = []
  }
  /// Without Claude, the model on this Mac looks at the picture.
  func describe(_ text: String, id: UUID) async throws {
    let images = about
    status = "Reading the image…"
    let (png, words) = await Task.detached(priority: .userInitiated) {
      (images.first?.png, images.map(\.words).joined(separator: "\n\n"))
    }.value
    try check(id)
    status = "Answering on this Mac…"
    let reply = try await think(Request(op: "ask", text: text, ocr: String(words.prefix(2500)), image: png))
    try check(id)
    answered = true
    result = Places.settled(reply.text ?? "") ?? "I can’t tell from the image without Claude."
    if images.count > 1 { notice = "I could only look at the first image without Claude." }
  }
}

/// A small copy of a pasted picture in the bar. Clicking it takes the picture out again.
@MainActor
final class ImageChip: NSButton {
  static let side: CGFloat = 22
  private let picture: NSImage
  init(_ image: PastedImage, number: Int) {
    picture = NSImage(cgImage: image.picture, size: NSSize(width: image.picture.width, height: image.picture.height))
    super.init(frame: NSRect(x: 0, y: 0, width: Self.side, height: Self.side))
    title = ""
    isBordered = false
    focusRingType = .none
    setAccessibilityLabel("Remove image \(number)")
  }
  required init?(coder: NSCoder) { fatalError() }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func draw(_ dirtyRect: NSRect) {
    let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 5, yRadius: 5)
    NSGraphicsContext.saveGraphicsState()
    shape.addClip()
    // Fill the square with the middle of the picture.
    let scale = max(bounds.width / picture.size.width, bounds.height / picture.size.height)
    let size = NSSize(width: picture.size.width * scale, height: picture.size.height * scale)
    NSGraphicsContext.current?.imageInterpolation = .high
    picture.draw(
      in: NSRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2, width: size.width, height: size.height),
      from: .zero, operation: .sourceOver, fraction: isHighlighted ? 0.6 : 1, respectFlipped: true, hints: nil)
    NSGraphicsContext.restoreGraphicsState()
    NSColor(white: 1, alpha: 0.35).setStroke()
    shape.stroke()
    // The little ×.
    let badge = NSRect(x: bounds.maxX - 10, y: isFlipped ? 0 : bounds.maxY - 10, width: 10, height: 10)
    NSColor(white: 0.08, alpha: 0.85).setFill()
    NSBezierPath(ovalIn: badge).fill()
    let cross = NSBezierPath()
    let inner = badge.insetBy(dx: 3.2, dy: 3.2)
    cross.move(to: NSPoint(x: inner.minX, y: inner.minY))
    cross.line(to: NSPoint(x: inner.maxX, y: inner.maxY))
    cross.move(to: NSPoint(x: inner.minX, y: inner.maxY))
    cross.line(to: NSPoint(x: inner.maxX, y: inner.minY))
    cross.lineWidth = 1.1
    NSColor.white.setStroke()
    cross.stroke()
  }
}
