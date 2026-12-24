import AppKit
import Policy
import ScreenCaptureKit
import os

/// The places from the picture memory, ready for whoever reads a window.
enum Album {
  private static let looks = OSAllocatedUnfairLock(initialState: [String: Look]())
  /// `key` is an app's bundle or a site's name.
  static func look(_ key: String) -> Look? { looks.withLock { $0[key] } }
  /// What the memory knows about the window in a picture, in the same 0 to 1000 as `point`.
  static func hints(_ bundle: String, in picture: CGRect) -> String {
    guard picture.width > 0, picture.height > 0, let look = look(bundle) else { return "" }
    let spots = look.pins.prefix(26).compactMap { pin -> String? in
      guard let place = pin.places(in: picture).first(where: { picture.contains($0) }) else { return nil }
      return pin.name + " \(Int((place.x - picture.minX) / picture.width * 1000)) \(Int((place.y - picture.minY) / picture.height * 1000))"
    }
    return spots.isEmpty ? "" : "KNOWN PLACES in the picture, from memory. Check that they are still there: " + spots.joined(separator: "; ") + "\n"
  }
  static func fill(from vault: Vault) {
    var all = [String: Look]()
    for note in vault.notes {
      if let bundle = note.bundle, let look = vault.look(bundle: bundle) { all[bundle] = look }
      if let site = note.header["site"], let look = vault.look(site: site) { all[site] = look }
    }
    let ready = all
    looks.withLock { $0 = ready }
  }
}

/// A picture of a window for Swoop's memory. The whole picture is blurred until no word or face
/// is left. Then only small buttons with ordinary names are put back in sharp and numbered.
struct Portrait {
  let jpeg: Data
  let marks: [Vault.Mark]
  let size: CGSize

  /// One thing in the window that is worth remembering.
  struct Part {
    let role, label: String
    let rect: CGRect
  }
  struct Reading {
    var controls = [Part]()
    var areas = [Part]()
    var page: URL?
    var paper = CGRect.null
    /// Where words and pictures are. Only the places, so the layout shows and nothing can be read.
    var words = [CGRect]()
    var images = [CGRect]()
    /// Buttons without a name.
    var nameless = 0
    /// Kinds and sizes of the big parts, for the trial report. No words.
    var shape = [String]()
  }

  /// The window to look at. It doesn't have to be in front.
  static func window(of target: Target) throws -> (AXUIElement, CGRect) {
    guard target.eligible else { throw Problem(target.name + " is off limits for me.") }
    guard AXIsProcessTrusted() else { throw Problem("Enable Accessibility in Permissions.") }
    let app = target.app
    guard app.element("AXFocusedUIElement")?.protectedField != true else {
      throw Problem("Protected fields are excluded.")
    }
    let all = [app.element("AXFocusedWindow"), app.element("AXMainWindow")].compactMap { $0 }
      + (app.attr("AXWindows") as? [AXUIElement] ?? [])
    for win in all {
      if win.text("AXRole") == "AXWindow", win.attr("AXModal") as? Bool != true,
        win.attr("AXMinimized") as? Bool != true,
        !["AXDialog", "AXSystemDialog", "AXFloatingWindow"].contains(win.text("AXSubrole")),
        (win.attr("AXSheets") as? [AXUIElement] ?? []).isEmpty,
        let rect = win.bounds, rect.width > 380, rect.height > 280
      {
        return (win, rect)
      }
    }
    throw Problem("Open a regular " + target.name + " window first.")
  }

