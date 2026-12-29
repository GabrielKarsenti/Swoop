import SwiftUI
import UIKit

/// Lets buttons move the picture closer, and knows whether it is.
@MainActor
@Observable
final class ScreenZoom {
  /// Closer than the whole screen, so the picture may be under the buttons.
  fileprivate(set) var isCloser = false
  /// Counts up, so what waits for the person can start waiting again.
  private(set) var steps = 0
  @ObservationIgnored fileprivate weak var zoomer: Zoomer?
  func move(closer: Bool) {
    steps += 1
    zoomer?.step(closer: closer)
  }
}

/// The Mac's screen, or the button that turns it on.
struct ScreenPane: View {
  let screen: ScreenFeed
  let zoom: ScreenZoom
  let canShow: Bool
  let canZoom: Bool
  let fills: Bool
  /// A tap presses the Mac there, instead of showing the buttons.
  let touches: Bool
  /// Swoop on the Mac knows what a moving finger means.
  let takesFingers: Bool
  /// Room for the buttons, so what is at the edge of the Mac can be moved out from under them.
  let margin: UIEdgeInsets
  /// Something is being typed, so the picture sits at the top.
  let isLifted: Bool
  let show: () -> Void
  let tap: () -> Void
  /// Set where a swipe down from above the picture goes back.
  let leave: (() -> Void)?
  private var press: ((Press) -> Void)? {
    guard touches else { return nil }
    return { screen.press($0) }
  }
  private var finger: ((Finger) -> Void)? {
    guard touches, takesFingers else { return nil }
    return { screen.finger($0) }
  }
  var body: some View {
    ZStack {
      // Around the Mac is the sky that is behind the rest of the app.
      if screen.phase != .live { IconSky() }
      ZoomableScreen(
        screen: screen, zoom: zoom, size: screen.size, canZoom: canZoom, fills: fills, margin: margin, isLifted: isLifted, press: press, finger: finger, swipe: screen.swipe,
        tap: tap, leave: leave)
        .opacity(screen.phase == .live ? 1 : 0)
      if screen.phase != .live {
        ScreenCover(phase: screen.phase, canShow: canShow, show: show)
      }
    }
    .animation(.smooth(duration: 0.25), value: screen.phase)
  }
}
private struct ScreenCover: View {
  let phase: ScreenFeed.Phase
  let canShow: Bool
  let show: () -> Void
  var body: some View {
    ZStack(alignment: .bottom) {
      if case .trouble = phase {} else {
        Swoosh().frame(maxHeight: 260).frame(maxHeight: .infinity, alignment: .top).padding(.bottom, 56)
      }
      VStack(spacing: 14) {
        switch phase {
        case .starting:
          HStack(spacing: 10) {
            ProgressView().tint(.white)
            Text("Getting your Mac’s screen…").foregroundStyle(.white)
          }
          .frame(minHeight: 44)
        case .trouble(let text):
          Text(text).foregroundStyle(.white).multilineTextAlignment(.center).frame(maxHeight: .infinity)
          if canShow { ShowButton(title: "Try Again", show: show) }
        case .off, .live:
          // Without a connection the words above say what is going on.
          if canShow { ShowButton(title: "Show Mac Screen", show: show) }
        }
      }
      .padding(18)
    }
    .font(.callout)
    .environment(\.colorScheme, .dark)
  }
}
private struct ShowButton: View {
  let title: LocalizedStringKey
  let show: () -> Void
  var body: some View {
    Button(action: show) {
      Label(title, systemImage: "macbook").fontWeight(.semibold).foregroundStyle(Color(light: 0x0F4FB5, dark: 0x0F4FB5)).padding(.horizontal, 6).padding(.vertical, 4)
    }
      .tint(.white)
      .buttonStyle(.glassProminent)
      .controlSize(.large)
  }
}

