import AppKit
import Combine
import Policy

func tone(_ level: CGFloat) -> NSColor {
  let c = level / 255
  return NSColor(srgbRed: c, green: c, blue: c, alpha: 1)
}

/// A single 36-point-high surface. The ends are semicircles, with a thin
/// reflected edge and a very slight falloff towards either end.
private enum PillSurface {
  static func paint(in rect: NSRect) {
    let outline = NSBezierPath(
      roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2)
    NSGraphicsContext.saveGraphicsState()
    outline.addClip()
    let values: [CGFloat] = [
      114.8, 85.5, 63.5, 59, 56.3, 55.8, 58.0, 60.25, 61.6, 64, 66.5, 68.5, 91.5, 116.8,
    ]
    let stops: [CGFloat] = [
      0.5, 1.5, 2.5, 5.5, 10.5, 15.5, 36.5, 58.5, 62.5, 65.5, 67.5, 69.5, 70.5, 71.5,
    ].map { $0 / 72.0 }
    NSGradient(colors: values.map(tone), atLocations: stops, colorSpace: .sRGB)?
      .draw(
        from: NSPoint(x: rect.midX, y: rect.minY), to: NSPoint(x: rect.midX, y: rect.maxY),
        options: [.drawsBeforeStartingLocation, .drawsAfterEndingLocation])
    let shade = NSColor.black.withAlphaComponent(0.064)
    let clear = NSColor.black.withAlphaComponent(0)
    NSGradient(
      colors: [shade, clear, clear, shade], atLocations: [0, 0.085, 0.915, 1], colorSpace: .sRGB)?
      .draw(in: rect, angle: 0)
    // Wrap the highlight around the ends without adding a second horizontal border.
    for side in [-1, 1] {
      NSGraphicsContext.saveGraphicsState()
      let left = side < 0
      let clip = NSRect(
        x: left ? rect.minX : rect.maxX - 18, y: rect.minY, width: 18, height: rect.height)
      NSBezierPath(rect: clip).addClip()
      let path = NSBezierPath(
        roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 17.5, yRadius: 17.5)
      path.lineWidth = 1
      NSColor.white.withAlphaComponent(0.043).setStroke()
      path.stroke()
      let rim = NSBezierPath(roundedRect: rect, xRadius: 18, yRadius: 18)
      rim.lineWidth = 1.7
      if let context = NSGraphicsContext.current?.cgContext {
        context.setLineWidth(rim.lineWidth)
        context.addPath(rim.cgPath)
        context.replacePathWithStrokedPath()
        context.clip()
        NSGradient(
          colors: [tone(103), tone(72), tone(58), tone(73), tone(106)],
          atLocations: [0, 0.18, 0.50, 0.82, 1], colorSpace: .sRGB)?.draw(in: rect, angle: 90)
      }
      NSGraphicsContext.restoreGraphicsState()
    }
    NSGraphicsContext.restoreGraphicsState()
  }
}

@MainActor
final class MicButton: NSButton {
  override var isFlipped: Bool { false }
  enum State { case ready, recording, working, review, speaking }
  var activity: State = .ready { didSet { needsDisplay = true } }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func draw(_ dirtyRect: NSRect) {
    let center = NSPoint(x: bounds.midX, y: bounds.midY)
    let color = isHighlighted ? NSColor.white : tone(199)
    if isHighlighted {
      NSColor.white.withAlphaComponent(0.08).setFill()
      NSBezierPath(ovalIn: bounds.insetBy(dx: 4, dy: 4)).fill()
    }
    switch activity {
    case .ready:
      color.setStroke()
      let mic = NSBezierPath(
        roundedRect: NSRect(x: center.x - 2.67, y: center.y - 1.63, width: 5.34, height: 8.09),
        xRadius: 2.66, yRadius: 2.66)
      mic.lineWidth = 1.23
      mic.stroke()
      let base = NSBezierPath()
      let x = center.x
      let y = center.y
      base.lineCapStyle = .round
      base.lineWidth = 1.24
      base.move(to: NSPoint(x: x - 4.87, y: y - 1.21))
      base.curve(
        to: NSPoint(x: x, y: y - 4.51), controlPoint1: NSPoint(x: x - 4.38, y: y - 3.18),
        controlPoint2: NSPoint(x: x - 2.65, y: y - 4.51))
      base.curve(
        to: NSPoint(x: x + 4.87, y: y - 1.21), controlPoint1: NSPoint(x: x + 2.65, y: y - 4.51),
        controlPoint2: NSPoint(x: x + 4.38, y: y - 3.18))
      base.move(to: NSPoint(x: x, y: y - 4.51))
      base.line(to: NSPoint(x: x, y: y - 6.63))
      base.stroke()
    case .recording, .working, .speaking:
      (activity == .recording ? NSColor.systemRed : color).setFill()
      NSBezierPath(roundedRect: bounds.insetBy(dx: 13, dy: 13), xRadius: 2, yRadius: 2).fill()
    case .review:
      color.setFill()
      for dx in [-4.0, 0, 4.0] {
        NSBezierPath(
          ovalIn: NSRect(x: center.x + dx - 1.05, y: center.y - 1.05, width: 2.1, height: 2.1)
        ).fill()
      }
    }
  }
}

