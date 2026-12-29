import UIKit
import UIKit.UIGestureRecognizerSubclass

/// What fingers do to the Mac while the hand is on, like on a Mac with a touch screen: one finger
/// scrolls, a finger that stays down first picks things up, and a pencil is a mouse. It looks at the
/// fingers themselves, so the Mac follows from the first point on. Taps are somebody else's.
final class Hand: UIGestureRecognizer {
  enum Step {
    /// The first finger came down, whatever it is about to do.
    case touch(CGPoint)
    /// It stayed down long enough to pick something up.
    case ready
    /// It stayed down and never moved.
    case menu(CGPoint)
    case begin(Finger.Way, CGPoint)
    case move(CGPoint)
    case end(CGPoint, CGVector)
    case cancel
  }
  /// Places are in the window, because the picture may move under the finger.
  var onStep: (Step) -> Void = { _ in }
  /// Two fingers scroll the Mac. Off when they are needed to move a picture that is bigger than the screen.
  var rolls = false
  private var fingers = [UITouch]()
  private var start = CGPoint.zero
  private var apart = 0.0
  private var way: Finger.Way?
  private var isHeld = false
  private var isOver = false
  private var pacer = Pacer()
  private var clock: Task<Void, Never>?

  private var middle: CGPoint {
    let places = fingers.prefix(way == .slide || way == .carry ? 1 : 2).map { $0.location(in: nil) }
    return CGPoint(x: places.map(\.x).reduce(0, +) / Double(places.count), y: places.map(\.y).reduce(0, +) / Double(places.count))
  }
  private var span: Double {
    guard fingers.count == 2 else { return 0 }
    let (a, b) = (fingers[0].location(in: nil), fingers[1].location(in: nil))
    return hypot(a.x - b.x, a.y - b.y)
  }

  override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
    // A palm beside the finger that holds something doesn't matter.
    if way == .carry { return touches.forEach { ignore($0, for: event) } }
    fingers += touches
    guard way == nil, !isHeld, fingers.count < 3, fingers.count == 1 || rolls else { return giveUp() }
    start = middle
    apart = span
    clock?.cancel()
    if fingers.count == 1 {
      onStep(.touch(start))
      if fingers[0].type == .direct { waitForHold() }
    }
  }
  private func waitForHold() {
    clock = Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(420))
      guard !Task.isCancelled, let self, self.state == .possible else { return }
      self.isHeld = true
      self.state = .began
      self.onStep(.ready)
      try? await Task.sleep(for: .milliseconds(430))
      guard !Task.isCancelled, self.isHeld, self.way == nil, !self.isOver else { return }
      self.isOver = true
      self.onStep(.menu(self.start))
    }
  }
  override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
    guard !isOver, !fingers.isEmpty else { return }
    let place = middle
    if way != nil { return go(place, event) }
    let far = hypot(place.x - start.x, place.y - start.y)
    if fingers.count == 2 {
      // Fingers that move apart want the picture closer, not the page further.
      let spread = abs(span - apart)
      if spread >= 12, spread > far { return giveUp() }
      if far >= 8, far > spread { begin(.roll, place, event) }
    } else {
      let isFinger = fingers[0].type == .direct
      if far >= (isFinger ? isHeld ? 5 : 8 : 3) { begin(isHeld || !isFinger ? .carry : .slide, place, event) }
    }
  }
  private func begin(_ way: Finger.Way, _ place: CGPoint, _ event: UIEvent) {
    self.way = way
    clock?.cancel()
    if state == .possible { state = .began }
    onStep(.begin(way, start))
    go(place, event)
  }
  private func go(_ place: CGPoint, _ event: UIEvent) {
    pacer.add(place, at: event.timestamp)
    onStep(.move(place))
  }
  override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
    guard touches.contains(where: fingers.contains) else { return }
    clock?.cancel()
    if way != nil {
      let place = middle
      way = nil
      onStep(.end(place, pacer.speed(at: event.timestamp)))
      state = .ended
    } else if isHeld {
      if !isOver { onStep(.menu(start)) }
      isOver = true
      state = .ended
    } else {
      state = .failed
    }
  }
  override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { giveUp() }
  private func giveUp() {
    clock?.cancel()
    letGo()
    state = state == .possible ? .failed : .cancelled
  }
  private func letGo() {
    guard way != nil else { return }
    way = nil
    onStep(.cancel)
  }
  /// Also when three fingers or the end of the picture take over.
  override func reset() {
    clock?.cancel()
    letGo()
    (fingers, isHeld, isOver, pacer) = ([], false, false, Pacer())
  }
  /// Two fingers could still do either, so the zoom waits until it is clear.
  override func shouldBeRequiredToFail(by other: UIGestureRecognizer) -> Bool { rolls && other is UIPinchGestureRecognizer }
}
