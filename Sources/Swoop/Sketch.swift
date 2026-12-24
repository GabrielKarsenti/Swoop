import AppKit
import Policy

/// Drawings over everything on the screen. Clicks go through them, and they never end up in the
/// pictures Claude gets, since those hold one window only.
@MainActor
enum Sketch {
  enum Shape {
    case ring(CGRect, String)
    case arrow(CGPoint, CGPoint, String)
    case note(CGPoint, String)
    /// Where it is, on a screen measured from its top left corner.
    var bounds: CGRect {
      switch self {
      case .ring(let rect, _): return rect
      case .arrow(let from, let to, _):
        return CGRect(x: min(from.x, to.x), y: min(from.y, to.y), width: abs(from.x - to.x) + 1, height: abs(from.y - to.y) + 1)
      case .note(let point, _): return CGRect(origin: point, size: CGSize(width: 1, height: 1))
      }
    }
  }
  private static var panels = [NSPanel]()
  private static var scrolling: Any?
  private static var count = 0
  static var isShowing: Bool { !panels.isEmpty }

  static func clear() {
    panels.forEach { $0.orderOut(nil) }
    panels = []
    if let scrolling { NSEvent.removeMonitor(scrolling) }
    scrolling = nil
  }
  /// `lesson` stays up until the user has done it. The rest goes when they scroll, or after a minute.
  static func add(_ shape: Shape, lesson: Bool = false) {
    let middle = CGPoint(x: shape.bounds.midX, y: shape.bounds.midY)
    guard let screen = NSScreen.screens.first(where: { Desktop.flip($0.frame).contains(middle) }) ?? NSScreen.main else { return }
    let area = Desktop.flip(screen.frame)
    let panel = panels.first { $0.frame == screen.frame } ?? open(on: screen)
    (panel.contentView as? SketchView)?.add(shape, moved: CGPoint(x: -area.minX, y: -area.minY))
    panel.orderFrontRegardless()
    count += 1
    guard !lesson else { return }
    let mine = count
    DispatchQueue.main.asyncAfter(deadline: .now() + 60) { if count == mine { clear() } }
    guard scrolling == nil else { return }
    scrolling = NSEvent.addGlobalMonitorForEvents(matching: .scrollWheel) { event in
      guard abs(event.scrollingDeltaY) + abs(event.scrollingDeltaX) > 2 else { return }
      MainActor.assumeIsolated { clear() }
    }
  }
  private static func open(on screen: NSScreen) -> NSPanel {
    let panel = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.title = "Swoop drawing"
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.level = .popUpMenu
    panel.ignoresMouseEvents = true
    panel.isReleasedWhenClosed = false
    panel.animationBehavior = .none
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    panel.contentView = SketchView(frame: NSRect(origin: .zero, size: screen.frame.size))
    panel.setFrame(screen.frame, display: false)
    panels.append(panel)
    return panel
  }
}

