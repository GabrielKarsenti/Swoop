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
  /// Swoop’s blue as it is in the dark, because the pill always is.
  private static let sky = NSColor(srgbRed: 0x4A / 255, green: 0xA6 / 255, blue: 0xFA / 255, alpha: 1)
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
  var onEscape: (() -> Void)?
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
    observation = session.objectWillChange.sink { [weak self] _ in
      DispatchQueue.main.async { self?.sync() }
    }
    sync()
  }
  required init?(coder: NSCoder) { fatalError() }
  /// The reply that fits in the bar. While the box holds an answer, the bar keeps the question.
  private var reply: String {
    if session.answered, !session.failed, !session.prompt.isEmpty, !session.current(session.result).isEmpty { return session.prompt }
    return session.message.isEmpty ? session.prompt : session.message
  }
  /// Says whose request it is when that isn't the person at the Mac.
  private func named(_ text: String) -> String { session.visit.map { $0.name + " · " + text } ?? text }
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
    let message = session.message
    guard !message.isEmpty, !message.contains(where: \.isNewline),
      PillText.height(message, PillText.typed, PillLayout.wide - PillLayout.sides - pictures - 6) < PillText.line(PillText.typed) * 1.5
    else { return nil }
    return message
  }
  /// Text for the box below, or nil when the bar can show everything.
  var overflow: String? {
    guard !editing || alongside || following, session.typist == nil else { return nil }
    if let pending = session.proposal {
      // Show exactly what would be sent or deleted. The buttons for it are under these words.
      let title = (session.visit.map { $0.name + " asked for this: " } ?? "") + pending.title
      let how = pending.yes.map { "Say or type “" + $0.words + "” in " + pending.targetName + ", or say what to change." }
      return [title, pending.details, how ?? ""].filter { !$0.isEmpty }.joined(separator: "\n\n")
    }
    let message = session.message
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
    if session.recording, session.proposal == nil {
      state = .recording
      label = "Turn off the microphone"
      // What is being said comes first, then what Swoop is doing, then the last result.
      if !session.heard.isEmpty {
        displayText = session.heard
      } else if !session.aside.isEmpty, !session.counting {
        displayText = session.aside
      } else if session.busy || session.typist != nil {
        displayText = session.status
      } else if session.failed {
        displayText = session.message
      } else {
        displayText =
          !session.message.isEmpty ? reply : session.microphone.isHere ? "On a call… just talk" : session.microphone.isFar ? "Listening through your phone" : session.keeps ? "Listening… let go to type" : "Listening… Esc to type"
      }
    } else if let pending = session.proposal {
      state = .review
      displayText =
        !session.aside.isEmpty ? session.aside : !session.heard.isEmpty
        ? session.heard : named(pending.yes.map { "Say or type “" + $0.words + "”" } ?? "Review · " + pending.title)
      label = "Review proposed action"
    } else if session.busy {
      state = .working
      // Nothing covers “Sending in 3…”.
      displayText = session.aside.isEmpty || session.counting ? named(session.status) : session.aside
      label = "Cancel"
    } else if session.speaking {
      state = .speaking
      displayText = reply
      label = "Stop reading"
    } else if session.failed || session.status.hasPrefix("No speech") {
      displayText = !session.aside.isEmpty ? session.aside : session.failed || session.word != nil ? session.message : session.status
    } else {
      displayText = session.aside.isEmpty ? reply : session.aside
    }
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
      Self.sky.setFill()
      Self.sky.setStroke()
      if session.live { dot.fill() } else { dot.stroke() }
    }
    guard !editing else { return }
    // Its answer was closed, so there is nothing to show but what the box is for.
    if displayText.isEmpty { return input.placeholderAttributedString?.draw(at: NSPoint(x: 32, y: bounds.height - 10 - PillText.line(PillText.typed))) ?? () }
    let hearing = session.recording && !session.heard.isEmpty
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
    window?.makeFirstResponder(self)
    // An answer stays up while the next request is typed, so one click is always enough.
    if window?.isVisible == true { beginEditing() }
  }
  override func keyDown(with event: NSEvent) {
    if event.keyCode == 53 {
      onEscape?()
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
        following = !session.message.isEmpty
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
  /// The mouse is over typed words, so it selects them.
  func hasLetters(at place: NSPoint) -> Bool {
    guard editing, !input.stringValue.isEmpty, let editor = input.currentEditor() as? NSTextView else { return false }
    return editor.hasLetters(at: place)
  }
  /// Takes the answer or report away. What is being typed stays.
  func dismiss() {
    asked = ""
    if !editing { session.prompt = "" }
    session.dismiss()
    sync()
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
  /// A new line. After a line that starts with a dash or a number the next one starts the same way, and an
  /// empty one ends the list.
  private func breakLine(in editor: NSTextView) {
    let edit = ListLine.broken(editor.string, at: editor.selectedRange())
    editor.insertText(edit.text, replacementRange: edit.range)
    editor.scrollRangeToVisible(editor.selectedRange())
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
    // Return sends. With Shift, Option or Control it starts a new line. The Mac has no Shift Return of its
    // own and passes it on as a plain Return.
    let isReturn = selector == #selector(NSResponder.insertNewline(_:))
    let isBreak = [#selector(NSResponder.insertLineBreak(_:)), #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:))].contains(selector)
    if isBreak || isReturn && NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
      breakLine(in: textView)
      return true
    }
    if isReturn {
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
      onEscape?()
      return true
    }
    return false
  }
}
