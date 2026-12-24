import AppKit
import Combine
import Policy

func tone(_ level: CGFloat) -> NSColor {
  let c = level / 255
  return NSColor(srgbRed: c, green: c, blue: c, alpha: 1)
}

/// One surface, 36 points high for a single line and taller for more. The ends are round, with a
/// thin reflected edge and a very slight falloff towards either end.
private enum PillSurface {
  static func paint(in rect: NSRect) {
    let radius = min(PillLayout.size.height, rect.height) / 2
    let outline = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
    NSGraphicsContext.saveGraphicsState()
    outline.addClip()
    let values: [CGFloat] = [
      114.8, 85.5, 63.5, 59, 56.3, 55.8, 58.0, 60.25, 61.6, 64, 66.5, 68.5, 91.5, 116.8,
    ]
    // Half points from the bottom edge, or below zero, from the top edge. A taller pill keeps
    // the same edges and only its middle stretches.
    let full = rect.height * 2
    let stops: [CGFloat] = [
      0.5, 1.5, 2.5, 5.5, 10.5, 15.5, full * 0.507, -13.5, -9.5, -6.5, -4.5, -2.5, -1.5, -0.5,
    ].map { ($0 < 0 ? full + $0 : $0) / full }
    NSGradient(colors: values.map(tone), atLocations: stops, colorSpace: .sRGB)?
      .draw(
        from: NSPoint(x: rect.midX, y: rect.minY), to: NSPoint(x: rect.midX, y: rect.maxY),
        options: [.drawsBeforeStartingLocation, .drawsAfterEndingLocation])
    let shade = NSColor.black.withAlphaComponent(0.064)
    let clear = NSColor.black.withAlphaComponent(0)
    let side = 20.4 / rect.width
    NSGradient(
      colors: [shade, clear, clear, shade], atLocations: [0, side, 1 - side, 1], colorSpace: .sRGB)?
      .draw(in: rect, angle: 0)
    // Wrap the highlight around the ends without adding a second horizontal border.
    for side in [-1, 1] {
      NSGraphicsContext.saveGraphicsState()
      let left = side < 0
      let clip = NSRect(
        x: left ? rect.minX : rect.maxX - radius, y: rect.minY, width: radius, height: rect.height)
      NSBezierPath(rect: clip).addClip()
      let path = NSBezierPath(
        roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: radius - 0.5, yRadius: radius - 0.5)
      path.lineWidth = 1
      NSColor.white.withAlphaComponent(0.043).setStroke()
      path.stroke()
      let rim = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
      rim.lineWidth = 1.7
      if let context = NSGraphicsContext.current?.cgContext {
        context.setLineWidth(rim.lineWidth)
        context.addPath(rim.cgPath)
        context.replacePathWithStrokedPath()
        context.clip()
        let edge = 6.48 / rect.height
        NSGradient(
          colors: [tone(103), tone(72), tone(58), tone(73), tone(106)],
          atLocations: [0, edge, 0.50, 1 - edge, 1], colorSpace: .sRGB)?.draw(in: rect, angle: 90)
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

/// Dictation at a glance: a few bars that move with the voice. A click finishes it.
@MainActor
final class WaveView: NSView {
  var level: (() -> Float)?
  var onPress: (() -> Void)?
  /// Done listening, and the text is on its way.
  var cleaning = false
  /// The words are for Swoop, not for the text box.
  var asking = false
  private var timer: Timer?
  private var swing: CGFloat = 0
  private var clock = 0.0
  override var isHidden: Bool {
    didSet {
      guard isHidden != oldValue else { return }
      timer?.invalidate()
      timer = nil
      swing = 0
      guard !isHidden else { return }
      let timer = Timer(timeInterval: 1 / 30, repeats: true) { [weak self] _ in
        MainActor.assumeIsolated { self?.tick() }
      }
      RunLoop.main.add(timer, forMode: .common)
      self.timer = timer
    }
  }
  override var mouseDownCanMoveWindow: Bool { false }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  private var grabbed: NSPoint?
  override func mouseDown(with event: NSEvent) {
    if event.modifierFlags.contains(.control) { rightMouseDown(with: event) } else { grabbed = NSEvent.mouseLocation }
  }
  // The wave can be dragged like the box. Only a click that stays put finishes the dictation.
  override func mouseDragged(with event: NSEvent) {
    guard let start = grabbed else { return }
    let now = NSEvent.mouseLocation
    guard hypot(now.x - start.x, now.y - start.y) > 3 else { return }
    grabbed = nil
    window?.performDrag(with: event)
  }
  override func mouseUp(with event: NSEvent) {
    guard grabbed != nil else { return }
    grabbed = nil
    onPress?()
  }
  func tick() {
    clock += 1 / 30
    let next = cleaning ? 0 : PillLayout.swing(level?() ?? 0)
    // Up at once with the voice, and down slowly.
    swing += (next - swing) * (next > swing ? 0.5 : 0.14)
    needsDisplay = true
  }
  override func draw(_ dirtyRect: NSRect) {
    let count = 9
    let thick: CGFloat = 2.5
    let left = bounds.midX - (CGFloat(count) * thick * 2 - thick) / 2
    let color = asking ? NSColor(srgbRed: 0.47, green: 0.76, blue: 1, alpha: 1) : tone(230)
    for i in 0..<count {
      let middle = 1 - abs(CGFloat(i) - CGFloat(count / 2)) / CGFloat(count / 2) * 0.6
      let ripple = CGFloat(sin(clock * 6 - Double(i) * 0.7))
      let height = cleaning
        ? thick + max(0, ripple) * 2.5
        : thick + swing * middle * (0.7 + 0.3 * CGFloat(sin(clock * 10 + Double(i) * 1.9))) * 15
      color.withAlphaComponent(cleaning ? 0.55 + 0.35 * max(0, ripple) : 0.95).setFill()
      let bar = NSRect(x: left + CGFloat(i) * thick * 2, y: bounds.midY - height / 2, width: thick, height: height)
      NSBezierPath(roundedRect: bar, xRadius: thick / 2, yRadius: thick / 2).fill()
    }
  }
}

/// The words in the pill, typed or shown.
@MainActor
private enum PillText {
  static let typed = NSFont.systemFont(ofSize: 13)
  static let shown = NSFont.systemFont(ofSize: 12.5)
  static func line(_ font: NSFont) -> CGFloat { height("X", font, 400) }
  static func height(_ text: String, _ font: NSFont, _ width: CGFloat) -> CGFloat {
    // A line break at the end starts a new line.
    let whole = text.last?.isNewline == true ? text + " " : text
    return ceil(
      (whole as NSString).boundingRect(
        with: NSSize(width: width, height: .greatestFiniteMagnitude),
        options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font]
      ).height)
  }
}

@MainActor
final class PillView: NSView, NSTextFieldDelegate {
  let session: Session
  let microphone = MicButton(frame: NSRect(x: 204, y: 0, width: 36, height: 36))
  let closeButton = PillCloseButton(frame: NSRect(x: 3, y: 7, width: 24, height: 24))
  let wave = WaveView(frame: NSRect(origin: .zero, size: PillLayout.wave))
  private let input = NSTextField(frame: NSRect(x: 30, y: 9, width: 172, height: 18))
  /// The bar is only on screen because of a dictation.
  var visiting = false
  /// For the automatic checks, whatever this person chose.
  var forcedWords: Bool?
  private var showsWords: Bool { forcedWords ?? session.showsWords }
  /// Only the wave shows. A countdown always gets its text, because it can still be stopped.
  var waving: Bool { visiting && !editing && !showsWords && session.flow?.sending == 0 }
  var hasTypingFocus: Bool {
    guard editing, !input.isHidden, let editor = input.currentEditor() else { return false }
    return window?.firstResponder === editor && editor.isEditable
  }
  private var observation: AnyCancellable?
  private var editing = false
  /// Typing began while Swoop was in the middle of something.
  private var alongside = false
  /// Words typed to a working Swoop that haven't been sent to it yet.
  private var draft = ""
  private var touched = -100.0
  private var displayText = ""
  /// Typing after an answer. The answer stays up until the next request is sent.
  private var following = false
  /// Which earlier request the up arrow brought back.
  private var past: Int?
  /// The request that answer belongs to.
  private var asked = ""
  private var chips = [ImageChip]()
  /// More lines than this move to the box below.
  private static let most = 4
  var onVoice: (() -> Void)?
  var onMenu: (() -> NSMenu)?
  var onReview: ((Proposal) -> Void)?
  var onHide: (() -> Void)?
  var onSync: (() -> Void)?
  /// The user pressed Return on something they typed.
  var onEnter: (() -> Void)?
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
    input.font = PillText.typed
    input.focusRingType = .none
    // Long text wraps onto the next line and the pill grows with it.
    input.usesSingleLineMode = false
    input.maximumNumberOfLines = 0
    input.lineBreakMode = .byWordWrapping
    input.cell?.wraps = true
    input.cell?.isScrollable = false
    input.delegate = self
    input.setAccessibilityLabel("Command")
    input.isHidden = true
    addSubview(input)
    wave.isHidden = true
    wave.level = { [weak self] in self?.session.flowLevel ?? 0 }
    wave.onPress = { [weak self] in self?.onVoice?() }
    addSubview(wave)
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
  /// Swoop is doing something, or waiting for a yes.
  private var working: Bool { session.busy || session.proposal != nil }
  /// The user is in the middle of typing here, so Swoop shouldn't take the keyboard away.
  var composing: Bool {
    guard editing, window?.isKeyWindow == true else { return false }
    let idle = ProcessInfo.processInfo.systemUptime - touched
    return idle < (input.stringValue.isEmpty ? 4 : 20)
  }
  /// What pasted pictures take from the room for words.
  private var pictures: CGFloat { CGFloat(session.pasted.count) * (ImageChip.side + 4) }
  /// A short report such as “Opened Notes.” It shows where the hint is, behind the cursor.
  private var note: String? {
    guard editing, following, !session.answered || session.failed else { return nil }
    let message = session.failed ? session.status : session.result
    guard !message.isEmpty, !message.contains(where: \.isNewline),
      PillText.height(message, PillText.typed, PillLayout.wide - PillLayout.sides - pictures - 6) < PillText.line(PillText.typed) * 1.5
    else { return nil }
    return message
  }
  /// Text for the box below, or nil when the bar can show everything.
  var overflow: String? {
    guard !editing || alongside || following, session.typist == nil, session.flow == nil else { return nil }
    if let pending = session.proposal {
      // Show exactly what would be sent or deleted.
      guard let yes = pending.yes else { return nil }
      return pending.details + "\n\nSay or type “" + yes.words + "” in "
        + pending.targetName + ", or say what to change."
    }
    let message = session.failed ? session.status : session.result
    guard !message.isEmpty else { return nil }
    if following { return note == nil ? message : nil }
    // While the bar holds what the user is typing, there is no room in it for anything else.
    if editing || session.answered && !session.failed { return message }
    let line = PillText.line(PillText.shown)
    return message.contains(where: \.isNewline)
      || PillText.height(message, PillText.shown, PillLayout.wide - PillLayout.sides) > line * 3.5
      ? message : nil
  }
  func sync() {
    defer { onSync?() }
    var label = "Start voice"
    var state = MicButton.State.ready
    if let flow = session.flow {
      state = flow.cleaning ? .working : .recording
      label = "Finish dictation"
      let words = showsWords ? flow.words : ""
      displayText =
        flow.sending > 0
        ? "Pressing Return in \(flow.sending)… Esc to stop"
        : !words.isEmpty
          ? words : flow.cleaning
            ? (flow.commanding ? "Working on it…" : "Cleaning it up…") : flow.commanding
              ? "What should I do? Let go when done"
              : flow.locked ? "Listening… press Fn to finish" : "Listening… let go to finish"
    } else if session.recording, session.proposal == nil {
      state = .recording
      label = "Turn off the microphone"
      // What is being said comes first, then what Swoop is doing, then the last result.
      if !session.heard.isEmpty {
        displayText = session.heard
      } else if session.busy || session.failed || session.typist != nil {
        displayText = session.status
      } else {
        displayText =
          !session.result.isEmpty ? reply : session.microphone.isFar ? "On a call" : "Listening… Esc to type"
      }
    } else if let pending = session.proposal {
      state = .review
      displayText =
        !session.heard.isEmpty
        ? session.heard : pending.yes.map { "Say or type “" + $0.words + "”" } ?? "Review · " + pending.title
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
    closeButton.isHidden = waving
    microphone.isHidden = waving
    wave.cleaning = session.flow?.cleaning == true
    wave.asking = session.flow?.commanding == true
    if wave.isHidden == waving { wave.isHidden = !waving }
    microphone.activity = state
    microphone.setAccessibilityLabel(label)
    let hint =
      !session.pasted.isEmpty
      ? (session.pasted.count > 1 ? "Ask about these images…" : "Ask about this image…")
      : working ? "Add to it or stop it…" : note ?? "Type anything…"
    if input.placeholderAttributedString?.string != hint {
      input.placeholderAttributedString = NSAttributedString(
        string: hint, attributes: [.foregroundColor: tone(176), .font: PillText.typed])
    }
    let sharing = session.live ? "Live window sharing. " : (session.share ? "Share once. " : "")
    if chips.count != session.pasted.count || !zip(shownPictures, session.pasted).allSatisfy({ $0 === $1.picture }) { fillChips() }
    setAccessibilityLabel(sharing + (displayText.isEmpty ? "Swoop" : displayText))
    arrange()
    needsDisplay = true
  }

  private var shownPictures = [CGImage]()
  private func fillChips() {
    chips.forEach { $0.removeFromSuperview() }
    shownPictures = session.pasted.map(\.picture)
    chips = session.pasted.enumerated().map { i, image in
      let chip = ImageChip(image, number: i + 1)
      chip.tag = i
      chip.target = self
      chip.action = #selector(removeImage)
      addSubview(chip)
      return chip
    }
  }
  @objc private func removeImage(_ chip: ImageChip) {
    guard session.pasted.indices.contains(chip.tag) else { return }
    session.pasted.remove(at: chip.tag)
    beginEditing()
  }
  /// ⌘V. A picture goes with the request, and words go where the cursor is.
  func paste(from board: NSPasteboard = .general) {
    let found = PastedImage.read(board)
    window?.makeKey()
    beginEditing()
    guard found.isEmpty else {
      session.pasted = Array((session.pasted + found).suffix(PastedImage.most))
      return
    }
    guard let editor = input.currentEditor() as? NSTextView, let text = board.string(forType: .string) else { return }
    editor.insertText(text, replacementRange: editor.selectedRange())
  }

  // MARK: Size

  /// One line in the bar while its full text is in the box.
  private var shown: String {
    displayText.split(whereSeparator: { $0.isNewline }).joined(separator: " ")
  }
  private var rows: Int { overflow != nil && overflow == displayText ? 1 : Self.most }
  /// How big the pill has to be for the words in it.
  var wanted: NSSize {
    if waving { return PillLayout.wave }
    if editing {
      // The field keeps 2 points free on each side of its text.
      let words = input.stringValue.isEmpty ? note ?? "" : input.stringValue
      return PillLayout.fit(
        line: PillText.line(PillText.typed), limit: 10,
        wide: bounds.width > PillLayout.size.width && !input.stringValue.isEmpty || session.pasted.count > 1, extra: pictures
      ) { PillText.height(words, PillText.typed, $0 - 5) }
    }
    guard !shown.isEmpty else { return PillLayout.size }
    let text = shown
    // Steps come and go quickly, so don't jump back and forth between them.
    let steady = session.busy && bounds.width > PillLayout.size.width
    return PillLayout.fit(line: PillText.line(PillText.shown), limit: rows, wide: steady, extra: pictures) {
      PillText.height(text, PillText.shown, $0 - 1)
    }
  }
  private func arrange() {
    wave.frame = bounds
    // The buttons stay at the top, where they were before the pill grew.
    let top = bounds.height - PillLayout.size.height
    closeButton.setFrameOrigin(NSPoint(x: 3, y: top + 7))
    microphone.setFrameOrigin(NSPoint(x: bounds.width - 36, y: top))
    let dot: CGFloat = session.live || session.share ? 7 : 0
    let room = bounds.width - PillLayout.sides - dot - pictures
    for (i, chip) in chips.enumerated() {
      chip.setFrameOrigin(
        NSPoint(x: bounds.width - 38 - dot - pictures + CGFloat(i) * (ImageChip.side + 4) + 2, y: top + 7))
    }
    // Whole lines only, so half a line never shows at the bottom.
    let line = PillText.line(PillText.typed)
    let rows = floor((bounds.height - 18) / line)
    let height = max(18, rows * line - (rows > 8 ? 4 : 0))
    input.frame = NSRect(x: 30, y: bounds.height - 9 - height, width: room, height: height)
  }
  override func setFrameSize(_ newSize: NSSize) {
    super.setFrameSize(newSize)
    arrange()
    needsDisplay = true
  }

  override func draw(_ dirtyRect: NSRect) {
    PillSurface.paint(in: bounds)
    if session.live || session.share {
      let dot = NSBezierPath(
        ovalIn: NSRect(x: bounds.width - 42, y: bounds.height - 20.5, width: 5, height: 5))
      NSColor.systemCyan.setFill()
      NSColor.systemCyan.setStroke()
      if session.live { dot.fill() } else { dot.stroke() }
    }
    guard !editing, !waving, !displayText.isEmpty else { return }
    let hearing = session.recording && !session.heard.isEmpty || showsWords && session.flow?.words.isEmpty == false
    let width = input.frame.width - 1
    let line = PillText.line(PillText.shown)
    let room = floor((bounds.height - 18) / line) * line
    var text = shown
    let style = NSMutableParagraphStyle()
    let single = bounds.height < 40
    style.lineBreakMode = single ? (hearing ? .byTruncatingHead : .byTruncatingTail) : .byWordWrapping
    if !single, hearing, PillText.height(text, PillText.shown, width) > room {
      // Keep the newest words in view.
      var words = text.split(separator: " ")
      while words.count > 1, PillText.height("…" + words.joined(separator: " "), PillText.shown, width) > room {
        words.removeFirst(max(1, words.count / 40))
      }
      text = "…" + words.joined(separator: " ")
    }
    let attributes: [NSAttributedString.Key: Any] = [
      .font: PillText.shown, .foregroundColor: tone(230), .paragraphStyle: style,
    ]
    let h = single ? line : min(PillText.height(text, PillText.shown, width), room)
    (text as NSString).draw(
      with: NSRect(x: 31, y: floor((bounds.height - h) / 2), width: width, height: h),
      options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine],
      attributes: attributes)
  }

  // MARK: Input

  @objc func pressClose() { onHide?() }
  @objc func pressMicrophone() {
    if session.flow != nil {
      onVoice?()
    } else if let request = session.proposal {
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
    // An answer stays up while the next request is typed, so one click is always enough.
    if window?.isVisible == true { beginEditing() }
  }
  override func keyDown(with event: NSEvent) {
    if event.keyCode == 53 {
      onHide?()
      return
    }
    guard !event.modifierFlags.contains(.command),
      let text = event.characters, !text.isEmpty,
      text.unicodeScalars.contains(where: {
        !$0.properties.isWhitespace && $0.value >= 32 && $0.value < 0xF700
      })
    else { return }
    beginEditing()
    input.currentEditor()?.keyDown(with: event)
  }
  /// Works at any time. While Swoop is busy the words go to what it is doing.
  func beginEditing() {
    touched = ProcessInfo.processInfo.systemUptime
    if !editing {
      if working {
        alongside = true
        input.stringValue = draft
      } else {
        if session.speaking { session.stop() }
        following = !session.result.isEmpty || session.failed
        if following {
          asked = session.prompt
          session.prompt = ""
        }
        alongside = false
        input.stringValue = draft.isEmpty ? session.prompt : draft
        session.prompt = input.stringValue
      }
      draft = ""
      editing = true
      input.isHidden = false
      past = nil
      sync()
    }
    if hasTypingFocus { return }
    window?.makeFirstResponder(input)
    if let editor = input.currentEditor() as? NSTextView {
      editor.insertionPointColor = .white
      editor.setSelectedRange(NSRange(location: (input.stringValue as NSString).length, length: 0))
    }
  }
  func endEditing(keeping: Bool = true) {
    if !keeping { draft = "" }
    guard editing else { return }
    // Words typed to a working Swoop are still there when the user comes back to the bar.
    if keeping, alongside || following { draft = input.stringValue }
    if keeping, following { session.prompt = asked }
    editing = false
    alongside = false
    following = false
    if input.currentEditor() != nil { window?.makeFirstResponder(self) }
    input.isHidden = true
    input.stringValue = ""
    needsDisplay = true
    onSync?()
  }
  /// Dictated words go where the cursor is, as if they were typed.
  func insert(_ text: String) -> Bool {
    guard hasTypingFocus, window?.isKeyWindow == true, let editor = input.currentEditor() as? NSTextView else { return false }
    let start = (editor.string as NSString).substring(to: editor.selectedRange().location)
    let gap = start.isEmpty || start.last?.isWhitespace == true ? "" : " "
    editor.insertText(gap + Polish.fit(text, after: start), replacementRange: editor.selectedRange())
    return true
  }
  /// What is typed in the bar and not sent yet.
  var typed: String { editing ? input.stringValue : "" }
  /// Fills the bar the way typing does.
  func write(_ text: String) {
    input.stringValue = text
    controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
  }
  func send() {
    let text = input.stringValue
    guard !session.pasted.isEmpty || text.contains(where: { !$0.isWhitespace }) else { return }
    endEditing(keeping: false)
    onEnter?()
    session.enter(text)
  }
  /// ↑ brings back earlier requests, as in a terminal. ↓ goes forward again.
  private func browse(back: Bool) -> Bool {
    let all = session.asked
    guard back ? past != nil || input.stringValue.isEmpty : past != nil, !all.isEmpty else { return false }
    let next = (past ?? all.count) + (back ? -1 : 1)
    guard next >= 0 else { return true }
    write(next < all.count ? all[next] : "")
    past = next < all.count ? next : nil
    input.currentEditor()?.selectedRange = NSRange(location: (input.stringValue as NSString).length, length: 0)
    return true
  }
  func controlTextDidChange(_ obj: Notification) {
    past = nil
    if input.stringValue.count > 5 { session.peek(input.stringValue) }
    touched = ProcessInfo.processInfo.systemUptime
    // The request that is running keeps its own words.
    if !alongside { session.prompt = input.stringValue }
    onSync?()
  }
  func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
    if selector == #selector(NSResponder.insertNewline(_:)) {
      send()
      return true
    }
    // Backspace in an empty bar takes out the last picture.
    if selector == #selector(NSResponder.deleteBackward(_:)), input.stringValue.isEmpty, !session.pasted.isEmpty {
      session.pasted.removeLast()
      return true
    }
    if selector == #selector(NSResponder.moveUp(_:)) || selector == #selector(NSResponder.moveDown(_:)) {
      return browse(back: selector == #selector(NSResponder.moveUp(_:)))
    }
    if selector == #selector(NSResponder.cancelOperation(_:)) {
      onHide?()
      return true
    }
    return false
  }
}
