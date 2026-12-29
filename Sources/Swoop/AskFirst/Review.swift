import AppKit

/// Fixed contrast keeps the review legible in both inactive menu-bar panels
/// and active popovers, independent of the user's system accent color.
@MainActor
final class ReviewButton: NSButton {
  var primary = false
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func draw(_ dirtyRect: NSRect) {
    let color =
      primary
      ? NSColor(srgbRed: 0.25, green: 0.76, blue: 0.99, alpha: 1)
      : NSColor(srgbRed: 0.30, green: 0.30, blue: 0.32, alpha: 1)
    (isHighlighted ? color.blended(withFraction: 0.20, of: .black) ?? color : color).setFill()
    NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()
    let attributes: [NSAttributedString.Key: Any] = [
      .font: NSFont.systemFont(ofSize: 12.5, weight: .medium),
      .foregroundColor: primary ? NSColor.black : NSColor.white,
    ]
    let size = (title as NSString).size(withAttributes: attributes)
    (title as NSString).draw(
      at: NSPoint(
        x: floor(bounds.midX - size.width / 2),
        y: floor(bounds.midY - size.height / 2)), withAttributes: attributes)
  }
}

/// Compact, disposable confirmation. No history or keyboard default for approval.
@MainActor
final class ReviewController: NSViewController {
  let request: Proposal
  let answer: (Bool) -> Void
  init(_ request: Proposal, answer: @escaping (Bool) -> Void) {
    self.request = request
    self.answer = answer
    super.init(nibName: nil, bundle: nil)
  }
  required init?(coder: NSCoder) { fatalError() }
  override func loadView() {
    let width: CGFloat = 334
    let body = request.title + (request.details.isEmpty ? "" : "\n\n" + request.details)
    let equivalent = body as NSString
    let font = NSFont.systemFont(ofSize: 13)
    let measured = equivalent.boundingRect(
      with: NSSize(width: width - 54, height: CGFloat.greatestFiniteMagnitude),
      options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font])
    let fieldHeight = min(174, max(62, ceil(measured.height) + 22))
    let height = 96 + fieldHeight
    let wrapper = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
    wrapper.appearance = NSAppearance(named: .darkAqua)
    let headline = NSTextField(labelWithString: request.targetName)
    headline.font = .systemFont(ofSize: 14, weight: .semibold)
    headline.lineBreakMode = .byTruncatingTail
    headline.frame = NSRect(x: 15, y: height - 32, width: width - 118, height: 20)
    wrapper.addSubview(headline)
    let tag = NSTextField(labelWithString: request.explicit ? "Review step" : "AI suggestion")
    tag.alignment = .right
    tag.textColor = .secondaryLabelColor
    tag.font = .systemFont(ofSize: 11, weight: .medium)
    tag.frame = NSRect(x: width - 110, y: height - 31, width: 94, height: 17)
    wrapper.addSubview(tag)
    let scroll = NSScrollView(frame: NSRect(x: 15, y: 53, width: width - 30, height: fieldHeight))
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.borderType = .noBorder
    scroll.wantsLayer = true
    scroll.layer?.cornerRadius = 7
    scroll.layer?.masksToBounds = true
    let text = NSTextView(frame: NSRect(origin: .zero, size: scroll.contentSize))
    text.isEditable = false
    text.isSelectable = true
    text.isRichText = false
    text.isVerticallyResizable = true
    text.isHorizontallyResizable = false
    text.autoresizingMask = [.width]
    text.maxSize = NSSize(
      width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    text.textContainer?.widthTracksTextView = true
    text.textContainerInset = NSSize(width: 5, height: 8)
    text.textColor = .labelColor
    text.font = font
    text.string = body
    scroll.documentView = text
    wrapper.addSubview(scroll)
    let cancel = ReviewButton(title: "Cancel", target: self, action: #selector(decline))
    let approve = ReviewButton(title: "Approve step", target: self, action: #selector(accept))
    cancel.frame = NSRect(x: 13, y: 12, width: 86, height: 28)
    approve.frame = NSRect(x: width - 135, y: 12, width: 122, height: 28)
    approve.primary = true
    cancel.keyEquivalent = "\u{1b}"
    wrapper.addSubview(cancel)
    wrapper.addSubview(approve)
    view = wrapper
    preferredContentSize = wrapper.bounds.size
  }
  @objc private func accept() { answer(true) }
  @objc private func decline() { answer(false) }
}

extension AppDelegate {
  func review(_ request: Proposal) {
    guard panel.isVisible, session.proposal?.id == request.id else { return }
    reviewPanel.close()
    reviewPanel.contentViewController = ReviewController(request) { [weak self] approved in
      guard let self else { return }
      self.reviewPanel.close()
      self.reviewPanel.contentViewController = nil
      self.decide(request, approved)
    }
    reviewPanel.behavior = .semitransient
    reviewPanel.animates = false
    reviewPanel.show(relativeTo: pill.bounds, of: pill, preferredEdge: .minY)
  }
  /// What the person pressed for a step that waits, in the box or in the review.
  func decide(_ request: Proposal, _ yes: Bool) {
    guard session.proposal?.id == request.id else { return }
    if yes {
      // An app that asked for the step can also move the mouse. Its click is no yes.
      guard session.visit == nil || Self.isByHand(NSApp.currentEvent) else { return session.chime("Funk") }
      session.approve()
    } else if session.recording {
      session.cancelAction("Cancelled. Still listening.")
    } else {
      session.stop()
    }
  }
  /// The person's own click or key, just now. What an app makes carries its process ID.
  static func isByHand(_ event: NSEvent?) -> Bool {
    guard let event, [.leftMouseDown, .leftMouseUp, .keyDown, .keyUp].contains(event.type),
      ProcessInfo.processInfo.systemUptime - event.timestamp < 1
    else { return false }
    return event.cgEvent?.getIntegerValueField(.eventSourceUnixProcessID) == 0
  }
}
