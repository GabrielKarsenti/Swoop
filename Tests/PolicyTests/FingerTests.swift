import Foundation
import Policy
import Testing

private let display = CGRect(x: 0, y: 0, width: 1728, height: 1117)

@Test func aFingerSurvivesTheTripAndOldAppsStillPress() throws {
  let sent: [PhoneMessage] = [
    .finger(Finger(.down, .slide, x: 0.5, y: 0.25, reach: 0.01)), .finger(Finger(.up, .carry, x: 1.2, y: -0.1, speedX: 3, keys: [.option])),
    .press(Press(x: 0.1, y: 0.2, keys: [.command, .shift])),
  ]
  for message in sent { #expect(try Packet(message).fromPhone == message) }
  #expect(try Packet(MacMessage.holding).fromMac == .holding)
  // From before there were keys to hold.
  let old = Data(#"{"press":{"_0":{"x":0.5,"y":0.5,"isSecondary":false}}}"#.utf8)
  #expect(Packet(.message, old).fromPhone == .press(Press(x: 0.5, y: 0.5)))
  let welcome = Data(#"{"version":1,"mac":"Mac","hosts":[],"port":5,"displays":[]}"#.utf8)
  #expect(try JSONDecoder().decode(Welcome.self, from: welcome).takesFingers == nil)
}

@Test func aFingerMayLeaveThePictureButNotTheRoom() {
  #expect(Finger(.move, .carry, x: 0.5, y: 0.5).point(on: display) == CGPoint(x: 864, y: 558.5))
  #expect(Finger(.move, .carry, x: 1.1, y: 0.5).point(on: display) != nil)
  for bad in [Double.nan, .infinity, 9, -9] { #expect(Finger(.move, .carry, x: bad, y: 0.5).point(on: display) == nil) }
  #expect(Finger(.up, .slide, x: 0, y: 0, speedX: .nan).speed(on: display) == .zero)
  #expect(Finger(.up, .slide, x: 0, y: 0, speedX: 900).speed(on: display).dx == 34560.0)
  #expect(Finger(.down, .slide, x: 0, y: 0, reach: 5).reach(on: display) == 24)
}

@Test func aFingerThatRestsHasNoSpeed() {
  var pacer = Pacer()
  for n in 0...10 { pacer.add(CGPoint(x: Double(n) * 10, y: 0), at: Double(n) * 0.01) }
  #expect(abs(pacer.speed(at: 0.1).dx - 1000) < 1)
  #expect(pacer.speed(at: 0.1).dy == 0)
  #expect(pacer.speed(at: 0.4) == .zero)
  #expect(Pacer().speed(at: 0) == .zero)
}

@Test func aPageStaysUnderTheFinger() {
  // Many small moves add up to exactly the way of the finger.
  var scroll = Scrolling(from: .zero)
  var (x, y) = (0, 0)
  for n in 1...300 {
    let step = scroll.move(to: CGPoint(x: Double(n) * 0.31, y: Double(n) * 0.33))
    (x, y) = (x + step.x, y + step.y)
  }
  #expect(abs(x - 93) <= 1 && abs(y - 99) <= 1)
  // Clearly down stays down, however the finger drifts.
  var down = Scrolling(from: .zero)
  #expect(down.move(to: CGPoint(x: 2, y: 20)) == (0, 20))
  #expect(down.move(to: CGPoint(x: 60, y: 25)) == (0, 5))
  var across = Scrolling(from: .zero)
  #expect(across.move(to: CGPoint(x: -20, y: 3)) == (-20, 0))
  #expect(across.move(to: CGPoint(x: -20, y: 3)) == (0, 0))
}

@Test func aPageGlidesOnAndStops() throws {
  var scroll = Scrolling(from: .zero)
  _ = scroll.move(to: CGPoint(x: 0, y: -30))
  #expect(scroll.coast(CGVector(dx: 0, dy: -30)) == nil)
  // Only the way it went before, even if the finger lifts to the side.
  #expect(scroll.coast(CGVector(dx: 900, dy: 0)) == nil)
  var coast = try #require(scroll.coast(CGVector(dx: 200, dy: -2000)))
  var (way, time, before) = (0, 0.0, Int.max)
  while let step = coast.step(1 / 120.0) {
    #expect(step.x == 0 && step.y <= 0)
    if Int(time * 120) % 12 == 0 {
      #expect(abs(step.y) <= before)
      before = abs(step.y) + 1
    }
    way += step.y
    time += 1 / 120.0
    try #require(time < 5)
  }
  // About a second's worth of half the speed, as on an iPhone.
  #expect((-1000...(-960)).contains(way))
  #expect((1.5...3).contains(time))
}

private func spot(_ change: (inout Spot) -> Void = { _ in }) -> Spot {
  var spot = Spot()
  spot.window = CGRect(x: 200, y: 100, width: 800, height: 600)
  spot.closeButton = CGRect(x: 212, y: 119, width: 14, height: 14)
  change(&spot)
  return spot
}

@Test func mostOfAWindowScrolls() {
  #expect(spot().hold(at: CGPoint(x: 600, y: 400), reach: 12, on: display) == .scroll)
  #expect(Spot().hold(at: CGPoint(x: 600, y: 400), reach: 12, on: display) == .scroll)
  // Close to the edge there is still something to scroll.
  #expect(spot().hold(at: CGPoint(x: 990, y: 400), reach: 24, on: display) == .scroll)
}

@Test func aWindowMovesByItsBar() {
  // The close button is in the middle of a bar 52 points high.
  #expect(spot().hold(at: CGPoint(x: 600, y: 148), reach: 12, on: display) == .window(CGPoint(x: 600, y: 148)))
  #expect(spot().hold(at: CGPoint(x: 600, y: 103), reach: 12, on: display) == .window(CGPoint(x: 600, y: 103)))
  #expect(spot().hold(at: CGPoint(x: 600, y: 156), reach: 12, on: display) == .scroll)
  #expect(spot { $0.closeButton = nil }.hold(at: CGPoint(x: 600, y: 120), reach: 12, on: display) == .scroll)
  #expect(spot { $0.isFullScreen = true }.hold(at: CGPoint(x: 600, y: 120), reach: 12, on: display) == .scroll)
}

@Test func aWindowChangesSizeByItsEdges() {
  func grabs(_ x: Double, _ y: Double, _ to: CGPoint?, _ spot: Spot = spot()) {
    #expect(spot.hold(at: CGPoint(x: x, y: y), reach: 12, on: display) == to.map(Spot.Hold.grab) ?? .scroll)
  }
  grabs(1009, 400, CGPoint(x: 999, y: 400))
  grabs(192, 400, CGPoint(x: 201, y: 400))
  grabs(600, 706, CGPoint(x: 600, y: 699))
  grabs(600, 94, CGPoint(x: 600, y: 101))
  grabs(1006, 690, CGPoint(x: 999, y: 699))
  grabs(204, 703, CGPoint(x: 201, y: 699))
  // Too far away, or it can't change size.
  grabs(1020, 400, nil)
  grabs(1005, 400, nil, spot { $0.canResize = false })
  // At the end of the display there is nothing to pull.
  grabs(1726, 400, nil, spot { $0.window = CGRect(x: 0, y: 30, width: 1728, height: 1087) })
}

@Test func slidersSlideAndBarsOnlyWhenTheyStay() {
  let point = CGPoint(x: 600, y: 400)
  #expect(spot { $0.roles = ["AXValueIndicator", "AXSlider"] }.hold(at: point, reach: 12, on: display) == .grab(point))
  #expect(spot { $0.roles = ["AXScrollBar", "AXScrollArea"] }.hold(at: point, reach: 12, on: display) == .scroll)
  #expect(spot { ($0.roles, $0.showsBars) = (["AXScrollBar"], true) }.hold(at: point, reach: 12, on: display) == .grab(point))
  #expect(spot { $0.roles = ["AXStaticText", "AXGroup", "AXWebArea"] }.hold(at: point, reach: 12, on: display) == .scroll)
}

@Test func onlyAThrowFillsHalfTheScreen() {
  #expect(Spot.flick(CGVector(dx: -2400, dy: 300)) == "left" && Spot.flick(CGVector(dx: 2400, dy: -300)) == "right")
  #expect(Spot.flick(CGVector(dx: 700, dy: 0)) == nil && Spot.flick(CGVector(dx: 2000, dy: 1800)) == nil)
}
