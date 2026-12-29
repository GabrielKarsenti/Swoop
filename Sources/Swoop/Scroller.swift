import AppKit
import Policy

/// Scrolls the window in front and makes sure that something really moved. The wheel comes first. Where an app
/// ignores it, the scroll bar at the side is moved instead.
@MainActor
enum Scroller {
  private struct Pane {
    let element: AXUIElement
    let rect: CGRect
    let bar: AXUIElement?
    /// What the pointer goes to, when it was said.
    var spot: CGPoint? = nil
    var place: Double? { (bar?.attr("AXValue") as? NSNumber)?.doubleValue }
  }
  /// Something on the page, and where it was before.
  private struct Probe {
    let point: CGPoint
    let element: AXUIElement
    let corner: CGPoint?
    let words: Words?
  }
  /// The first words at a spot, and where they stand.
  private struct Words: Equatable {
    let text: String
    let (left, top): (Int, Int)
    init?(at element: AXUIElement) {
      // The box around a paragraph has no words of its own.
      var queue = [element]
      var pos = 0
      while pos < queue.count, pos < 14 {
        let node = queue[pos]
        pos += 1
        let label = node.label
        if !label.isEmpty, let bounds = node.bounds {
          (text, left, top) = (label, Int(bounds.minX), Int(bounds.minY))
          return
        }
        queue.append(contentsOf: (node.attr("AXChildren") as? [AXUIElement] ?? []).prefix(6))
      }
      return nil
    }
  }

  /// `direction` is 1 for up and -1 for down, or 1 for left and -1 for right when it goes `sideways`. One `screens` is a
  /// little less than what is visible, so no line is skipped. `place` picks the list, table or map there.
  static func scroll(
    _ direction: Int, screens: Int, sideways: Bool = false, at place: CGPoint? = nil, flags: CGEventFlags = [], in state: ViewState
  ) async throws {
    let target = state.target
    let pane = pane(in: state, at: place, sideways: sideways)
    var probes = probes(in: pane, of: target)
    // While a page adds to itself, it answers every spot with the same part. Its lines still say where they are.
    if probes.count < 3, pane.bar == nil { probes += lines(in: pane) }
    let start = pane.place
    let length = sideways ? pane.rect.width : pane.rect.height
    // With a key held it zooms, and there a screenful is far too much.
    let distance = flags.isEmpty ? Paging.points(screens: screens, height: length) : screens * 120

    if !target.behind {
      let pointer = CGEvent(source: nil)?.location
      defer { if let pointer { CGWarpMouseCursorPosition(pointer) } }
      for spot in place.map({ [$0] }) ?? spots(in: pane.rect) where isOnTop(spot, target) {
        try Task.checkCancellation()
        // A scroll goes to whatever is under the pointer.
        Mouse.send(.mouseMoved, spot, flags: flags)
        try await Task.sleep(for: .milliseconds(25))
        for part in Paging.parts(of: distance, most: flags.isEmpty ? 120 : 20) {
          Mouse.scroll(sideways ? direction * part : 0, sideways ? 0 : direction * part, at: spot, flags: flags)
          try await Task.sleep(for: .milliseconds(8))
        }
        // A zoom shows in the picture, not in where things stand.
        if !flags.isEmpty { return }
        if try await moved(pane, start, probes, target) { return }
      }
    }
    guard flags.isEmpty else { throw Problem("Something is covering that spot.") }
    // The same as dragging the bar.
    if let bar = pane.bar, let start, bar.settable("AXValue"), !Paging.isAtEnd(start, direction: direction) {
      let content = (pane.element.attr("AXContents") as? [AXUIElement])?.compactMap { sideways ? $0.bounds?.width : $0.bounds?.height }.max()
      let goal = Paging.bar(from: start, direction: direction, points: distance, visible: length, content: content.map(Double.init))
      if AXUIElementSetAttributeValue(bar, "AXValue" as CFString, goal as CFNumber) == .success,
        try await moved(pane, start, probes, target)
      {
        return
      }
    }
    let end = sideways ? direction < 0 ? "right edge" : "left edge" : direction < 0 ? "bottom" : "top"
    if let place = pane.place, Paging.isAtEnd(place, direction: direction) {
      throw Problem("This is already the \(end), so there is nothing more to scroll to.")
    }
    throw Problem("Nothing moved in " + target.name + ". This is probably already the \(end).")
  }