  private static let places: Set<String> = [
    "AXOutline", "AXTable", "AXList", "AXWebArea", "AXTabGroup", "AXToolbar", "AXCollection", "AXGrid", "AXBrowser",
  ]
  /// A browser or web app that nobody asked before needs a moment to describe itself.
  static func read(_ window: AXUIElement, _ frame: CGRect, browser: Bool, patience: Int) -> Reading {
    var found = read(window, frame, browser: browser)
    for _ in 0..<patience where found.controls.count < 8 {
      Thread.sleep(forTimeInterval: 1)
      found = read(window, frame, browser: browser)
    }
    return found
  }
  static func read(_ window: AXUIElement, _ frame: CGRect, browser: Bool) -> Reading {
    var found = Reading()
    // Whether it is inside something that scrolls. What is there comes and goes.
    var queue = [(window, false)]
    var seen = Set<AXUIElement>()
    var pos = 0
    let start = ProcessInfo.processInfo.systemUptime
    while pos < queue.count, pos < 9000, ProcessInfo.processInfo.systemUptime - start < 8 {
      var (el, moving) = queue[pos]
      pos += 1
      guard seen.insert(el).inserted else { continue }
      let node = Glimpse(el)
      let role = node.role
      guard !["AXSheet", "AXDialog", "AXSecureTextField", "AXMenu", "AXMenuBar", "AXPopover"].contains(role), !node.hidden
      else { continue }
      let bounds = node.bounds.map { $0.intersection(frame) } ?? .null
      if role == "AXWebArea", found.page == nil, let url = node.url {
        found.page = url
        if browser { found.paper = bounds }
      }
      // A name in a list, which can be edited in place, isn't a text box to write in.
      let entry = moving && role == "AXTextField"
      let field = ActionPolicy.fields.contains(role) && !entry
      if role == "AXWebArea" { moving = false }
      if !bounds.isNull, bounds.width * bounds.height > frame.width * frame.height * 0.1, found.shape.count < 40 {
        found.shape.append("\(role) \(Int(bounds.minX - frame.minX)),\(Int(bounds.minY - frame.minY)) \(Int(bounds.width))×\(Int(bounds.height)) \(node.children.count)")
      }
      if !bounds.isNull, bounds.width > 5, bounds.height > 5 {
        if field || (!moving && ActionPolicy.buttons.contains(role)) {
          let label = node.label
          if label.isEmpty { found.nameless += 1 }
          if !(field && el.protectedField) {
            found.controls.append(Part(role: role, label: label, rect: bounds))
          }
        } else if entry || role == "AXStaticText" || role == "AXHeading" {
          if found.words.count < 500 { found.words.append(bounds) }
        } else if role == "AXImage" {
          if found.images.count < 200 { found.images.append(bounds) }
        } else if places.contains(role), bounds.width * bounds.height > frame.width * frame.height * 0.03 {
          found.areas.append(Part(role: role, label: node.label, rect: bounds))
        }
      }
      if field || entry { continue }
      if ["AXOutline", "AXTable", "AXGrid", "AXBrowser", "AXScrollArea", "AXCollection"].contains(role) { moving = true }
      queue.append(contentsOf: node.children.prefix(200).map { ($0, moving) })
    }
    return found
  }

