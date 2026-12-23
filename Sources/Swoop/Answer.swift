import AppKit
import Policy

/// Read-only and selectable. Typing here starts the next request in the pill.
@MainActor
final class AnswerText: NSTextView {
  var onType: ((NSEvent) -> Void)?
  // Arrows, Home, End and the page keys keep scrolling the answer.
  private static let scrolling: Set<UInt16> = [115, 116, 119, 121, 123, 124, 125, 126]
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func keyDown(with event: NSEvent) {
    if Self.scrolling.contains(event.keyCode) || event.modifierFlags.contains(.command) {
      super.keyDown(with: event)
    } else {
      onType?(event)
    }
  }
}

private final class AnswerSurface: NSView {
  override func draw(_ dirtyRect: NSRect) {
    let shape = NSBezierPath(
      roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 14, yRadius: 14)
    tone(48).setFill()
    shape.fill()
    tone(88).setStroke()
    shape.stroke()
  }
}

/// A temporary box attached to the pill. It holds text only while it is open.
@MainActor
final class AnswerBox {
  let panel: SwoopPanel
  let surface: NSView = AnswerSurface(
    frame: NSRect(x: 0, y: 0, width: PillLayout.answerWidth, height: 60))
  private let scroll = NSScrollView()
  private let text = AnswerText(
    frame: NSRect(x: 0, y: 0, width: PillLayout.answerWidth, height: 60))
  private unowned let pill: PillView
  var message: String { text.string }

  init(pill: PillView) {
    self.pill = pill
    panel = SwoopPanel(
      contentRect: surface.bounds, styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered, defer: true)
    panel.title = "Swoop answer"
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    panel.animationBehavior = .none
    panel.level = .floating
    panel.isFloatingPanel = true
    panel.hidesOnDeactivate = false
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    panel.isReleasedWhenClosed = false
    panel.isRestorable = false
    panel.appearance = NSAppearance(named: .darkAqua)
    panel.contentView = surface

    text.isEditable = false
    text.isSelectable = true
    text.isRichText = false
    text.drawsBackground = false
    text.isVerticallyResizable = true
    text.isHorizontallyResizable = false
    text.autoresizingMask = [.width]
    text.maxSize = NSSize(
      width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    text.textContainer?.widthTracksTextView = true
    text.textContainer?.lineFragmentPadding = 0
    text.textContainerInset = NSSize(width: 14, height: 11)
    text.font = .systemFont(ofSize: 13)
    text.textColor = tone(236)
    text.setAccessibilityLabel("Answer")
    text.onType = { [weak self] event in
      guard let pill = self?.pill else { return }
      pill.window?.makeKey()
      pill.keyDown(with: event)
    }
    scroll.frame = surface.bounds.insetBy(dx: 1, dy: 3)
    scroll.autoresizingMask = [.width, .height]
    scroll.drawsBackground = false
    scroll.borderType = .noBorder
    scroll.scrollerStyle = .overlay
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.documentView = text
    surface.addSubview(scroll)
  }

  /// Match the pill. Leaves an unchanged box alone, so reading and dragging are not disturbed.
  func update() {
    guard let host = pill.window, host.isVisible, let message = pill.overflow else {
      close()
      return
    }
    guard message != self.message || panel.parent == nil else { return }
    fill(message)
    place()
    if panel.parent == nil { host.addChildWindow(panel, ordered: .above) }
  }

  func fill(_ message: String) {
    text.string = message
    text.scroll(.zero)
  }

  /// Text height at the box width, including the space around it.
  var height: CGFloat {
    guard let layout = text.layoutManager, let container = text.textContainer else { return 60 }
    layout.ensureLayout(for: container)
    return ceil(layout.usedRect(for: container).height) + text.textContainerInset.height * 2 + 6
  }

  func place() {
    guard let host = pill.window, !message.isEmpty,
      let screen = host.screen ?? NSScreen.main
    else { return }
    panel.setFrame(
      PillLayout.answer(height: height, by: host.frame, in: screen.visibleFrame), display: true)
  }

  func close() {
    guard panel.parent != nil || !message.isEmpty else { return }
    panel.parent?.removeChildWindow(panel)
    panel.orderOut(nil)
    text.string = ""
  }
}
