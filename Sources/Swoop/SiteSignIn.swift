import AppKit
import Policy
import WebKit

/// The person's own sign-in for Instagram or TikTok, because a few posts aren't shown without one. They type it on the
/// site's own page in this window. Swoop fills nothing in and doesn't look at what they type. What stays is the site's
/// cookie, on this Mac, and only a post that wasn't shown without it is opened with it.
@MainActor
final class SiteSignIn: NSObject, NSWindowDelegate, WKNavigationDelegate, WKUIDelegate {
  static let places: [PostLink.Place] = [.instagram, .tiktok]
  private static var current: SiteSignIn?

  /// Where the cookie is. Nothing else in Swoop uses this. It is kept, because WebKit says there are no cookies when it
  /// is asked through one that is gone.
  static func store(_ place: PostLink.Place) -> WKWebsiteDataStore {
    if let known = stores[place] { return known }
    let store = WKWebsiteDataStore(forIdentifier: name(place))
    stores[place] = store
    return store
  }
  static var stores = [PostLink.Place: WKWebsiteDataStore]()
  static func name(_ place: PostLink.Place) -> UUID {
    let name = place == .tiktok ? "107E732F-096D-4230-8A0F-CBB285D286B7" : "D2731B7A-8321-433D-A2DB-BA984011F85F"
    // A test has its own, so it never sees the person's sign-in and never ends it.
    return UUID(uuidString: AppDelegate.isTrial ? "7E577E57" + name.dropFirst(8) : name)!
  }
  /// Both sites give their cookie this name, and only once everything they ask for is answered, also a code.
  private static let cookie = "sessionid"
  static func isIn(_ place: PostLink.Place) async -> Bool {
    await store(place).httpCookieStore.allCookies().contains { cookie in
      let site = cookie.domain.hasPrefix(".") ? String(cookie.domain.dropFirst()) : cookie.domain
      return cookie.name == Self.cookie && !cookie.value.isEmpty && (cookie.expiresDate ?? .distantFuture) > Date() && URL(string: "https://" + site).map(place.owns) == true
    }
  }
  /// Takes everything the site left here. In its own list of devices this Mac can still stand for a while.
  static func forget(_ place: PostLink.Place) async { await store(place).removeData(ofTypes: kinds, modifiedSince: .distantPast) }
  /// All but what is in memory. That goes with the page, and asking a closed one about it can take minutes.
  static let kinds = WKWebsiteDataStore.allWebsiteDataTypes().subtracting([WKWebsiteDataTypeMemoryCache])
  /// When Swoop starts: what is still there of a sign-in they gave up, or that Swoop had no time to forget.
  static func tidy(_ kept: Set<PostLink.Place>) {
    for place in places where !kept.contains(place) && stores[place] == nil {
      guard let folder = folder(place), FileManager.default.fileExists(atPath: folder.path) else { continue }
      Task { try? await WKWebsiteDataStore.remove(forIdentifier: name(place)) }
    }
  }
  /// Where WebKit keeps it.
  static func folder(_ place: PostLink.Place) -> URL? {
    guard let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first, let id = Bundle.main.bundleIdentifier else { return nil }
    return library.appendingPathComponent("WebKit/\(id)/WebsiteDataStore/" + name(place).uuidString.lowercased(), isDirectory: true)
  }
  /// Only what says that they are signed in. The site still knows this Mac, so it asks for less the next time.
  static func end(_ place: PostLink.Place) async {
    let cookies = store(place).httpCookieStore
    for cookie in await cookies.allCookies() where cookie.name == Self.cookie { await cookies.deleteCookie(cookie) }
  }
  /// Opens the window. `then` hears whether they are signed in, once it closes.
  static func ask(_ place: PostLink.Place, then: @escaping (Bool) -> Void) {
    if let current, current.place == place { return current.show() }
    current?.window.close()
    current = SiteSignIn(place, then)
    current?.show()
  }

  private let place: PostLink.Place
  private let then: (Bool) -> Void
  private let window: NSWindow
  private let view: WKWebView
  private let address = NSTextField(labelWithString: "")
  private var following: NSKeyValueObservation?
  private var timer: Timer?
  private var isIn = false, isLooking = false