  /// What to mark, in the order people read: from the top, left to right. Names that appear
  /// more than twice, such as a Close button on each tab, don't say which one is meant.
  static func marks(_ found: Reading, in frame: CGRect, bundle: String, page: Bool) -> [Vault.Mark] {
    var named = [(name: String, part: Part)]()
    // In a page or a web app the middle holds a chat, a list or an article, which changes all
    // the time. Only text boxes and the buttons right by them stay put there.
    let fields = found.controls.filter { ActionPolicy.fields.contains($0.role) }.map { $0.rect.insetBy(dx: -90, dy: -60) }
    let core = page || found.page != nil && found.paper.isNull
      ? CGRect(
        x: frame.minX + frame.width * 0.26, y: frame.minY + frame.height * 0.14,
        width: frame.width * 0.6, height: frame.height * 0.7) : .null
    for part in found.controls {
      let middle = CGPoint(x: part.rect.midX, y: part.rect.midY)
      guard page == found.paper.contains(middle), frame.contains(middle),
        !core.contains(middle) || fields.contains(where: { $0.contains(middle) }),
        let name = ActionPolicy.fields.contains(part.role) && Look.name(part.label, in: page ? "" : bundle) == nil
          ? Look.box : Look.name(part.label, in: page ? "" : bundle),
        ActionPolicy.care(label: name) != .never
      else { continue }
      if named.contains(where: { $0.name == name && abs($0.part.rect.midX - middle.x) < 4 && abs($0.part.rect.midY - middle.y) < 4 }) {
        continue
      }
      named.append((name, part))
    }
    let count = Dictionary(grouping: named, by: { Rules.normal($0.name) }).mapValues(\.count)
    var chosen = named.filter { count[Rules.normal($0.name)] == 1 }
    // Text boxes and small buttons matter most when there isn't room for all.
    if chosen.count > 26 {
      chosen = Array(chosen.enumerated().sorted {
        let a = ActionPolicy.fields.contains($0.element.part.role)
        let b = ActionPolicy.fields.contains($1.element.part.role)
        return a == b ? $0.offset < $1.offset : a
      }.map(\.element).prefix(26))
    }
    func row(_ item: (name: String, part: Part)) -> Int { Int(item.part.rect.midY / 18) }
    chosen.sort { row($0) == row($1) ? $0.part.rect.midX < $1.part.rect.midX : row($0) < row($1) }
    var marks = chosen.enumerated().map { n, item in
      let own = Look.name(item.part.label) ?? ""
      return Vault.Mark(
        tag: String(n + 1), name: item.name,
        also: own.isEmpty || Rules.normal(own) == Rules.normal(item.name) ? [] : [own.lowercased()],
        rect: item.part.rect.offsetBy(dx: -frame.minX, dy: -frame.minY), area: false)
    }
    // The big parts of the window, such as a list on the left.
    var used = [CGRect]()
    var letters = Array("ABCD")
    for area in found.areas.sorted(by: { $0.rect.width * $0.rect.height > $1.rect.width * $1.rect.height }) {
      guard !letters.isEmpty, let name = self.area(area, frame, page: page, paper: found.paper),
        !used.contains(where: { abs($0.midX - area.rect.midX) < 40 && abs($0.midY - area.rect.midY) < 40 }),
        !marks.contains(where: { $0.area && $0.name == name })
      else { continue }
      used.append(area.rect)
      marks.append(
        .init(
          tag: String(letters.removeFirst()), name: name,
          rect: area.rect.intersection(frame).offsetBy(dx: -frame.minX, dy: -frame.minY), area: true))
    }
    return marks
  }
  private static func area(_ part: Part, _ frame: CGRect, page: Bool, paper: CGRect) -> String? {
    if part.role == "AXWebArea" { return paper.isNull || page || part.rect.width < frame.width * 0.3 ? nil : "Page" }
    guard page == paper.contains(CGPoint(x: part.rect.midX, y: part.rect.midY)) else { return nil }
    if let name = Look.name(part.label) { return name }
    switch part.role {
    case "AXTabGroup": return part.rect.height < 70 ? "Tabs" : nil
    case "AXToolbar": return nil
    default:
      let left = part.rect.midX < frame.minX + frame.width * 0.35 && part.rect.height > frame.height * 0.4
      return left ? "List on the left" : part.rect.height > frame.height * 0.4 ? "Main list" : nil
    }
  }

  /// A window as it looks now, also when it is behind others or on another desktop.
  static func shoot(_ target: Target, _ frame: CGRect) async throws -> CGImage {
    guard CGPreflightScreenCaptureAccess() else {
      throw Problem("Turn on Screen Recording for Swoop first.")
    }
    let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
    let windows = content.windows.filter { $0.owningApplication?.processID == target.pid && $0.windowLayer == 0 }
    func off(_ win: SCWindow) -> CGFloat {
      abs(win.frame.width - frame.width) + abs(win.frame.height - frame.height)
        + (abs(win.frame.minX - frame.minX) + abs(win.frame.minY - frame.minY)) / 4
    }
    guard let win = windows.min(by: { off($0) < off($1) }), off(win) < 40 else {
      throw Problem("Couldn’t take a picture of " + target.name + ".")
    }
    let config = SCStreamConfiguration()
    let scale = min(2, 1500 / max(frame.width, frame.height))
    config.width = Int(win.frame.width * scale)
    config.height = Int(win.frame.height * scale)
    config.showsCursor = false
    config.capturesAudio = false
    config.ignoreShadowsSingleWindow = true
    return try await SCScreenshotManager.captureImage(
      contentFilter: SCContentFilter(desktopIndependentWindow: win), configuration: config)
  }