/// Measured from the top left, like the windows it draws on.
@MainActor
final class SketchView: NSView {
  private static let ink = NSColor(red: 1, green: 0.42, blue: 0.2, alpha: 1)
  /// Dark enough for white words.
  private static let paper = NSColor(red: 0.77, green: 0.25, blue: 0.05, alpha: 1)
  private static let font = NSFont.systemFont(ofSize: 14, weight: .semibold)
  /// Rings and arrows, which no label may cover.
  private var drawn = [CGRect]()
  private var labels = [(text: String, mark: CGRect, over: Bool)]()
  private var tags = [NSView]()
  private var leaders = [CALayer]()
  override var isFlipped: Bool { true }
  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true
  }
  required init?(coder: NSCoder) { fatalError() }

  func add(_ shape: Sketch.Shape, moved: CGPoint) {
    func here(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x + moved.x, y: point.y + moved.y) }
    switch shape {
    case .ring(let rect, let text):
      let place = CGRect(origin: here(rect.origin), size: rect.size).insetBy(dx: -5, dy: -5)
      drawn.append(place)
      // Small things get an oval, wide ones a rounded box.
      let radius = min(place.height, place.width) / 2
      stroke(CGPath(roundedRect: place, cornerWidth: min(radius, 18), cornerHeight: min(radius, 18), transform: nil))
      if !text.isEmpty { labels.append((text, place, false)) }
    case .arrow(let from, let to, let text):
      let (start, end) = (here(from), here(to))
      let path = CGMutablePath()
      path.move(to: start)
      // A slight bend reads as drawn, not as part of the window.
      let bend = CGPoint(x: (start.x + end.x) / 2 - (end.y - start.y) * 0.12, y: (start.y + end.y) / 2 + (end.x - start.x) * 0.12)
      path.addQuadCurve(to: end, control: bend)
      let angle = atan2(end.y - bend.y, end.x - bend.x)
      for side in [-0.5, 0.5] {
        path.move(to: end)
        path.addLine(to: CGPoint(x: end.x - 16 * cos(angle + side), y: end.y - 16 * sin(angle + side)))
      }
      stroke(path)
      // Its own words don't cover it.
      for step in 1...20 {
        let t = Double(step) / 20
        let x = (1 - t) * (1 - t) * start.x + 2 * t * (1 - t) * bend.x + t * t * end.x
        let y = (1 - t) * (1 - t) * start.y + 2 * t * (1 - t) * bend.y + t * t * end.y
        drawn.append(CGRect(x: x - 5, y: y - 5, width: 10, height: 10))
      }
      if !text.isEmpty { labels.append((text, CGRect(origin: start, size: .zero).insetBy(dx: -4, dy: -4), false)) }
    case .note(let point, let text):
      labels.append((text, CGRect(origin: here(point), size: .zero), true))
    }
    arrange()
  }
  /// Every new mark can be in the way of an older label, so all of them find their place again.
  private func arrange() {
    tags.forEach { $0.removeFromSuperview() }
    leaders.forEach { $0.removeFromSuperlayer() }
    (tags, leaders) = ([], [])
    var taken = drawn
    for item in labels { taken.append(label(item.text, beside: item.mark, over: item.over, taken: taken)) }
  }
  private func stroke(_ path: CGPath) {
    let calm = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    // A light edge keeps it visible on any color.
    for (color, width) in [(NSColor.white.withAlphaComponent(0.85), 7.0), (Self.ink, 3.5)] {
      let line = CAShapeLayer()
      line.frame = bounds
      line.path = path
      line.fillColor = nil
      line.strokeColor = color.cgColor
      line.lineWidth = width
      line.lineCap = .round
      line.lineJoin = .round
      layer?.addSublayer(line)
      guard !calm else { continue }
      let draw = CABasicAnimation(keyPath: "strokeEnd")
      draw.fromValue = 0
      draw.toValue = 1
      draw.duration = 0.35
      draw.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
      line.add(draw, forKey: "draw")
    }
  }
  /// The words go where they cover nothing that was drawn, and stay on the screen.
  private func label(_ text: String, beside mark: CGRect, over: Bool, taken: [CGRect]) -> CGRect {
    let words = NSTextField(wrappingLabelWithString: text)
    words.font = Self.font
    words.textColor = .white
    words.preferredMaxLayoutWidth = 260
    let fitted = words.sizeThatFits(NSSize(width: 260, height: 400))
    let size = CGSize(width: ceil(fitted.width) + 22, height: ceil(fitted.height) + 14)
    let room = bounds.insetBy(dx: 8, dy: 8)
    var places = [
      CGPoint(x: mark.maxX + 10, y: mark.midY - size.height / 2), CGPoint(x: mark.minX, y: mark.maxY + 9),
      CGPoint(x: mark.minX, y: mark.minY - size.height - 9), CGPoint(x: mark.minX - size.width - 10, y: mark.midY - size.height / 2),
    ]
    // Close together, such as buttons in a toolbar: further away, with a line to it.
    for row in 1...4 {
      let away = Double(row) * (size.height + 8) + 9
      for x in [mark.minX, mark.maxX - size.width] {
        places += [CGPoint(x: x, y: mark.maxY + away), CGPoint(x: x, y: mark.minY - size.height - away)]
      }
    }
    if over { places.insert(CGPoint(x: mark.midX - size.width / 2, y: mark.midY - size.height / 2), at: 0) }
    let spots = places.map { CGRect(origin: $0, size: size) }
    var place =
      spots.first { spot in room.contains(spot) && !taken.contains { $0.intersects(spot) } }
      ?? spots.first(where: room.contains) ?? spots[0]
    place.origin.x = min(max(room.minX, place.minX), max(room.minX, room.maxX - size.width))
    place.origin.y = min(max(room.minY, place.minY), max(room.minY, room.maxY - size.height))
    if !over { connect(place, to: mark) }
    let tag = NSView(frame: place)
    tag.wantsLayer = true
    tag.layer?.backgroundColor = Self.paper.cgColor
    tag.layer?.cornerRadius = 9
    tag.layer?.borderWidth = 1.5
    tag.layer?.borderColor = NSColor.white.withAlphaComponent(0.85).cgColor
    words.frame = NSRect(x: 11, y: 7, width: ceil(fitted.width), height: ceil(fitted.height))
    tag.addSubview(words)
    addSubview(tag)
    tags.append(tag)
    return place
  }
  private func connect(_ place: CGRect, to mark: CGRect) {
    let below = place.minY > mark.maxY + 14
    guard below || place.maxY < mark.minY - 14 else { return }
    let path = CGMutablePath()
    let x = min(max(mark.midX, place.minX + 12), place.maxX - 12)
    path.move(to: CGPoint(x: x, y: below ? place.minY : place.maxY))
    path.addLine(to: CGPoint(x: mark.midX, y: below ? mark.maxY : mark.minY))
    let line = CAShapeLayer()
    line.frame = bounds
    line.path = path
    line.strokeColor = Self.paper.cgColor
    line.lineWidth = 2
    layer?.addSublayer(line)
    leaders.append(line)
  }
}

/// What the user does while Swoop waits for them during a lesson.
@MainActor
final class Pupil {
  private var monitor: Any?
  private(set) var clicks = [CGPoint]()
  private(set) var typed = -1.0
  private(set) var scrolled = -1.0
  init() {
    monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseUp, .keyDown, .scrollWheel]) { [weak self] event in
      let place = event.cgEvent?.location ?? .zero
      let kind = event.type
      MainActor.assumeIsolated {
        let now = ProcessInfo.processInfo.systemUptime
        switch kind {
        case .leftMouseUp: self?.clicks.append(place)
        case .keyDown: self?.typed = now
        default: self?.scrolled = now
        }
      }
    }
  }
  func stop() {
    if let monitor { NSEvent.removeMonitor(monitor) }
    monitor = nil
  }
  #if LAB
    func act(_ point: CGPoint) { clicks.append(point) }
    static weak var current: Pupil?
    static var place = CGRect.zero
  #endif
}
