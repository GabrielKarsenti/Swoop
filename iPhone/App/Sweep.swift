import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Three fingers across the picture, like on the Mac's trackpad. As soon as the third one is down,
/// nothing else counts: no tap, no hold and no moving of the picture. It looks at the fingers
/// themselves, because a quick swipe can be over before iOS's own pan has reported a move.
final class Sweep: UIGestureRecognizer {
  var onStart: () -> Void = {}
  var onSwipe: (Swipe) -> Void = { _ in }
  /// Where each finger was when there were three.
  private var fingers = [UITouch: CGPoint]()
  private var isDone = false

  override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
    touches.forEach { fingers[$0] = .zero }
    guard fingers.count >= 3 else { return }
    // A fourth finger means something else.
    if fingers.count > 3 { isDone = true }
    for finger in fingers.keys { fingers[finger] = finger.location(in: nil) }
    if state == .possible {
      state = .began
      onStart()
    }
  }
  override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) { look() }
  override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
    look()
    leave(touches, .ended)
  }
  override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { leave(touches, .cancelled) }
  override func reset() {
    fingers = [:]
    isDone = false
  }
  /// The picture may already move under the first two.
  override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }

  /// Once for each time the fingers come down, as soon as it is clear where they go.
  private func look() {
    guard !isDone, fingers.count == 3 else { return }
    let ways = fingers.map { finger, start in (finger.location(in: nil).x - start.x, finger.location(in: nil).y - start.y) }
    guard let swipe = Swipe(ways.map(\.0).reduce(0, +) / 3, ways.map(\.1).reduce(0, +) / 3) else { return }
    isDone = true
    onSwipe(swipe)
  }
  private func leave(_ touches: Set<UITouch>, _ end: UIGestureRecognizer.State) {
    touches.forEach { fingers[$0] = nil }
    guard fingers.isEmpty else { return }
    state = state == .possible ? .failed : end
  }
}