  /// The largest part of the window that scrolls, which is where the content is, not the list beside it. With a `place`
  /// it is the smallest one around that.
  private static func pane(in state: ViewState, at place: CGPoint?, sideways: Bool) -> Pane {
    var queue = [ViewState.sheet(on: state.window) ?? state.window]
    var best: Pane?
    var pos = 0
    let limit = ProcessInfo.processInfo.systemUptime + 0.4
    while pos < queue.count, pos < 700, ProcessInfo.processInfo.systemUptime < limit {
      let element = queue[pos]
      pos += 1
      let role = element.text("AXRole")
      if role == "AXScrollArea" || role == "AXWebArea", let bounds = element.bounds {
        let rect = bounds.intersection(state.frame)
        let size = rect.width * rect.height
        let old = best.map { $0.rect.width * $0.rect.height }
        let fits = place.map { rect.contains($0) && size <= old ?? .infinity } ?? (rect.width > 80 && rect.height > 60 && size > old ?? 0)
        if !rect.isNull, fits {
          best = Pane(element: element, rect: rect, bar: element.element(sideways ? "AXHorizontalScrollBar" : "AXVerticalScrollBar"), spot: place)
        }
      }
      // What is inside of a page is found by the pointer.
      if role == "AXWebArea" { continue }
      queue.append(contentsOf: (element.attr("AXChildren") as? [AXUIElement] ?? []).prefix(60))
    }
    return best ?? Pane(element: state.window, rect: state.frame, bar: nil, spot: place)
  }
  /// The middle first. A map, a box or a fixed column can be there, so two more follow.
  private static func spots(in rect: CGRect) -> [CGPoint] {
    [(0.5, 0.5), (0.62, 0.3), (0.38, 0.72)].map { CGPoint(x: rect.minX + rect.width * $0.0, y: rect.minY + rect.height * $0.1) }
  }
  private static func isOnTop(_ point: CGPoint, _ target: Target) -> Bool {
    AXUIElementCreateSystemWide().element(at: point)?.isPart(of: target) == true
  }
  private static func probes(in pane: Pane, of target: Target) -> [Probe] {
    var found = [Probe]()
    // A list beside the page is narrow, so the looks stay close to the chosen spot: above and below it, and beside it.
    let around = pane.spot.map { spot in
      [-240, -120, -40, 0, 40, 120, 240].flatMap { [CGPoint(x: spot.x, y: spot.y + $0), CGPoint(x: spot.x + $0, y: spot.y)] }.filter(pane.rect.contains)
    }
    let grid = [0.3, 0.5, 0.7].flatMap { x in
      [0.2, 0.4, 0.6, 0.8].map { CGPoint(x: pane.rect.minX + pane.rect.width * x, y: pane.rect.minY + pane.rect.height * $0) }
    }
    for point in around ?? grid {
      guard let element = target.app.element(at: point), !found.contains(where: { CFEqual($0.element, element) }) else { continue }
      found.append(Probe(point: point, element: element, corner: element.bounds?.origin, words: Words(at: element)))
    }
    return found
  }
  /// Some lines of text that are in view, found by going through the page.
  private static func lines(in pane: Pane) -> [Probe] {
    var stack = [pane.element]
    var found = [Probe]()
    var count = 0
    let limit = ProcessInfo.processInfo.systemUptime + 0.3
    while let node = stack.popLast(), found.count < 8, count < 900, ProcessInfo.processInfo.systemUptime < limit {
      count += 1
      if ["AXStaticText", "AXHeading"].contains(node.text("AXRole")) {
        if let bounds = node.bounds, pane.rect.contains(bounds) {
          found.append(Probe(point: CGPoint(x: bounds.midX, y: bounds.midY), element: node, corner: bounds.origin, words: nil))
        }
        continue
      }
      stack.append(contentsOf: (node.attr("AXChildren") as? [AXUIElement] ?? []).prefix(200).reversed())
    }
    return found
  }
  private static func moved(_ pane: Pane, _ start: Double?, _ probes: [Probe], _ target: Target) async throws -> Bool {
    for _ in 0..<7 {
      try await Task.sleep(for: .milliseconds(70))
      if let start, let now = pane.place, abs(now - start) > 0.0005 { return true }
      for probe in probes {
        if let old = probe.corner, let now = probe.element.bounds?.origin, abs(now.y - old.y) > 3 || abs(now.x - old.x) > 3 { return true }
        // A page that adds to itself, or throws away what is out of view, replaces its parts. Then what stands at that
        // spot now is something else. A clock that ticks stays the same part.
        if let old = probe.words, let element = target.app.element(at: probe.point), !CFEqual(element, probe.element),
          let now = Words(at: element), now != old
        {
          return true
        }
      }
    }
    #if LAB
      Lab.sent.append("  no scroll seen: \(probes.count) spots, \(probes.filter { $0.words != nil }.count) with words, bar \(start.map { String($0) } ?? "none")")
    #endif
    return false
  }
}