  private init(_ place: PostLink.Place, _ then: @escaping (Bool) -> Void) {
    (self.place, self.then) = (place, then)
    let setup = WKWebViewConfiguration()
    setup.websiteDataStore = Self.store(place)
    setup.mediaTypesRequiringUserActionForPlayback = .all
    view = WKWebView(frame: .zero, configuration: setup)
    // TikTok shows only one way to sign in at a time in a low window.
    let height = min(880, (NSScreen.main?.visibleFrame.height ?? 780) - 40)
    window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: height), styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
    super.init()
    view.navigationDelegate = self
    view.uiDelegate = self
    window.title = "Sign In to " + place.title
    window.isReleasedWhenClosed = false
    window.delegate = self
    window.contentMinSize = NSSize(width: 420, height: 520)
    // They can see where they are, as in a browser.
    let lock = NSImageView(image: NSImage(systemSymbolName: "lock.fill", accessibilityDescription: "Secure") ?? NSImage())
    lock.contentTintColor = .secondaryLabelColor
    address.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
    address.lineBreakMode = .byTruncatingTail
    let head = NSStackView(views: [lock, address])
    head.edgeInsets = NSEdgeInsets(top: 9, left: 16, bottom: 9, right: 16)
    let about = NSTextField(
      wrappingLabelWithString: "You sign in on \(place.title)’s own page, and Swoop doesn’t look at what you type. The sign-in stays on this Mac. Swoop uses it only for posts you shared that \(place.title) doesn’t show without one.")
    about.textColor = .secondaryLabelColor
    about.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    about.setContentCompressionResistancePriority(.required, for: .vertical)
    // As many lines as it needs in the smallest window.
    about.preferredMaxLayoutWidth = 320
    let cancel = NSButton(title: "Cancel", target: self, action: #selector(leave))
    cancel.setContentCompressionResistancePriority(.required, for: .horizontal)
    let foot = NSStackView(views: [about])
    foot.addView(cancel, in: .trailing)
    foot.spacing = 16
    foot.edgeInsets = NSEdgeInsets(top: 12, left: 16, bottom: 14, right: 16)
    let all = NSStackView(views: [head, view, foot])
    all.orientation = .vertical
    all.spacing = 0
    all.alignment = .leading
    for part in [head, view, foot] { part.widthAnchor.constraint(equalTo: all.widthAnchor).isActive = true }
    window.contentView = all
    window.center()
    following = view.observe(\.url, options: [.initial, .new]) { [weak self] view, _ in
      MainActor.assumeIsolated { self?.address.stringValue = view.url?.host ?? place.title }
    }
    // While nothing of it shows, WebKit does its work only when the Mac has time left. On a busy Mac that can be never.
    view.loadHTMLString("<meta name='color-scheme' content='light dark'>", baseURL: nil)
    Task { [weak self] in
      // One that is over could pass for a new one.
      await Self.end(place)
      guard let self, Self.current === self, let page = URL(string: place == .tiktok ? "https://www.tiktok.com/login" : "https://www.instagram.com/accounts/login/") else { return }
      view.load(URLRequest(url: page))
      timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.look() } }
    }
  }
  private func show() {
    if window.isMiniaturized { window.deminiaturize(nil) }
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }
  private func look() {
    guard !isIn, !isLooking else { return }
    isLooking = true
    Task {
      defer { isLooking = false }
      guard await Self.isIn(place), !isIn, Self.current === self else { return }
      isIn = true
      // The page still finishes a thing or two.
      try? await Task.sleep(for: .seconds(2))
      window.close()
    }
  }
  @objc private func leave() { window.close() }
  func windowWillClose(_ notification: Notification) {
    timer?.invalidate()
    following = nil
    view.stopLoading()
    view.navigationDelegate = nil
    view.uiDelegate = nil
    if Self.current === self { Self.current = nil }
    guard !isIn else { return then(true) }
    // They may have closed it themself right after.
    let (place, then) = (place, then)
    Task { then(await Self.isIn(place)) }
  }

  // MARK: What the page may do

  /// Only pages with a secure address, and nothing is downloaded. A sign-in can lead over another site, such as Facebook.
  func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
    guard let url = action.request.url, !action.shouldPerformDownload else { return .cancel }
    return ["https", "about", "blob", "data"].contains(url.scheme ?? "") ? .allow : .cancel
  }
  func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy { response.canShowMIMEType ? .allow : .cancel }
  /// What would open in a window of its own opens here.
  func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
    if let url = action.request.url, url.scheme == "https" { webView.load(action.request) }
    return nil
  }
}