@MainActor
final class PillCloseButton: NSButton {
  private var hovered = false { didSet { needsDisplay = true } }
  private var hoverArea: NSTrackingArea?
  override var isFlipped: Bool { false }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func updateTrackingAreas() {
    if let hoverArea { removeTrackingArea(hoverArea) }
    let area = NSTrackingArea(
      rect: .zero, options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect],
      owner: self, userInfo: nil)
    addTrackingArea(area)
    hoverArea = area
    super.updateTrackingAreas()
  }
  override func mouseEntered(with event: NSEvent) { hovered = true }
  override func mouseExited(with event: NSEvent) { hovered = false }
  override func draw(_ dirtyRect: NSRect) {
    let center = NSPoint(x: bounds.midX, y: bounds.midY)
    let dot = NSBezierPath(ovalIn: bounds.insetBy(dx: 4, dy: 4))
    NSColor.white.withAlphaComponent(isHighlighted ? 0.28 : (hovered ? 0.20 : 0.085)).setFill()
    dot.fill()
    let cross = NSBezierPath()
    cross.lineCapStyle = .round
    cross.lineWidth = 1.25
    for sign: CGFloat in [-1, 1] {
      cross.move(to: .init(x: center.x - 2.7, y: center.y - 2.7 * sign))
      cross.line(to: .init(x: center.x + 2.7, y: center.y + 2.7 * sign))
    }
    (hovered || isHighlighted ? NSColor.white : tone(207)).setStroke()
    cross.stroke()
  }
}