  /// One flat color, such as all black.
  static func blank(_ image: CGImage) -> Bool {
    let side = 24
    var cells = [UInt8](repeating: 0, count: side * side)
    let drawn = cells.withUnsafeMutableBytes { raw -> Bool in
      guard
        let small = CGContext(
          data: raw.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
      else { return false }
      small.interpolationQuality = .high
      small.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
      return true
    }
    // The outer cells hold the window's rounded corners.
    let inner = (2..<(side - 2)).flatMap { row in cells[(row * side + 2)..<(row * side + side - 2)] }
    return drawn && (inner.max() ?? 0) - (inner.min() ?? 0) < 3
  }

  /// Blur everything, put the plain buttons back, then draw the numbers and a list of them.
  static func draw(
    _ image: CGImage, window: CGRect, crop: CGRect, title: String, marks: [Vault.Mark], labels: [String: String],
    found: Reading, date: Date
  ) -> Data? {
    let scale = CGFloat(image.width) / window.width
    let part = CGRect(
      x: (crop.minX - window.minX) * scale, y: (crop.minY - window.minY) * scale,
      width: crop.width * scale, height: crop.height * scale
    ).integral.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
    guard let source = image.cropping(to: part) else { return nil }
    let width = source.width
    let height = source.height
    // One gray cell covers about four lines of text, so words, faces and photos are gone for good.
    let cell = max(40, 60 * scale)
    let small = (max(4, Int(CGFloat(width) / cell)), max(4, Int(CGFloat(height) / cell)))
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let info = CGImageAlphaInfo.premultipliedLast.rawValue
    guard
      let tiny = CGContext(
        data: nil, width: small.0, height: small.1, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
    else { return nil }
    tiny.interpolationQuality = .high
    tiny.draw(source, in: CGRect(x: 0, y: 0, width: small.0, height: small.1))
    guard let blur = tiny.makeImage() else { return nil }
    let unit = max(1, CGFloat(width) / 1300)
    let side = Int(330 * unit)
    guard
      let page = CGContext(
        data: nil, width: width + side, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info)
    else { return nil }
    page.setFillColor(CGColor(srgbRed: 0.11, green: 0.12, blue: 0.14, alpha: 1))
    page.fill(CGRect(x: 0, y: 0, width: width + side, height: height))
    page.interpolationQuality = .high
    page.draw(blur, in: CGRect(x: 0, y: 0, width: width, height: height))
    // From here on the top left corner is 0, 0, like on screen.
    page.translateBy(x: 0, y: CGFloat(height))
    page.scaleBy(x: 1, y: -1)
    func paste(_ rect: CGRect) {
      let box = rect.integral.intersection(CGRect(x: 0, y: 0, width: width, height: height))
      guard !box.isEmpty, let piece = source.cropping(to: box) else { return }
      page.saveGState()
      page.translateBy(x: box.minX, y: box.maxY)
      page.scaleBy(x: 1, y: -1)
      page.draw(piece, in: CGRect(origin: .zero, size: box.size))
      page.restoreGState()
    }
    let old = NSGraphicsContext.current
    NSGraphicsContext.current = NSGraphicsContext(cgContext: page, flipped: true)
    defer { NSGraphicsContext.current = old }
    let blue = NSColor(srgbRed: 0.16, green: 0.55, blue: 1, alpha: 1)
    let teal = NSColor(srgbRed: 0.0, green: 0.72, blue: 0.62, alpha: 1)
    func write(_ text: String, _ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor, at point: CGPoint, centered: Bool = false, width: CGFloat = 0) {
      let words = NSAttributedString(
        string: text, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color])
      let box = words.size()
      if width > 0 {
        words.draw(with: CGRect(x: point.x, y: point.y, width: width, height: 400), options: [.usesLineFragmentOrigin])
      } else {
        words.draw(at: centered ? CGPoint(x: point.x - box.width / 2, y: point.y - box.height / 2) : point)
      }
    }
    func tag(_ text: String, at center: CGPoint, _ color: NSColor) {
      let r = 11 * unit
      let circle = CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r)
      NSColor.white.setFill()
      NSBezierPath(ovalIn: circle.insetBy(dx: -1.5 * unit, dy: -1.5 * unit)).fill()
      color.setFill()
      NSBezierPath(ovalIn: circle).fill()
      write(text, 12.5 * unit, .bold, .white, at: center, centered: true)
    }
    func scaled(_ rect: CGRect) -> CGRect {
      CGRect(x: rect.minX * scale, y: rect.minY * scale, width: rect.width * scale, height: rect.height * scale)
    }
    // Blank bars for words and boxes for pictures, on a dark or light window.
    var gray = [UInt8](repeating: 0, count: 1)
    gray.withUnsafeMutableBytes { raw in
      let dot = CGContext(
        data: raw.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 1,
        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
      dot?.interpolationQuality = .high
      dot?.draw(blur, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    }
    let dark = gray[0] < 128
    func inside(_ rect: CGRect) -> CGRect? {
      let part = rect.intersection(crop)
      guard !part.isNull, part.width > 5, part.height > 5 else { return nil }
      return scaled(part.offsetBy(dx: -crop.minX, dy: -crop.minY))
    }
    NSColor(white: dark ? 1 : 0, alpha: dark ? 0.13 : 0.1).setFill()
    for rect in found.images.compactMap(inside) where rect.width < CGFloat(width) * 0.9 {
      let round = min(8 * unit, min(rect.width, rect.height) / 2)
      NSBezierPath(roundedRect: rect, xRadius: round, yRadius: round).fill()
    }
    NSColor(white: dark ? 1 : 0, alpha: dark ? 0.24 : 0.17).setFill()
    for rect in found.words.compactMap(inside) {
      let step = 20 * scale
      let rows = max(1, Int((rect.height / step).rounded()))
      let tall = min(9 * scale, rect.height * 0.6)
      for row in 0..<rows {
        let y = rect.minY + (CGFloat(row) + 0.5) * rect.height / CGFloat(rows) - tall / 2
        // Rounded to steps, so the length says little about the words.
        let full = max(24 * scale, (rect.width / (24 * scale)).rounded() * 24 * scale)
        let wide = min(rect.width, row == rows - 1 && rows > 1 ? full * 0.6 : full)
        NSBezierPath(
          roundedRect: CGRect(x: rect.minX, y: y, width: wide, height: tall), xRadius: tall / 2, yRadius: tall / 2
        ).fill()
      }
    }
    for mark in marks where mark.area {
      let rect = scaled(mark.rect).insetBy(dx: 5 * unit, dy: 5 * unit)
      let path = NSBezierPath(roundedRect: rect, xRadius: 9 * unit, yRadius: 9 * unit)
      path.lineWidth = 2 * unit
      path.setLineDash([9 * unit, 6 * unit], count: 2, phase: 0)
      teal.setStroke()
      path.stroke()
    }
    for mark in marks where !mark.area {
      let rect = scaled(mark.rect)
      if Look.sharp(labels[mark.tag] ?? "", size: mark.rect.size) { paste(rect) }
      let path = NSBezierPath(roundedRect: rect.insetBy(dx: -2 * unit, dy: -2 * unit), xRadius: 6 * unit, yRadius: 6 * unit)
      path.lineWidth = 2 * unit
      blue.setStroke()
      path.stroke()
    }
    // The numbers come last, next to their buttons, and move aside for each other.
    var taken = [CGPoint]()
    for mark in marks {
      let rect = scaled(mark.rect)
      let r = 13 * unit
      let wide = rect.width > 130 * unit
      var spots = mark.area
        ? [CGPoint(x: rect.midX, y: rect.midY), CGPoint(x: rect.midX, y: rect.midY + 60 * unit)]
        : wide ? [CGPoint(x: rect.minX + r + 4, y: rect.midY)] : []
      if !mark.area {
        spots += [
          CGPoint(x: rect.midX, y: rect.maxY + r + 1), CGPoint(x: rect.midX, y: rect.minY - r - 1),
          CGPoint(x: rect.maxX + r + 1, y: rect.midY), CGPoint(x: rect.minX - r - 1, y: rect.midY),
          CGPoint(x: rect.maxX, y: rect.maxY),
        ]
      }
      let inside = CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)).insetBy(dx: r, dy: r)
      let spot = spots.first { s in inside.contains(s) && !taken.contains { hypot($0.x - s.x, $0.y - s.y) < 2 * r } }
        ?? CGPoint(x: min(max(rect.midX, inside.minX), inside.maxX), y: min(max(rect.midY, inside.minY), inside.maxY))
      taken.append(spot)
      tag(mark.tag, at: spot, mark.area ? teal : blue)
    }
    // The list on the right.
    let left = CGFloat(width) + 20 * unit
    write(title, 21 * unit, .bold, .white, at: CGPoint(x: left, y: 18 * unit))
    write(
      "Seen " + Vault.day(date) + ". Blurred on purpose.", 12.5 * unit, .regular, NSColor(white: 1, alpha: 0.6),
      at: CGPoint(x: left, y: 47 * unit))
    let rows = CGFloat(max(marks.count, 1))
    let row = min(31 * unit, (CGFloat(height) - 84 * unit) / rows)
    for (n, mark) in marks.enumerated() {
      let y = 88 * unit + CGFloat(n) * row
      tag(mark.tag, at: CGPoint(x: left + 11 * unit, y: y), mark.area ? teal : blue)
      write(mark.name, min(15 * unit, row * 0.6), .medium, .white, at: CGPoint(x: left + 32 * unit, y: y - min(9.5 * unit, row * 0.38)))
    }
    guard let done = page.makeImage() else { return nil }
    return NSBitmapImageRep(cgImage: done).representation(using: .jpeg, properties: [.compressionFactor: 0.82])
  }

