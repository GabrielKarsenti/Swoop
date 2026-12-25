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
  let show: () -> Void
  let tap: () -> Void
  var body: some View {
    ZStack {
      Color(white: canZoom && screen.phase == .live ? 0 : 0.09)
      ZoomableScreen(canvas: screen.canvas, zoom: zoom, size: screen.size, canZoom: canZoom, fills: fills, tap: tap)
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
    VStack(spacing: 14) {
      switch phase {
      case .starting:
        ProgressView().tint(.white)
        Text("Getting your Mac’s screen…").foregroundStyle(.white.opacity(0.7))
      case .trouble(let text):
        Text(text).foregroundStyle(.white).multilineTextAlignment(.center)
        ShowButton(title: "Try Again", show: show).disabled(!canShow)
      case .off, .live:
        ShowButton(title: "Show Mac Screen", show: show).disabled(!canShow)
      }
    }
    .font(.callout)
    .padding(24)
    .environment(\.colorScheme, .dark)
  }
}
private struct ShowButton: View {
  let title: LocalizedStringKey
  let show: () -> Void
  var body: some View {
    Button(action: show) { Label(title, systemImage: "macbook").padding(.horizontal, 6).padding(.vertical, 4) }
      .tint(.white)
      .buttonStyle(.glass)
      .controlSize(.large)
  }
}

/// Pinch or double-tap to read small text.
private struct ZoomableScreen: UIViewRepresentable {
  let canvas: ScreenCanvas
  let zoom: ScreenZoom
  let size: CGSize
  let canZoom: Bool
  let fills: Bool
  let tap: () -> Void
  func makeCoordinator() -> Coordinator { Coordinator() }
  func makeUIView(context: Context) -> Zoomer {
    let zoomer = Zoomer(canvas)
    zoom.zoomer = zoomer
    zoomer.onCloser = { [weak zoom] in zoom?.isCloser = $0 }
    let once = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.once))
    let twice = UITapGestureRecognizer(target: zoomer, action: #selector(Zoomer.magnify))
    twice.numberOfTapsRequired = 2
    once.require(toFail: twice)
    zoomer.addGestureRecognizer(once)
    zoomer.addGestureRecognizer(twice)
    return zoomer
  }
  func updateUIView(_ zoomer: Zoomer, context: Context) {
    context.coordinator.tap = tap
    zoomer.show(size, canZoom: canZoom, fills: fills)
  }
  final class Coordinator: NSObject {
    var tap: () -> Void = {}
    @objc func once() { tap() }
  }
}
/// The picture keeps one size and is only scaled. A video layer that changes size while the device
/// turns can keep showing the picture in its old size.
private final class Zoomer: UIScrollView, UIScrollViewDelegate {
  private let canvas: ScreenCanvas
  private var laid = CGSize.zero
  private var picture = CGSize.zero
  private var canZoom = false
  private var fills = false
  var onCloser: (Bool) -> Void = { _ in }
  private var isCloser = false
  /// The scale at which the whole screen just fits.
  private var whole = 1.0
  /// Where it is before anyone zooms: all of the screen, or no black at the edges.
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
    backgroundColor = .black
    addSubview(canvas)
  }
  required init?(coder: NSCoder) { nil }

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
    if bounds.size != laid { fit(again: (laid.width > laid.height) != (bounds.width > bounds.height)) }
  }
  /// `again` starts over. Otherwise it stays as close as the person zoomed.
  private func fit(again: Bool, animated: Bool = false) {
    guard bounds.width > 0, bounds.height > 0, picture.width > 0 else { return }
    laid = bounds.size
    let nearer = zoomScale / whole
    whole = min(bounds.width / canvas.bounds.width, bounds.height / canvas.bounds.height)
    maximumZoomScale = canZoom ? whole * 6 : whole
    minimumZoomScale = whole
    let scale = again ? rest : min(max(whole * nearer, whole), maximumZoomScale)
    guard !animated else { return glide { self.setZoomScale(scale, animated: false) } }
    setZoomScale(scale, animated: false)
    center()
    if again { contentOffset = CGPoint(x: -contentInset.left, y: -contentInset.top) }
    tell()
  }
  func step(closer: Bool) {
    guard canZoom else { return }
    glide { self.setZoomScale(min(max(self.zoomScale * (closer ? 1.6 : 1 / 1.6), self.minimumZoomScale), self.maximumZoomScale), animated: false) }
  }
  /// The scroll view's own zoom animation loses every touch until it ends, on other buttons too.
  private func glide(_ change: @escaping () -> Void) {
    UIView.animate(springDuration: 0.35, bounce: 0, options: [.allowUserInteraction, .beginFromCurrentState], animations: change)
  }
  /// Told a moment later, because this can happen while SwiftUI is laying out.
  private func tell() {
    let now = zoomScale > whole * 1.02
    guard now != isCloser else { return }
    isCloser = now
    DispatchQueue.main.async { [weak self] in self?.onCloser(now) }
  }
  private func center() {
    contentInset = UIEdgeInsets(
      top: max(0, (bounds.height - contentSize.height) / 2), left: max(0, (bounds.width - contentSize.width) / 2), bottom: 0, right: 0)
  }
  @objc func magnify(_ gesture: UITapGestureRecognizer) {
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
}