/// Pinch or double-tap to read small text.
private struct ZoomableScreen: UIViewRepresentable {
  let screen: ScreenFeed
  let zoom: ScreenZoom
  let size: CGSize
  let canZoom: Bool
  let fills: Bool
  let margin: UIEdgeInsets
  let isLifted: Bool
  let press: ((Press) -> Void)?
  let finger: ((Finger) -> Void)?
  let swipe: (Swipe) -> Void
  let tap: () -> Void
  let leave: (() -> Void)?
  func makeUIView(context: Context) -> Zoomer {
    let zoomer = Zoomer(screen.canvas)
    screen.onHolding = { [weak zoomer] in zoomer?.follow() }
    zoom.zoomer = zoomer
    zoomer.onCloser = { [weak zoom] in zoom?.isCloser = $0 }
    return zoomer
  }
  func updateUIView(_ zoomer: Zoomer, context: Context) {
    (zoomer.onTap, zoomer.onPress, zoomer.onFinger, zoomer.onSwipe) = (tap, press, finger, swipe)
    zoomer.onLeave = leave
    zoomer.lift(isLifted, margin)
    zoomer.show(size, canZoom: canZoom, fills: fills)
  }
}
/// The picture keeps one size and is only scaled. A video layer that changes size while the device
/// turns can keep showing the picture in its old size.
private final class Zoomer: UIScrollView, UIScrollViewDelegate {
  private let canvas: ScreenCanvas
  private var laid = CGSize.zero
  private var pressed: CGPoint?
  private var picture = CGSize.zero
  private var canZoom = false
  private var fills = false
  var onCloser: (Bool) -> Void = { _ in }
  var onTap: () -> Void = {}
  /// Set while taps press the Mac.
  var onPress: ((Press) -> Void)? {
    didSet {
      // Two taps are two presses then, and the first one shouldn’t wait for a second.
      twice.isEnabled = onPress == nil
      share()
    }
  }
  /// Set while fingers work the Mac. Two of them move the picture then.
  var onFinger: ((Finger) -> Void)? { didSet { share() } }
  var onSwipe: (Swipe) -> Void = { _ in }
  var onLeave: (() -> Void)? { didSet { if leaving.isEnabled != (onLeave != nil) { leaving.isEnabled = onLeave != nil } } }
  private var margin = UIEdgeInsets.zero
  private var isLifted = false
  private let twice = UITapGestureRecognizer()
  private let hold = UILongPressGestureRecognizer()
  private let pair = UITapGestureRecognizer()
  private let hand = Hand()
  private let sweep = Sweep()
  private let leaving = Leaving()
  /// The finger on the Mac now, where it is in the window.
  private var finger: (way: Finger.Way, place: CGPoint)?
  /// Runs while the finger has hold of something there.
  private var link: CADisplayLink?
  private var told = 0.0
  /// A page on the Mac glides on after a quick finger: until when, and until when it is fast.
  private var gliding = (until: 0.0, fast: 0.0)
  /// The finger that is down came to stop that, so it isn’t a press.
  private var caught = false
  /// Where the picture was before the fingers on it now.
  private var before: (scale: Double, offset: CGPoint)?
  private let feel = UIImpactFeedbackGenerator(style: .light)
  private var isCloser = false
  /// The scale at which the whole screen just fits.
  private var whole = 1.0
  /// Where it is before anyone zooms: all of the screen, or no sky at the edges.
  private var rest: Double {
    guard canZoom, fills else { return whole }
    return max(bounds.width / canvas.bounds.width, bounds.height / canvas.bounds.height)
  }
  init(_ canvas: ScreenCanvas) {
    self.canvas = canvas
    super.init(frame: .zero)
    delegate = self
    isScrollEnabled = false
    showsHorizontalScrollIndicator = false
    showsVerticalScrollIndicator = false
    contentInsetAdjustmentBehavior = .never
    backgroundColor = .clear
    addSubview(canvas)
    let once = UITapGestureRecognizer(target: self, action: #selector(tapped))
    twice.numberOfTapsRequired = 2
    twice.addTarget(self, action: #selector(magnify))
    once.require(toFail: twice)
    hold.isEnabled = false
    hold.addTarget(self, action: #selector(held))
    pair.numberOfTouchesRequired = 2
    pair.addTarget(self, action: #selector(tappedByTwo))
    hand.onStep = { [weak self] in self?.work($0) }
    sweep.onStart = { [weak self] in self?.keep() }
    sweep.onSwipe = { [weak self] in
      self?.feel.impactOccurred()
      self?.onSwipe($0)
    }
    leaving.isEnabled = false
    leaving.starts = { [weak self] in
      guard let self else { return false }
      return $0.location(in: self.canvas).y < 0
    }
    leaving.addTarget(self, action: #selector(left))
    panGestureRecognizer.require(toFail: leaving)
    [once, twice, hold, pair, hand, sweep, leaving].forEach(addGestureRecognizer)
    share()
  }
  required init?(coder: NSCoder) { nil }
  /// Who gets which finger.
  private func share() {
    let works = onFinger != nil
    if hand.isEnabled != works { hand.isEnabled = works }
    if pair.isEnabled != works { pair.isEnabled = works }
    let holds = onPress != nil && !works
    if hold.isEnabled != holds { hold.isEnabled = holds }
    let least = works ? 2 : 1
    if panGestureRecognizer.minimumNumberOfTouches != least { panGestureRecognizer.minimumNumberOfTouches = least }
  }

  func show(_ size: CGSize, canZoom: Bool, fills: Bool) {
    let isNew = size != picture && size.width > 0 && size.height > 0
    guard isNew || canZoom != self.canZoom || fills != self.fills else { return }
    let isChoice = !isNew && canZoom == self.canZoom
    (self.canZoom, self.fills) = (canZoom, fills)
    isScrollEnabled = canZoom
    if isNew {
      picture = size
      (minimumZoomScale, maximumZoomScale) = (min(whole, 1), max(whole, 1))
      setZoomScale(1, animated: false)
      canvas.frame = CGRect(x: 0, y: 0, width: 1000, height: 1000 * size.height / size.width)
      contentSize = canvas.frame.size
    }
    fit(again: true, animated: isChoice)
  }
  override func layoutSubviews() {
    super.layoutSubviews()
    // A device that turns changes its width. The keyboard on an iPad can leave it wider than tall too.
    if bounds.size != laid { fit(again: laid.width != bounds.width && (laid.width > laid.height) != (bounds.width > bounds.height)) }
  }
  /// Room for the buttons, or up to the top while something is being typed.
  func lift(_ lifted: Bool, _ margin: UIEdgeInsets) {
    guard lifted != isLifted || margin != self.margin else { return }
    let moves = lifted != isLifted
    (isLifted, self.margin) = (lifted, margin)
    if moves, picture.width > 0 { glide { self.center() } } else { center() }
  }
  /// `again` starts over. Otherwise it stays as close as the person zoomed.
  private func fit(again: Bool, animated: Bool = false) {
    guard bounds.width > 0, bounds.height > 0, picture.width > 0 else { return }
    // The keyboard only takes from the height, so everything stays as big as it was.
    let isKeyboard = !again && laid.width == bounds.width && laid.height > 0
    laid = bounds.size
    let nearer = zoomScale / whole
    whole = min(bounds.width / canvas.bounds.width, bounds.height / canvas.bounds.height)
    maximumZoomScale = canZoom ? whole * 6 : whole
    minimumZoomScale = whole
    let scale = again ? rest : min(max(isKeyboard ? zoomScale : whole * nearer, whole), maximumZoomScale)
    guard !animated else { return glide { self.setZoomScale(scale, animated: false) } }
    setZoomScale(scale, animated: false)
    center()
    if again { contentOffset = CGPoint(x: -contentInset.left, y: -contentInset.top) }
    if isKeyboard {
      // Where they pressed last is where they are about to type.
      if let pressed { contentOffset.y = pressed.y * scale - (bounds.height - margin.bottom) / 2 }
      settle()
    }
    tell()
  }
  func step(closer: Bool) {
    guard canZoom else { return }
    glide { self.setZoomScale(min(max(self.zoomScale * (closer ? 1.6 : 1 / 1.6), self.minimumZoomScale), self.maximumZoomScale), animated: false) }
  }
  /// The scroll view's own zoom animation loses every touch until it ends, on other buttons too.
  private func glide(_ change: @escaping () -> Void) {
    UIView.animate(springDuration: 0.35, bounce: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
      change()
      self.settle()
    }
  }
  /// Told a moment later, because this can happen while SwiftUI is laying out.
  private func tell() {
    let now = zoomScale > whole * 1.02
    guard now != isCloser else { return }
    isCloser = now
    DispatchQueue.main.async { [weak self] in self?.onCloser(now) }
  }
  /// In the middle while all of it fits, and with room for the buttons at the edges once it doesn’t.
  private func center() {
    var safe = window?.safeAreaInsets ?? .zero
    // The keyboard is over that edge already.
    if let window, convert(bounds, to: nil).maxY < window.bounds.maxY - 1 { safe.bottom = 0 }
    func sides(_ room: CGFloat, _ size: CGFloat, _ first: CGFloat, _ last: CGFloat) -> (CGFloat, CGFloat) {
      size <= room + 1 ? ((room - size) / 2, (room - size) / 2) : (first, last)
    }
    var (top, bottom) = sides(
      bounds.height, contentSize.height, margin.top > 0 ? margin.top + safe.top : 0, margin.bottom > 0 ? margin.bottom + safe.bottom : 0)
    if isLifted {
      // Right below the Dynamic Island. What doesn’t fit above the field can be moved there.
      top = margin.top + safe.top
      bottom = max(margin.bottom + safe.bottom, bounds.height - top - contentSize.height)
    }
    let (left, right) = sides(
      bounds.width, contentSize.width, margin.left > 0 ? margin.left + safe.left : 0, margin.right > 0 ? margin.right + safe.right : 0)
    contentInset = UIEdgeInsets(top: top, left: left, bottom: bottom, right: right)
    hand.rolls = contentSize.width <= bounds.width + 1 && contentSize.height <= bounds.height + 1
  }
  /// Back inside the edges, which a finger does by itself and a button doesn’t.
  private func settle() {
    func inside(_ at: CGFloat, _ room: CGFloat, _ size: CGFloat, _ first: CGFloat, _ last: CGFloat) -> CGFloat {
      max(-first, min(at, size - room + last))
    }
    contentOffset = CGPoint(
      x: inside(contentOffset.x, bounds.width, contentSize.width, contentInset.left, contentInset.right),
      y: inside(contentOffset.y, bounds.height, contentSize.height, contentInset.top, contentInset.bottom))
  }
  @objc private func tapped(_ gesture: UITapGestureRecognizer) {
    guard !caught else { return }
    guard onPress != nil, canZoom else { return onTap() }
    press(gesture, isSecondary: false)
  }
  @objc private func held(_ gesture: UILongPressGestureRecognizer) {
    if gesture.state == .began { press(gesture, isSecondary: true) }
  }
  @objc private func tappedByTwo(_ gesture: UITapGestureRecognizer) {
    if !caught { press(gesture, isSecondary: true) }
  }
  private func work(_ step: Hand.Step) {
    switch step {
    case .touch(let place): catchPage(at: place)
    case .ready: feel.impactOccurred(intensity: 0.6)
    case .menu(let place): press(canvas.convert(place, from: nil), isSecondary: true)
    case .begin(let way, let place):
      guard canvas.bounds.contains(canvas.convert(place, from: nil)) else { return }
      finger = (way, place)
      tell(.down)
      if way == .carry { follow() }
    case .move(let place):
      guard finger != nil else { return }
      finger?.place = place
      tell(.move)
    case .end(let place, let speed):
      guard finger != nil else { return }
      finger?.place = place
      tell(.up, speed)
      if finger?.way != .carry { glides(at: hypot(speed.dx, speed.dy)) }
      leave()
    case .cancel:
      guard finger != nil else { return }
      tell(.cancel)
      leave()
    }
  }
  private func tell(_ phase: Finger.Phase, _ speed: CGVector = .zero) {
    guard let finger, let onFinger else { return }
    let point = canvas.convert(finger.place, from: nil)
    told = CACurrentMediaTime()
    onFinger(
      Finger(
        phase, finger.way, x: point.x / canvas.bounds.width, y: point.y / canvas.bounds.height, speedX: speed.dx / contentSize.width,
        speedY: speed.dy / contentSize.height, reach: 12 / contentSize.width))
  }
  /// The Mac slows a page down by the same rule. See `Coast`.
  private func glides(at speed: Double) {
    let now = CACurrentMediaTime()
    func time(to slow: Double) -> Double { max(log(max(speed, 1) / slow) / 2, 0) }
    // Many apps on the Mac stop after a second, and a press that does nothing is worse than one too many.
    gliding = link == nil ? (now + time(to: 10), now + min(time(to: 400), 0.9)) : (0, 0)
  }
  /// A finger on a page that still glides stops it at once, like on the phone itself.
  private func catchPage(at place: CGPoint) {
    let now = CACurrentMediaTime()
    caught = now < gliding.fast
    guard now < gliding.until else { return }
    gliding = (0, 0)
    finger = (.roll, place)
    tell(.down)
    tell(.cancel)
    finger = nil
  }
  private func leave() {
    finger = nil
    link?.invalidate()
    link = nil
  }
  /// The finger has hold of something on the Mac. At the edge the picture moves on, so it can go
  /// further than what is in view.
  func follow() {
    guard finger != nil, link == nil else { return }
    if finger?.way == .slide { feel.impactOccurred(intensity: 0.6) }
    let link = CADisplayLink(target: self, selector: #selector(pull))
    link.add(to: .main, forMode: .common)
    self.link = link
  }
  @objc private func pull(_ link: CADisplayLink) {
    guard let finger, window != nil else { return leave() }
    let place = convert(finger.place, from: nil)
    let safe = window?.safeAreaInsets ?? .zero
    /// Faster the closer it is to the edge.
    func way(_ at: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
      let room = 48.0
      if at < low + room { return -min((low + room - at) / room, 1) }
      if at > high - room { return min((at - high + room) / room, 1) }
      return 0
    }
    let step = 700 * (link.targetTimestamp - link.timestamp)
    let old = contentOffset
    contentOffset.x += step * way(place.x, bounds.minX + safe.left, bounds.maxX - safe.right)
    contentOffset.y += step * way(place.y, bounds.minY + safe.top, bounds.maxY - safe.bottom)
    settle()
    // The Mac lets go by itself when it hears nothing for a while.
    if contentOffset != old || CACurrentMediaTime() - told > 0.5 { tell(.move) }
  }
  /// The picture comes along with the finger, and goes back up when it wasn't far or fast enough.
  @objc private func left(_ gesture: UIPanGestureRecognizer) {
    let far = max(gesture.translation(in: self).y, 0)
    switch gesture.state {
    case .began, .changed: contentOffset.y = -contentInset.top - far
    case .ended where far > 90 || far > 24 && gesture.velocity(in: self).y > 500: onLeave?()
    case .ended, .cancelled: glide {}
    default: break
    }
  }
  /// Two of three fingers can land first and begin to zoom or move the picture. That wasn't meant.
  private func keep() {
    for other in [panGestureRecognizer, pinchGestureRecognizer, hand, leaving].compactMap({ $0 }) where other.isEnabled {
      other.isEnabled = false
      other.isEnabled = true
    }
    if let before {
      setZoomScale(before.scale, animated: false)
      contentOffset = before.offset
    }
  }
  /// iOS keeps three fingers for undo and copy while there is text to edit.
  override var editingInteractionConfiguration: UIEditingInteractionConfiguration { .none }
  private func press(_ gesture: UIGestureRecognizer, isSecondary: Bool) { press(gesture.location(in: canvas), isSecondary: isSecondary) }
  private func press(_ point: CGPoint, isSecondary: Bool) {
    guard let onPress, canvas.bounds.contains(point) else { return }
    pressed = point
    onPress(Press(x: point.x / canvas.bounds.width, y: point.y / canvas.bounds.height, isSecondary: isSecondary))
    feel.impactOccurred()
    mark(canvas.convert(point, to: self))
  }
  /// Shows where it pressed, because the picture takes a moment to change.
  private func mark(_ point: CGPoint) {
    let ring = UIView(frame: CGRect(x: point.x - 22, y: point.y - 22, width: 44, height: 44))
    ring.isUserInteractionEnabled = false
    ring.layer.cornerRadius = 22
    ring.layer.borderWidth = 2
    ring.layer.borderColor = UIColor.white.cgColor
    ring.backgroundColor = UIColor.tintColor.withAlphaComponent(0.35)
    addSubview(ring)
    ring.transform = CGAffineTransform(scaleX: 0.4, y: 0.4)
    UIView.animate(withDuration: 0.45, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
      ring.transform = .identity
      ring.alpha = 0
    } completion: { _ in ring.removeFromSuperview() }
  }
  @objc private func magnify(_ gesture: UITapGestureRecognizer) {
    guard canZoom else { return }
    guard zoomScale < rest * 1.05 else { return glide { self.setZoomScale(self.rest, animated: false) } }
    let point = gesture.location(in: canvas)
    let scale = whole * 2.6
    let size = CGSize(width: bounds.width / scale, height: bounds.height / scale)
    let area = CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height)
    glide { self.zoom(to: area, animated: false) }
  }
  func viewForZooming(in scrollView: UIScrollView) -> UIView? { canvas }
  func scrollViewDidZoom(_ scrollView: UIScrollView) {
    center()
    tell()
  }
  func scrollViewWillBeginDragging(_ scrollView: UIScrollView) { note() }
  func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) { note() }
  func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate: Bool) { if !isZooming { before = nil } }
  func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) { if !isDragging { before = nil } }
  private func note() { if before == nil { before = (zoomScale, contentOffset) } }
}
/// One finger that goes down from above the picture. What starts on the picture never gets here, so it
/// waits for nothing.
private final class Leaving: UIPanGestureRecognizer, UIGestureRecognizerDelegate {
  var starts: (UITouch) -> Bool = { _ in false }
  init() {
    super.init(target: nil, action: nil)
    maximumNumberOfTouches = 1
    delegate = self
  }
  func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool { starts(touch) }
  func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
    let speed = velocity(in: view)
    return speed.y > abs(speed.x)
  }
}