  @MainActor static var trial: ((String, Reading) -> Void)?
  /// Look at a window and make the picture. `page` takes only the web page in it.
  @MainActor static func take(_ target: Target, page: Bool, title: String, bundle: String) async throws -> (Portrait, Reading) {
    let (window, frame) = try window(of: target)
    let browser = Sites.known.contains(target.bundle)
    var found = Reading()
    var crop = CGRect.null
    var marks = [Vault.Mark]()
    // An app that was just opened, or never read before, lists its buttons a moment later.
    for turn in 0..<3 {
      if turn > 0 { try await Task.sleep(for: .milliseconds(700)) }
      found = await Task.detached(priority: .utility) {
        target.wake()
        return read(window, frame, browser: browser, patience: target.web ? 4 : 0)
      }.value
      crop = page ? found.paper : frame
      marks = crop.isNull ? [] : Self.marks(found, in: crop, bundle: bundle, page: page)
      if marks.contains(where: { !$0.area }) { break }
    }
    guard !crop.isNull, crop.width > 300, crop.height > 200 else { throw Problem("I can’t read that page yet.") }
    trial?(target.name, found)
    guard marks.contains(where: { !$0.area }) else {
      throw Problem("I don’t see any buttons with plain names here.")
    }
    let image = try await shoot(target, frame)
    // Some apps stop drawing while they are out of sight, and then the picture is empty.
    guard !blank(image) else { throw Problem("I can only see " + target.name + " while its window is showing.") }
    // Buttons that moved in the meantime would end up sharp in the wrong place.
    guard window.bounds == frame else { throw Problem("The window moved. Try again.") }
    let again = await Task.detached(priority: .utility) { read(window, frame, browser: browser) }.value
    let still = Self.marks(again, in: crop, bundle: bundle, page: page)
    let steady = marks.filter { mark in
      still.contains { $0.name == mark.name && abs($0.rect.midX - mark.rect.midX) < 2 && abs($0.rect.midY - mark.rect.midY) < 2 }
    }
    guard steady.contains(where: { !$0.area }) else { throw Problem("The window is still changing. Try again.") }
    var labels = [String: String]()
    for mark in steady {
      let middle = CGPoint(x: crop.minX + mark.rect.midX, y: crop.minY + mark.rect.midY)
      labels[mark.tag] = found.controls.first {
        !ActionPolicy.fields.contains($0.role) && abs($0.rect.midX - middle.x) < 1 && abs($0.rect.midY - middle.y) < 1
      }?.label
    }
    guard
      let jpeg = await Task.detached(priority: .utility, operation: {
        draw(image, window: frame, crop: crop, title: title, marks: steady, labels: labels, found: found, date: Date())
      }).value
    else { throw Problem("Couldn’t draw the picture.") }
    return (Portrait(jpeg: jpeg, marks: steady, size: crop.size), found)
  }
}

