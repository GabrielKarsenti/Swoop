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
  let closeButton = PillCloseButton(frame: NSRect(x: 5, y: 27, width: 24, height: 24))
  var onClose: (() -> Void)?
  private(set) var message = ""
  /// The buttons under a step that waits for a yes, the same as on the phone.
  let noButton = ReviewButton(title: "Cancel", target: nil, action: nil)
  let yesButton = ReviewButton(title: "Do It", target: nil, action: nil)
  /// The step they are for.
  private(set) var request: Proposal?
  private var since = 0.0
  var onAnswer: ((Proposal, Bool) -> Void)?
  /// Which edge of the pill stays still.
  var side: () -> PillLayout.Side = { .left }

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
    panel.canHide = false
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    panel.isReleasedWhenClosed = false
    panel.isRestorable = false
    panel.appearance = NSAppearance(named: .darkAqua)
    panel.contentView = surface
    panel.bar = pill
    // Its close button leaves the keyboard where it is. Selecting words brings it here.
    panel.becomesKeyOnlyIfNeeded = true
    panel.hasLetters = { [weak self] in self?.text.hasLetters(at: $0) == true }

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
    scroll.frame = NSRect(
      x: 1 + Self.lead, y: 3, width: surface.bounds.width - 2 - Self.lead, height: surface.bounds.height - 6)
    scroll.autoresizingMask = [.width, .height]
    scroll.drawsBackground = false
    scroll.borderType = .noBorder
    scroll.scrollerStyle = .overlay
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.documentView = text
    // As wide as what shows of it, or the end of a full line is cut off.
    text.setFrameSize(NSSize(width: scroll.contentSize.width, height: text.frame.height))
    surface.addSubview(scroll)
    closeButton.title = ""
    closeButton.isBordered = false
    closeButton.focusRingType = .none
    closeButton.setAccessibilityLabel("Close answer")
    closeButton.autoresizingMask = [.minYMargin]
    closeButton.target = self
    closeButton.action = #selector(pressClose)
    surface.addSubview(closeButton)
    yesButton.primary = true
    yesButton.action = #selector(pressYes)
    noButton.action = #selector(pressNo)
    for (i, button) in [yesButton, noButton].enumerated() {
      button.isBordered = false
      button.focusRingType = .none
      button.target = self
      button.isHidden = true
      button.autoresizingMask = [.minXMargin, .maxYMargin]
      button.frame = NSRect(x: surface.bounds.width - 100 - CGFloat(i) * 96, y: 12, width: 88, height: 28)
      surface.addSubview(button)
    }
  }
  @objc private func pressClose() { onClose?() }
  @objc private func pressNo() { if let request { onAnswer?(request, false) } }
  @objc private func pressYes() {
    // It can come up right under a click that was meant for something else.
    guard let request, ProcessInfo.processInfo.systemUptime - since > 0.4 else { return }
    onAnswer?(request, true)
  }
  func contains(_ place: NSPoint) -> Bool { panel.isVisible && panel.frame.contains(place) }

  /// Match the pill. Leaves an unchanged box alone, so reading and dragging are not disturbed.
  func update() {
    guard let host = pill.window, host.isVisible, let message = pill.overflow else {
      close()
      return
    }
    let waiting = pill.session.proposal
    guard message != self.message || waiting?.id != request?.id || panel.parent == nil else { return }
    fill(message, for: waiting)
    place()
    if panel.parent == nil { host.addChildWindow(panel, ordered: .above) }
  }

  func fill(_ message: String, for request: Proposal? = nil) {
    self.message = message
    if request?.id != self.request?.id { since = ProcessInfo.processInfo.systemUptime }
    self.request = request
    yesButton.title = request?.yes?.button ?? "Do It"
    for button in [yesButton, noButton] { button.isHidden = request == nil }
    // The words end where the buttons begin.
    scroll.frame = NSRect(
      x: 1 + Self.lead, y: 3 + foot, width: surface.bounds.width - 2 - Self.lead, height: max(0, surface.bounds.height - 6 - foot))
    text.textStorage?.setAttributedString(Self.styled(message))
    text.scroll(.zero)
  }
  /// The rest of a list item lines up with its first words.
  private static func styled(_ message: String) -> NSAttributedString {
    let out = NSMutableAttributedString()
    let font = NSFont.systemFont(ofSize: 13)
    let lines = message.components(separatedBy: "\n")
    for (i, line) in lines.enumerated() {
      var line = line
      let style = NSMutableParagraphStyle()
      if let mark = line.range(of: #"^\s*([-*•]|\d{1,3}[.)])\s+"#, options: .regularExpression) {
        let point = line[mark].trimmingCharacters(in: .whitespaces)
        let indent = String(line[mark].prefix { $0.isWhitespace })
        let lead = indent + (point == "-" || point == "*" ? "•" : point) + " "
        line = lead + line[mark.upperBound...]
        style.headIndent = ceil((lead as NSString).size(withAttributes: [.font: font]).width)
      }
      out.append(
        NSAttributedString(
          string: line + (i + 1 < lines.count ? "\n" : ""),
          attributes: [.font: font, .foregroundColor: tone(236), .paragraphStyle: style]))
    }
    return out
  }
  /// Room for the close button, left of the text.
  private static let lead: CGFloat = 18
  /// Room for the buttons, under the text.
  private var foot: CGFloat { request == nil ? 0 : 42 }
  /// What the box adds on both sides of its text.
  private static let sides: CGFloat = 2 + lead + 14 * 2
  /// As narrow as its lines allow.
  func width(in room: CGFloat) -> CGFloat {
    guard let words = text.textStorage else { return PillLayout.answerWidth }
    let whole = words.string as NSString
    var lines = [CGFloat]()
    whole.enumerateSubstrings(in: NSRange(location: 0, length: whole.length), options: .byParagraphs) { _, range, _, _ in
      lines.append(ceil(words.attributedSubstring(from: range).size().width) + 2)
    }
    return PillLayout.answerWidth(lines: lines, sides: Self.sides, in: room) { width in
      ceil(
        words.boundingRect(
          with: NSSize(width: width - Self.sides, height: .greatestFiniteMagnitude),
          options: [.usesLineFragmentOrigin, .usesFontLeading]
        ).height) + self.text.textContainerInset.height * 2 + 6 + self.foot
    }
  }

  /// Text height at the box width, including the space around it and the buttons.
  var height: CGFloat {
    guard let layout = text.layoutManager, let container = text.textContainer else { return 60 }
    layout.ensureLayout(for: container)
    return ceil(layout.usedRect(for: container).height) + text.textContainerInset.height * 2 + 6 + foot
  }

  func place() {
    guard let host = pill.window, !message.isEmpty,
      let screen = host.screen ?? NSScreen.main
    else { return }
    let width = width(in: screen.visibleFrame.width)
    // The text wraps at the new width first, and then its height is known.
    if panel.frame.width != width { panel.setContentSize(NSSize(width: width, height: panel.frame.height)) }
    size = NSSize(width: width, height: height)
    follow()
  }
  /// How big the words need it to be.
  private var size = NSSize.zero
  /// Next to the pill, on the side with room. Quick enough for every step of a drag.
  func follow() {
    guard let host = pill.window, !message.isEmpty, size.width > 0, let screen = host.screen ?? NSScreen.main else { return }
    let next = PillLayout.answer(height: size.height, width: size.width, by: host.frame, side: side(), in: screen.visibleFrame)
    if next != panel.frame { panel.setFrame(next, display: true) }
  }

  func close() {
    guard panel.parent != nil || !message.isEmpty else { return }
    panel.parent?.removeChildWindow(panel)
    panel.orderOut(nil)
    message = ""
    request = nil
    text.string = ""
  }
}