@MainActor
final class PillView: NSView, NSTextFieldDelegate {
  let session: Session
  let microphone = MicButton(frame: NSRect(x: 204, y: 0, width: 36, height: 36))
  let closeButton = PillCloseButton(frame: NSRect(x: 3, y: 7, width: 24, height: 24))
  private let input = NSTextField(frame: NSRect(x: 30, y: 9, width: 172, height: 18))
  var hasTypingFocus: Bool {
    guard editing, !input.isHidden, let editor = input.currentEditor() else { return false }
    return window?.firstResponder === editor && editor.isEditable
  }
  private var observation: AnyCancellable?
  private var editing = false
  private var displayText = ""
  var onVoice: (() -> Void)?
  var onMenu: (() -> NSMenu)?
  var onReview: ((Proposal) -> Void)?
  var onHide: (() -> Void)?
  var onSync: (() -> Void)?
  override var acceptsFirstResponder: Bool { true }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  init(session: Session) {
    self.session = session
    super.init(frame: NSRect(origin: .zero, size: PillLayout.size))
    closeButton.title = ""
    closeButton.isBordered = false
    closeButton.focusRingType = .none
    closeButton.setAccessibilityLabel("Close Swoop")
    closeButton.target = self
    closeButton.action = #selector(pressClose)
    addSubview(closeButton)
    microphone.title = ""
    microphone.isBordered = false
    microphone.focusRingType = .none
    microphone.target = self
    microphone.action = #selector(pressMicrophone)
    addSubview(microphone)
    input.isBordered = false
    input.bezelStyle = .squareBezel
    input.drawsBackground = false
    input.textColor = tone(236)
    input.font = .systemFont(ofSize: 13)
    input.placeholderAttributedString = NSAttributedString(
      string: "Type anything…",
      attributes: [.foregroundColor: tone(176), .font: NSFont.systemFont(ofSize: 13)])
    input.focusRingType = .none
    input.usesSingleLineMode = true
    input.cell?.isScrollable = true
    input.delegate = self
    input.setAccessibilityLabel("Command")
    input.isHidden = true
    addSubview(input)
    observation = session.objectWillChange.sink { [weak self] _ in
      DispatchQueue.main.async { self?.sync() }
    }
    sync()
  }
  required init?(coder: NSCoder) { fatalError() }
  /// The reply that fits in the bar. While the box holds an answer, the bar keeps the question.
  private var reply: String {
    session.result.isEmpty || session.answered && !session.prompt.isEmpty
      ? session.prompt : session.result
  }
  /// Text for the box below, or nil when the bar can show everything.
  var overflow: String? {
    guard !editing, session.typist == nil else { return nil }
    if let pending = session.proposal {
      // Show exactly what would be sent or deleted.
      guard let yes = pending.yes else { return nil }
      return pending.details + "\n\nSay “" + (yes == .delete ? "delete it" : "send it") + "” in "
        + pending.targetName + ", or say what to change."
    }
    let message = session.failed ? session.status : session.result
    guard !message.isEmpty else { return nil }
    if session.answered && !session.failed { return message }
    let width = (message as NSString).size(withAttributes: [
      .font: NSFont.systemFont(ofSize: 12.5, weight: .regular)
    ]).width
    return message.contains(where: \.isNewline) || width > input.frame.width - 1 ? message : nil
  }
  func sync() {
    defer { onSync?() }
    if session.busy || session.proposal != nil { endEditing() }
    var label = "Start voice"
    var state = MicButton.State.ready
    if session.recording, session.proposal == nil {
      state = .recording
      label = "Turn off the microphone"
      // What is being said comes first, then what Swoop is doing, then the last result.
      if !session.heard.isEmpty {
        displayText = session.heard
      } else if session.busy || session.failed || session.typist != nil {
        displayText = session.status
      } else {
        displayText = session.result.isEmpty ? "Listening…" : reply
      }
    } else if let pending = session.proposal {
      state = .review
      displayText =
        !session.heard.isEmpty
        ? session.heard : pending.yes == .send
          ? "Say “send it”" : pending.yes == .delete ? "Say “delete it”" : "Review · " + pending.title
      label = "Review proposed action"
    } else if session.busy {
      state = .working
      displayText = session.status
      label = "Cancel"
    } else if session.speaking {
      state = .speaking
      displayText = reply
      label = "Stop reading"
    } else if session.failed || session.status.hasPrefix("No speech") {
      displayText = session.status
    } else {
      displayText = reply
    }
    microphone.activity = state
    microphone.setAccessibilityLabel(label)
    input.frame.size.width = (session.live || session.share) ? 165 : 172
    let sharing = session.live ? "Live window sharing. " : (session.share ? "Share once. " : "")
    setAccessibilityLabel(sharing + (displayText.isEmpty ? "Swoop" : displayText))
    needsDisplay = true
  }
  override func draw(_ dirtyRect: NSRect) {
    PillSurface.paint(in: bounds)
    if session.live || session.share {
      let dot = NSBezierPath(ovalIn: NSRect(x: 198, y: 15.5, width: 5, height: 5))
      NSColor.systemCyan.setFill()
      NSColor.systemCyan.setStroke()
      if session.live { dot.fill() } else { dot.stroke() }
    }
    guard !editing, !displayText.isEmpty else { return }
    let line = displayText.split(whereSeparator: { $0.isNewline }).joined(separator: " ")
    let style = NSMutableParagraphStyle()
    style.lineBreakMode = session.recording && !session.heard.isEmpty ? .byTruncatingHead : .byTruncatingTail
    let attributes: [NSAttributedString.Key: Any] = [
      .font: NSFont.systemFont(ofSize: 12.5, weight: .regular),
      .foregroundColor: tone(230), .paragraphStyle: style,
    ]
    let text = line as NSString
    let h = ceil(text.size(withAttributes: attributes).height)
    text.draw(
      in: NSRect(x: 31, y: floor((bounds.height - h) / 2), width: input.frame.width - 1, height: h),
      withAttributes: attributes)
  }
  @objc func pressClose() { onHide?() }
  @objc func pressMicrophone() {
    if let request = session.proposal {
      onReview?(request)
    } else if session.speaking || (session.busy && !session.recording) {
      session.stop()
    } else {
      onVoice?()
    }
  }
  override func menu(for event: NSEvent) -> NSMenu? { onMenu?() }
  override func mouseDown(with event: NSEvent) {
    if event.modifierFlags.contains(.control) {
      rightMouseDown(with: event)
      return
    }
    if event.clickCount == 2 {
      beginEditing()
      return
    }
    window?.makeFirstResponder(self)
    window?.performDrag(with: event)
    if editing, window?.isVisible == true { beginEditing() }
  }
  override func keyDown(with event: NSEvent) {
    if event.keyCode == 53 {
      onHide?()
      return
    }
    guard !session.busy, session.proposal == nil, !event.modifierFlags.contains(.command),
      let text = event.characters, !text.isEmpty,
      text.unicodeScalars.contains(where: {
        !$0.properties.isWhitespace && $0.value >= 32 && $0.value < 0xF700
      })
    else { return }
    beginEditing()
    input.currentEditor()?.keyDown(with: event)
  }
  func beginEditing() {
    guard !session.busy, session.proposal == nil else { return }
    if !editing {
      if session.speaking { session.stop() }
      let newQuestion = !session.result.isEmpty || session.failed
      if newQuestion {
        session.prompt = ""
        session.result = ""
        session.failed = false
      }
      editing = true
      input.isHidden = false
      input.stringValue = session.prompt
      needsDisplay = true
    }
    if hasTypingFocus { return }
    window?.makeFirstResponder(input)
    if let editor = input.currentEditor() as? NSTextView {
      editor.insertionPointColor = .white
      editor.setSelectedRange(NSRange(location: (input.stringValue as NSString).length, length: 0))
    }
  }
  func endEditing() {
    guard editing else { return }
    editing = false
    if input.currentEditor() != nil { window?.makeFirstResponder(self) }
    input.isHidden = true
    input.stringValue = ""
    needsDisplay = true
  }
  func controlTextDidChange(_ obj: Notification) { session.prompt = input.stringValue }
  func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
    if selector == #selector(NSResponder.insertNewline(_:)) {
      session.prompt = input.stringValue
      endEditing()
      session.submit()
      return true
    }
    if selector == #selector(NSResponder.cancelOperation(_:)) {
      onHide?()
      return true
    }
    return false
  }
}