@MainActor
extension Mind {
  private var pictures: URL { folder.appendingPathComponent("Pictures", isDirectory: true) }
  static func file(_ name: String) -> String {
    "Swoop sees " + name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-") + ".jpg"
  }
  /// How many days old the picture is, or nil when there is none.
  func age(ofPicture name: String) -> Double? {
    let url = pictures.appendingPathComponent(Self.file(name))
    let date = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    return date.map { -$0.timeIntervalSinceNow / 86400 }
  }
  /// The note for an app or a site. A new one starts with only its name.
  private func page(for name: String, bundle: String?) -> (path: String, text: String) {
    let note = bundle.flatMap { vault.note(bundle: $0) } ?? vault.notes.first { bundle == nil && $0.header["site"] == name }
    let path = (note.map { $0.folder.isEmpty ? "" : $0.folder + "/" } ?? (bundle == nil ? "Sites/" : "Apps/"))
      + (note?.name ?? name.replacingOccurrences(of: "/", with: "-")) + ".md"
    let kind = bundle.map { "app: " + name + "\nbundle: " + $0 } ?? "site: " + name
    return (path, text(of: path) ?? "---\n" + kind + "\ntags: [swoop, swoop-memory]\n---\n# " + name + "\n\n[[About Swoop]]\n")
  }
  func keep(_ portrait: Portrait, of name: String, bundle: String?) throws {
    let fm = FileManager.default
    try fm.createDirectory(at: pictures, withIntermediateDirectories: true)
    try portrait.jpeg.write(to: pictures.appendingPathComponent(Self.file(name)), options: .atomic)
    let (path, old) = page(for: name, bundle: bundle)
    write(path, Vault.picture(Self.file(name), window: portrait.size, marks: portrait.marks, in: old, at: Date()))
    let all = (try? fm.contentsOfDirectory(at: pictures, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
    write(
      "Pictures.md",
      Vault.gallery(
        all.compactMap { url in
          let file = url.lastPathComponent
          guard file.hasPrefix("Swoop sees "), file.hasSuffix(".jpg") else { return nil }
          let title = String(file.dropFirst(11).dropLast(4))
          let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
          return (file, vault.notes.first { Rules.normal($0.name) == Rules.normal(title) }?.name ?? title, Vault.day(date))
        }))
  }
  /// A button Claude found by looking, which the app itself doesn't name.
  func pin(_ name: String, at spot: CGPoint, window: CGRect, app: String, bundle: String) {
    // “Notifications bell” is the Notifications button.
    let kinds: Set<String> = ["button", "icon", "bell", "gear", "symbol"]
    let words = name.split(separator: " ").filter { !kinds.contains($0.lowercased()) }
    guard let name = Look.name(words.isEmpty ? name : words.joined(separator: " "), in: bundle) else { return }
    let (path, old) = page(for: app, bundle: bundle)
    let mark = Vault.Mark(
      tag: "", name: name,
      rect: CGRect(x: spot.x - window.minX - 8, y: spot.y - window.minY - 8, width: 16, height: 16), area: false)
    write(path, Vault.picture(nil, window: window.size, marks: [mark], in: old, at: Date()))
  }
}

@MainActor
extension Session {
  /// Keep pictures of the apps Swoop works in.
  var pictures: Bool {
    get { !preferences.bool(forKey: "neverPicture") }
    set { preferences.set(!newValue, forKey: "neverPicture") }
  }
  /// Checks and trials have their own settings and leave the memory alone.
  var ownsMemory: Bool {
    #if LAB
      return true
    #else
      return preferences === UserDefaults.standard
    #endif
  }
  /// “Learn this screen.”
  func study(_ current: Target?, id: UUID) async throws -> Proposal? {
    guard let current, current.eligible else { throw Problem("Open the app you want me to learn first.") }
    status = "Learning what " + current.name + " looks like…"
    let names = try await portray(current, sites: true)
    try check(id)
    answered = true
    result = "Learned what " + names.joined(separator: " and ") + " looks like. Say “show me what "
      + (names.last ?? current.name) + " looks like” to see it."
    return nil
  }
  /// Take and keep the pictures of a window: the app itself, and the site in it when it's a
  /// well-known one. Returns what was learned.
  func portray(_ target: Target, sites: Bool) async throws -> [String] {
    var names = [String]()
    let (portrait, found) = try await Portrait.take(target, page: false, title: target.name, bundle: target.bundle)
    try mind.keep(portrait, of: target.name, bundle: target.bundle)
    names.append(target.name)
    // Other pages could be anything, so only everyday sites get a note.
    if sites, Sites.known.contains(target.bundle), let title = found.page.flatMap(Sites.title),
      let (page, _) = try? await Portrait.take(target, page: true, title: title, bundle: target.bundle)
    {
      try mind.keep(page, of: title, bundle: nil)
      names.append(title)
    }
    return names
  }
  /// After a request, look at an app that has no picture yet or an old one. It runs by itself
  /// and never holds up the next request.
  func portrayLater() {
    guard pictures, looks, screen, access, !live, !share, ownsMemory, picturing == nil,
      let front = Target(NSWorkspace.shared.frontmostApplication), front.eligible, front.valid,
      mind.age(ofPicture: front.name).map({ $0 > 30 }) ?? true, !pictured.contains(front.bundle)
    else { return }
    picturing = Task {
      defer { picturing = nil }
      try? await Task.sleep(for: .seconds(2))
      guard !Task.isCancelled, !busy, front.valid else { return }
      pictured.insert(front.bundle)
      _ = try? await portray(front, sites: true)
    }
  }
}

/// `--learn-screens BUNDLE…`: pictures of windows that are already open, without bringing
/// anything forward. `--into FOLDER` first keeps them there instead of in the memory.
@MainActor
enum PortraitRun {
  static func start(_ bundles: [String]) async -> Int32 {
    var bundles = bundles
    var session = Session()
    var file = Worker.root.appendingPathComponent("learn-screens.txt")
    if let n = bundles.firstIndex(of: "--into"), n + 1 < bundles.count,
      let trial = UserDefaults(suiteName: "local.swoop.assistant.pictures")
    {
      let folder = URL(fileURLWithPath: bundles[n + 1], isDirectory: true)
      trial.set(folder.path, forKey: "memoryFolder")
      trial.set(folder.appendingPathComponent("Swoop Learned.md").path, forKey: "learningNote")
      session = Session(preferences: trial)
      trial.removePersistentDomain(forName: "local.swoop.assistant.pictures")
      file = folder.appendingPathComponent("report.txt")
      bundles.removeSubrange(n...(n + 1))
    }
    var report = [String]()
    if bundles.first == "--shape" {
      bundles.removeFirst()
      Portrait.trial = { name, found in
        report.append("\(name): \(found.controls.count) controls, \(found.nameless) unnamed, page \(found.page != nil) \(found.paper)")
        report += found.shape.map { "   " + $0 }
      }
    }
    for bundle in bundles {
      guard let app = Target(NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first) else {
        report.append(bundle + ": not open")
        continue
      }
      do {
        let names = try await session.portray(app, sites: true)
        report.append(app.name + ": " + names.joined(separator: ", "))
      } catch { report.append(app.name + ": " + error.localizedDescription) }
    }
    try? report.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
    print(report.joined(separator: "\n"))
    return 0
  }
}
