import SwiftUI
import UIKit

/// The Mac's screen, or the button that turns it on.
struct ScreenPane: View {
  let screen: ScreenFeed
  let canShow: Bool
  let canZoom: Bool
  let show: () -> Void
  let tap: () -> Void
  var body: some View {
    ZStack {
      Color(white: canZoom && screen.phase == .live ? 0 : 0.09)
      ZoomableScreen(canvas: screen.canvas, size: screen.size, canZoom: canZoom, tap: tap)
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
  let size: CGSize
  let canZoom: Bool
  let tap: () -> Void
  func makeCoordinator() -> Coordinator { Coordinator() }
  func makeUIView(context: Context) -> Zoomer {
    let zoomer = Zoomer(canvas)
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
    zoomer.canZoom = canZoom
    zoomer.picture = size
  }
  final class Coordinator: NSObject {
    var tap: () -> Void = {}
    @objc func once() { tap() }
  }
}
private final class Zoomer: UIScrollView, UIScrollViewDelegate {
  private let canvas: ScreenCanvas
  private var laid = CGSize.zero
  var picture = CGSize(width: 16, height: 10) { didSet { if picture != oldValue { fit() } } }
  var canZoom = false {
    didSet {
      guard canZoom != oldValue else { return }
      maximumZoomScale = canZoom ? 6 : 1
      isScrollEnabled = canZoom
      if !canZoom { setZoomScale(1, animated: false) }
      fit()
    }
  }
  init(_ canvas: ScreenCanvas) {
    self.canvas = canvas
    super.init(frame: .zero)
    delegate = self
    minimumZoomScale = 1
    maximumZoomScale = 1
    isScrollEnabled = false
    showsHorizontalScrollIndicator = false
    showsVerticalScrollIndicator = false
    contentInsetAdjustmentBehavior = .never
    backgroundColor = .black
    addSubview(canvas)
  }
  required init?(coder: NSCoder) { nil }
  override func layoutSubviews() {
    super.layoutSubviews()
    if bounds.size != laid { fit() }
  }
  /// The whole screen inside the view, in the middle.
  private func fit() {
    laid = bounds.size
    guard laid.width > 0, laid.height > 0, picture.width > 0 else { return }
    let zoom = zoomScale
    setZoomScale(1, animated: false)
    let scale = min(laid.width / picture.width, laid.height / picture.height)
    canvas.frame = CGRect(x: 0, y: 0, width: picture.width * scale, height: picture.height * scale)
    contentSize = canvas.frame.size
    setZoomScale(zoom, animated: false)
    center()
  }
  private func center() {
    contentInset = UIEdgeInsets(
      top: max(0, (bounds.height - contentSize.height) / 2), left: max(0, (bounds.width - contentSize.width) / 2), bottom: 0, right: 0)
  }
  @objc func magnify(_ gesture: UITapGestureRecognizer) {
    guard canZoom else { return }
    guard zoomScale < 1.05 else { return setZoomScale(1, animated: true) }
    let point = gesture.location(in: canvas)
    let size = CGSize(width: bounds.width / 2.6, height: bounds.height / 2.6)
    zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height), animated: true)
  }
  func viewForZooming(in scrollView: UIScrollView) -> UIView? { canvas }
  func scrollViewDidZoom(_ scrollView: UIScrollView) { center() }
}
