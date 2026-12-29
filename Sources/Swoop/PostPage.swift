import AppKit
import Policy
import WebKit

/// Opens one shared post like a visitor who isn't signed in, plays it once without sound and hands over
/// what it shows. Nothing of the site is kept: no cookies, no history, no video. Only a post that isn't shown that way
/// is opened with the person's own sign-in, if they made one here.
@MainActor
final class PostPage: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
  struct Look: Decodable {
    let at: String
    var meta: [String: String]
    let videos: Int
    let pictures: Int
    let next: Bool
    /// TikTok’s player for this post is there, also when nobody wrote anything below it.
    let player: Bool
    let words: String
    var hasPost: Bool { videos + pictures > 0 && (player || !(meta["og:title"] ?? meta["og:description"] ?? meta["description"] ?? "").isEmpty) }
  }
  struct Picture: Sendable {
    let at: Double
    let jpg: Data
  }
  /// Longer videos are only read up to here.
  nonisolated static let limit = 600.0
  /// The pictures don't need the video at its own speed, and the sound isn't recorded from the speaker.
  static var speed = 2.0

  private let place: PostLink.Place
  private let view: WKWebView
  private let window: NSWindow
  private var status = 200
  private var failure: Error?
  private var spot = -1.0
  private var length: Double?
  private var onPicture: ((Picture) -> Void)?

  init(_ place: PostLink.Place, asMember: Bool = false) {
    self.place = place
    let setup = WKWebViewConfiguration()
    setup.websiteDataStore = asMember ? SiteSignIn.store(place) : .nonPersistent()
    // Pictures may move by themselves, sound may not.
    setup.mediaTypesRequiringUserActionForPlayback = .audio
    setup.allowsAirPlayForMediaPlayback = false
    setup.preferences.javaScriptCanOpenWindowsAutomatically = false
    setup.userContentController.addUserScript(WKUserScript(source: Self.quiet, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
    let size = NSSize(width: 1100, height: 900)
    view = WKWebView(frame: NSRect(origin: .zero, size: size), configuration: setup)
    // A site pauses its video when the window can't be seen. macOS counts a window as seen when only its
    // corner is on a screen, so that is all there is of this one, and clicks go through it.
    window = NSWindow(contentRect: Corner.place(size, on: NSScreen.screens.map(\.frame)), styleMask: [.borderless], backing: .buffered, defer: false)
    super.init()
    setup.userContentController.add(self, name: "swoop")
    view.navigationDelegate = self
    window.title = "Shared post"
    window.isReleasedWhenClosed = false
    window.alphaValue = 0.01
    window.level = .floating
    window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    window.ignoresMouseEvents = true
    window.isExcludedFromWindowsMenu = true
    window.sharingType = .none
    window.contentView = view
    window.orderFrontRegardless()
  }
  func close() {
    view.stopLoading()
    view.configuration.userContentController.removeAllScriptMessageHandlers()
    view.navigationDelegate = nil
    window.contentView = nil
    window.close()
  }

  // MARK: Steps

  /// Loads the post and waits until it is there. The address may have changed, for a short link.
  func open(_ url: URL) async throws -> (url: URL, look: Look) {
    view.load(URLRequest(url: url, timeoutInterval: 30))
    let start = ProcessInfo.processInfo.systemUptime
    var spent: Double { ProcessInfo.processInfo.systemUptime - start }
    var last: Look?, meta = [String: String](), name = "", found: Double?
    // While the Mac is very busy, a page can load for a minute.
    while spent < 40 || last?.hasPost != true && view.isLoading && spent < 100 {
      try await Task.sleep(for: .milliseconds(400))
      if let failure { throw failure }
      guard let words = try? await ask(Self.look, within: 10) as? String, var look = try? JSONDecoder().decode(Look.self, from: Data(words.utf8)), look.at.hasPrefix("http") else { continue }
      // TikTok takes what its page says about the post out again after some seconds, so this looks from the start.
      let at = URL(string: look.at)?.lastPathComponent ?? ""
      if at != name { (name, meta) = (at, [:]) }
      meta.merge(look.meta.filter { !$0.value.isEmpty }) { _, new in new }
      look.meta = meta
      // Some pages never stop loading.
      guard !view.isLoading || last != nil || spent > 10 else { continue }
      let isNew = last == nil
      last = look
      if look.hasPost, found == nil { found = spent }
      // TikTok can show the video before the words below it.
      let isSilent = place == .tiktok && PostText.tiktok(meta).isEmpty && spent - (found ?? spent) < 5
      if look.hasPost, !isNew, !isSilent { break }
      // A page without a post says so within a few seconds.
      if !look.hasPost, !view.isLoading, spent > 14 { break }
    }
    guard let last, let at = view.url else { throw Problem("The post didn’t load.") }
    if status == 429 { throw Trouble(kind: .warning) }
    if let kind = PostTrouble.on(at, words: last.words, hasPost: last.hasPost) { throw Trouble(kind: kind) }
    if status == 404 || !last.hasPost { throw status == 404 ? Trouble(kind: .gone) : Problem("The page didn’t show a post.") }
    // The invitation to sign up covers the post. Close it the way a person would.
    _ = try? await ask(Self.dismiss)
    try await Task.sleep(for: .seconds(1))
    return (view.url ?? at, last)
  }
  struct Trouble: Error { let kind: PostTrouble }

  struct Page: Decodable {
    let title, site, about, author, words: String
    var seconds: Double?
  }
  /// The address leads to a PDF, which isn't a page.
  struct IsPDF: Error { let url: URL }
  /// Loads a website and gives back what it says, without its menus.
  func read(_ url: URL) async throws -> (url: URL, page: Page) {
    view.load(URLRequest(url: url, timeoutInterval: 30))
    let start = ProcessInfo.processInfo.systemUptime
    var last: Page?
    while ProcessInfo.processInfo.systemUptime - start < 35 {
      try await Task.sleep(for: .milliseconds(700))
      if let failure { throw failure }
      let spent = ProcessInfo.processInfo.systemUptime - start
      guard !view.isLoading || spent > 12, let text = try? await ask(Self.text) as? String, let page = try? JSONDecoder().decode(Page.self, from: Data(text.utf8)) else { continue }
      let isStill = last?.words.count == page.words.count
      last = page
      // Many pages put their words in after loading.
      if isStill, page.words.count > 600 || spent > 9 { break }
    }
    guard let last, let at = view.url else { throw Problem("The page didn’t load.") }
    if [404, 410].contains(status) { throw Trouble(kind: .gone) }
    // LinkedIn says 999 to visitors it doesn't want.
    if [401, 403, 429, 999].contains(status), last.words.count < 1500 { throw Trouble(kind: .warning) }
    let kind = PostTrouble.on(at, words: last.words, hasPost: last.words.count > 600, shared: url)
    // It works again later, whatever its page says about that.
    if (500..<600).contains(status), last.words.count < 1500, kind != .warning { throw Problem("The website has a problem right now.") }
    if let kind { throw Trouble(kind: kind) }
    return (at, last)
  }
  /// What a YouTube video says about itself, and its transcript when it has one.
  func transcript(_ url: URL) async throws -> Page {
    view.load(URLRequest(url: url, timeoutInterval: 30))
    let start = ProcessInfo.processInfo.systemUptime
    var page: Page?
    while page == nil, ProcessInfo.processInfo.systemUptime - start < 30 {
      try await Task.sleep(for: .milliseconds(500))
      if let failure { throw failure }
      page = (try? await ask(Self.video) as? String).flatMap { try? JSONDecoder().decode(Page.self, from: Data($0.utf8)) }
    }
    if status == 429 { throw Trouble(kind: .warning) }
    guard let page else {
      let words = (try? await ask("return document.body.innerText.slice(0, 4000)") as? String) ?? ""
      throw PostTrouble.on(view.url ?? url, words: words, hasPost: false).map { Trouble(kind: $0) } ?? Problem("The video’s page didn’t load.")
    }
    let words = try? await ask(Self.spoken) as? String
    return Page(title: page.title, site: page.site, about: page.about, author: page.author, words: words ?? "", seconds: page.seconds)
  }

  /// Plays the video once and gives back its sound as the site delivered it. Pictures come as they show.
  func play(_ onPicture: @escaping (Picture) -> Void) async throws -> (sound: [Data], length: Double, isCut: Bool) {
    self.onPicture = onPicture
    defer { self.onPicture = nil }
    let state = try await ask(Self.play, ["speed": Self.speed, "limit": Self.limit]) as? String
    guard state != "no video" else { throw Problem("The video didn’t load.") }
    var last = -2.0, still = 0
    while length == nil {
      try await Task.sleep(for: .milliseconds(200))
      if let failure { throw failure }
      still = spot == last ? still + 1 : 0
      last = spot
      if still > 75 { throw Problem("The video stopped playing.") }
    }
    let pieces = (try await ask(Self.sound, within: 240) as? String).flatMap { try? JSONDecoder().decode([Piece].self, from: Data($0.utf8)) } ?? []
    // Each track in its own file, in the order it came.
    var order = [Int](), tracks = [Int: Data]()
    for piece in pieces {
      guard let data = Data(base64Encoded: piece.b) else { continue }
      if tracks[piece.id] == nil { order.append(piece.id) }
      tracks[piece.id, default: Data()].append(data)
    }
    let length = length ?? 0
    return (order.compactMap { tracks[$0] }, length, length > Self.limit + 1)
  }
  private struct Piece: Decodable {
    let id: Int
    let b: String
  }
  /// One picture after the other, the way a person swipes through them.
  func slides(_ onPicture: (Picture) -> Void) async throws {
    struct Slide: Decodable {
      let x, y, w, h: Double
      let next: Bool
    }
    let isAll = place == .tiktok
    for n in 0..<35 {
      guard let text = try await ask(isAll ? Self.alone : Self.slide, isAll ? ["n": n] : ["go": false]) as? String, let slide = try? JSONDecoder().decode(Slide.self, from: Data(text.utf8)) else {
        if n == 0 { throw Problem("The pictures didn’t load.") }
        return
      }
      let setup = WKSnapshotConfiguration()
      setup.rect = NSRect(x: slide.x, y: slide.y, width: slide.w, height: slide.h).intersection(view.bounds)
      setup.snapshotWidth = NSNumber(value: min(slide.w * 2, 1400) / 2)
      let image = try await view.takeSnapshot(configuration: setup)
      if let tiff = image.tiffRepresentation, let jpg = NSBitmapImageRep(data: tiff)?.representation(using: .jpeg, properties: [.compressionFactor: 0.9]) {
        onPicture(Picture(at: Double(n), jpg: jpg))
      }
      guard slide.next else { return }
      if isAll { continue }
      _ = try await ask(Self.slide, ["go": true])
      try await Task.sleep(for: .milliseconds(1500))
    }
  }
  /// A page that hangs never answers, and what was shared after it can't wait for that.
  private func ask(_ script: String, _ values: [String: Any] = [:], within seconds: Double = 60) async throws -> Any? {
    try await withCheckedThrowingContinuation { (answer: CheckedContinuation<Any?, Error>) in
      var isOver = false
      func end(_ result: Result<Any?, Error>) {
        guard !isOver else { return }
        isOver = true
        answer.resume(with: result)
      }
      view.callAsyncJavaScript(script, arguments: values, in: nil, in: .page) { result in end(result.map { $0 is NSNull ? nil : $0 }) }
      DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { end(.failure(Problem("The page stopped answering."))) }
    }
  }

  // MARK: What the page may do

  func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
    guard message.frameInfo.isMainFrame, let body = message.body as? [String: Any] else { return }
    if let at = body["at"] as? Double {
      spot = at
      if let jpg = body["jpg"] as? String, jpg.count < 8_000_000, let data = Data(base64Encoded: jpg) { onPicture?(Picture(at: at, jpg: data)) }
    } else if let seconds = body["done"] as? Double {
      length = seconds
    }
  }
  /// The page can't leave the site, open an app, open a window or download anything.
  func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
    guard let url = action.request.url, let frame = action.targetFrame, !action.shouldPerformDownload else { return .cancel }
    if frame.isMainFrame { return place.owns(url) ? .allow : .cancel }
    return ["https", "about", "blob", "data"].contains(url.scheme ?? "") ? .allow : .cancel
  }
  func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
    if response.isForMainFrame, let http = response.response as? HTTPURLResponse { status = http.statusCode }
    if response.isForMainFrame, response.response.mimeType == "application/pdf", let url = response.response.url {
      failure = IsPDF(url: url)
      return .cancel
    }
    return response.canShowMIMEType ? .allow : .cancel
  }
  func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { failed(error) }
  func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed(error) }
  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { failure = Problem("The page stopped working.") }
  private func failed(_ error: Error) {
    let error = error as NSError
    // Stopped by the rules above, or by the page going on to the next address.
    if error.code == NSURLErrorCancelled || error.domain == "WebKitErrorDomain" && error.code == 102 { return }
    failure = Problem(error.code == NSURLErrorNotConnectedToInternet ? "This Mac has no internet." : "The post didn’t load.")
  }

  // MARK: Scripts

  /// Before anything loads: every player is muted and stays muted, and the pieces of sound the site
  /// gives its player are copied, each with the video it belongs to.
  private static let quiet = """
    (() => {
      const media = HTMLMediaElement.prototype, muted = Object.getOwnPropertyDescriptor(media, 'muted'), start = media.play;
      Object.defineProperty(media, 'muted', {configurable: true, get() { return muted.get.call(this); }, set() { muted.set.call(this, true); }});
      media.play = function () { muted.set.call(this, true); return start.call(this); };
      for (const kind of ['loadstart', 'loadedmetadata', 'play', 'playing', 'volumechange']) document.addEventListener(kind, e => { if (e.target instanceof HTMLMediaElement && !muted.get.call(e.target)) muted.set.call(e.target, true); }, true);
      const link = URL.createObjectURL;
      URL.createObjectURL = function (what) { const url = link.call(this, what); try { what.swoopURL = url; } catch (e) {} return url; };
      const heard = []; let count = 0, size = 0;
      Object.defineProperty(window, 'swoopHeard', {value: heard});
      window.swoopText = b => { const u = b.buffer ? new Uint8Array(b.buffer, b.byteOffset, b.byteLength) : new Uint8Array(b); let s = ''; for (let i = 0; i < u.length; i += 8192) s += String.fromCharCode(...u.subarray(i, i + 8192)); return btoa(s); };
      for (const Kind of [window.MediaSource, window.ManagedMediaSource]) {
        if (!Kind || Kind.prototype.swoop) continue; Kind.prototype.swoop = true;
        const add = Kind.prototype.addSourceBuffer;
        Kind.prototype.addSourceBuffer = function (kind) {
          const buffer = add.call(this, kind), source = this;
          if (/^audio|mp4a/.test(kind)) {
            const id = count++, put = buffer.appendBuffer;
            buffer.appendBuffer = function (b) {
              try { if (size < 3e8) { const u = b.buffer ? new Uint8Array(b.buffer, b.byteOffset, b.byteLength) : new Uint8Array(b); size += u.length; heard.push({id, b: u.slice(), url: () => source.swoopURL || ''}); } } catch (e) {}
              return put.call(this, b);
            };
          }
          return buffer;
        };
      }
    })();
    """
  private static let look = """
    const meta = {}; for (const m of document.querySelectorAll('meta[property^="og:"],meta[name="description"]')) meta[m.getAttribute('property') || m.name] = m.content || '';
    const below = document.querySelector('[data-e2e$="video-desc"]'), said = [];
    if (below) { const all = document.createTreeWalker(below, 4); while (all.nextNode()) said.push(all.currentNode.data); meta.caption = said.join(' ').replace(/\\s+/g, ' ').trim(); }
    const big = i => i.clientWidth > 200 && i.clientHeight > 200;
    const next = [...document.querySelectorAll('button,[role=button]')].some(b => b.getBoundingClientRect().width > 0 && (b.getAttribute('aria-label') || b.querySelector('svg')?.getAttribute('aria-label') || '') === 'Next');
    const player = /\\/(video|photo)\\/\\d{10,}/.test(location.pathname) && !!document.querySelector('[data-e2e="feed-video"],[data-e2e="browse-video"],[data-e2e="detail-video"]');
    return JSON.stringify({at: location.href, meta, next, player, videos: [...document.querySelectorAll('video')].filter(v => big(v) && v.readyState > 0).length,
      pictures: [...document.querySelectorAll('img')].filter(i => i.naturalWidth > 300 && big(i)).length, words: document.body.innerText.slice(0, 4000)});
    """
  /// The page is thrown away afterwards, so its menus can be hidden for good.
  private static let text = """
    const meta = n => document.querySelector(`meta[property="${n}"],meta[name="${n}"]`)?.content?.trim() || '';
    for (const e of document.querySelectorAll('nav,aside,footer,[role=navigation],[role=complementary],[role=contentinfo],[role=dialog],[aria-modal=true],[class*="cookie" i],[id*="cookie" i],[class*="consent" i],[id*="consent" i]')) if (!e.contains(document.querySelector('article,main'))) e.style.setProperty('display', 'none', 'important');
    const size = e => e?.innerText?.trim().length || 0;
    const best = [...document.querySelectorAll('article,main,[role=main]')].slice(0, 60).sort((a, b) => size(b) - size(a))[0];
    return JSON.stringify({title: meta('og:title') || document.title, site: meta('og:site_name'), about: meta('og:description') || meta('description'), author: meta('author').slice(0, 80),
      words: ((size(best) > 400 ? best : document.body)?.innerText || '').replace(/[ \\t]+/g, ' ').replace(/\\n\\s*\\n+/g, '\\n').slice(0, 60000)});
    """
  private static let video = """
    for (const v of document.querySelectorAll('video')) v.pause();
    const facts = window.ytInitialPlayerResponse?.videoDetails;
    if (!facts?.title) return null;
    return JSON.stringify({title: facts.title, site: 'YouTube', about: facts.shortDescription || '', author: facts.author || '', words: '', seconds: Number(facts.lengthSeconds) || null});
    """
  /// Opens “Show transcript” the way a person would.
  private static let spoken = """
    const wait = ms => new Promise(r => setTimeout(r, ms));
    // The words of a line, without its time. YouTube renames its classes now and then.
    const words = e => (e.querySelector('.segment-text') || e.querySelector('yt-formatted-string') || e.querySelector('[role=text]') || e.querySelector('span') || e).textContent.trim();
    const lines = () => [...document.querySelectorAll('ytd-transcript-segment-renderer, transcript-segment-view-model')].map(words).filter(Boolean);
    for (let n = 0; n < 30; n++) {
      for (const v of document.querySelectorAll('video')) v.pause();
      const found = lines(); if (found.length) { await wait(500); return lines().join(' ').slice(0, 60000); }
      const show = document.querySelector('ytd-video-description-transcript-section-renderer button');
      if (show) { if (n % 8 === 0 || !window.swoopShown) { window.swoopShown = true; show.click(); } } else document.querySelector('#description #expand, ytd-text-inline-expander #expand')?.click();
      await wait(400);
    }
    return '';
    """
  private static let dismiss = """
    const x = [...document.querySelectorAll('[role=dialog] [role=button], [role=dialog] button, svg[aria-label=Close]')].find(b => /^(Close|Skip|Not now)$/i.test((b.getAttribute('aria-label') || b.querySelector('svg')?.getAttribute('aria-label') || b.textContent).trim()));
    (x?.closest('[role=button],button') || x)?.click(); return !!x;
    """
  private static let play = """
    const video = [...document.querySelectorAll('video')].sort((a, b) => b.clientWidth * b.clientHeight - a.clientWidth * a.clientHeight)[0];
    if (!video) return 'no video';
    const send = m => window.webkit.messageHandlers.swoop.postMessage(m);
    window.swoopVideo = video; video.pause(); video.loop = false; if (video.currentTime > 0.2) video.currentTime = 0;
    // A picture whenever the scene changes, and at least every 5 seconds.
    const small = document.createElement('canvas'), large = document.createElement('canvas'); small.width = 24; small.height = 32;
    let going = true, last = null, lastAt = -9, before = 0, ticks = 0, shots = 0;
    const end = () => { if (!going) return; going = false; clearInterval(watch); const all = video.duration; video.pause(); send({done: Number.isFinite(all) ? all : video.currentTime}); };
    const watch = setInterval(() => {
      const at = video.currentTime;
      if (!video.muted) video.muted = true;
      if (video.playbackRate !== speed) video.playbackRate = speed;
      // The invitation to sign in stops it. Nobody asked for that one.
      if (video.paused && !video.ended && ticks % 8 === 7) video.play().catch(() => {});
      if (video.videoWidth && shots < 240) {
        const g = small.getContext('2d', {willReadFrequently: true}); g.drawImage(video, 0, 0, 24, 32);
        const now = g.getImageData(0, 0, 24, 32).data;
        let change = 0; if (last) for (let i = 0; i < now.length; i += 4) change += Math.abs(now[i] - last[i]) + Math.abs(now[i + 1] - last[i + 1]) + Math.abs(now[i + 2] - last[i + 2]);
        change /= 24 * 32 * 3;
        if (!last || (change > 14 && at - lastAt > 0.7) || at - lastAt > 5) {
          const scale = Math.min(1, 1600 / Math.max(video.videoWidth, video.videoHeight));
          large.width = video.videoWidth * scale; large.height = video.videoHeight * scale; large.getContext('2d').drawImage(video, 0, 0, large.width, large.height);
          send({at, jpg: large.toDataURL('image/jpeg', 0.85).split(',')[1]}); last = now; lastAt = at; shots++;
        }
      }
      if (++ticks % 8 === 0) send({at});
      if (video.ended || at < before - 1 || at > limit || (at === before && at > video.duration - 0.4)) return end();
      before = at;
    }, 250 / speed);
    video.onended = end; video.muted = true; video.playbackRate = speed;
    return await Promise.race([video.play().then(() => 'playing', e => e.name), new Promise(r => setTimeout(() => r('waits'), 4000))]);
    """
  /// The sound of the video that played. A page can load the next one too.
  private static let sound = """
    const video = window.swoopVideo, all = window.swoopHeard, mine = all.filter(p => p.url() && p.url() === video.currentSrc);
    const kept = mine.length ? mine : video.currentSrc.startsWith('blob:') ? all : [];
    if (kept.length) return JSON.stringify(kept.map(p => ({id: p.id, b: window.swoopText(p.b)})));
    // A plain file instead of pieces.
    try { const file = await (await fetch(video.currentSrc)).arrayBuffer(); return file.byteLength < 1.5e8 ? JSON.stringify([{id: 0, b: window.swoopText(file)}]) : '[]'; } catch (e) { return '[]'; }
    """
  /// Where the post's picture is, and whether there is another.
  private static let slide = """
    const name = b => b.getAttribute('aria-label') || b.querySelector('svg')?.getAttribute('aria-label') || '';
    const shown = b => b.getBoundingClientRect().width > 0;
    const buttons = [...document.querySelectorAll('button,[role=button]')].filter(shown);
    const next = buttons.find(b => name(b) === 'Next'), back = buttons.find(b => /^(Go back|Previous)$/.test(name(b)));
    let box = next || back;
    while (box && (box.clientWidth < 300 || box.clientHeight < 300)) box = box.parentElement;
    box ||= [...document.querySelectorAll('main img, main video, article img, img')].filter(e => shown(e) && !e.closest('[role=dialog]')).sort((a, b) => b.clientWidth * b.clientHeight - a.clientWidth * a.clientHeight)[0];
    if (!box) return null;
    const r = box.getBoundingClientRect();
    if (go && next) next.click();
    return JSON.stringify({x: r.left, y: r.top, w: r.width, h: r.height, next: !!next});
    """
  /// TikTok has all pictures of a post in its page from the start, and puts its sign-in box over them after some
  /// seconds. This shows one of them alone, above everything.
  private static let alone = """
    document.querySelector('#swoop')?.remove();
    const from = i => i.currentSrc || i.src, first = document.querySelector('.swiper-slide');
    let all = first ? [...new Set([...first.parentElement.children].filter(s => !s.classList.contains('swiper-slide-duplicate')).flatMap(s => [...s.querySelectorAll('img')]).map(from))].filter(Boolean) : [];
    if (!all.length) all = [...document.querySelectorAll('img')].filter(i => i.naturalWidth > 300 && i.clientWidth > 200 && i.clientHeight > 200 && !i.closest('[role=dialog]')).sort((a, b) => b.clientWidth * b.clientHeight - a.clientWidth * a.clientHeight).slice(0, 1).map(from);
    if (n >= all.length) return null;
    const box = document.createElement('div'), img = new Image();
    box.id = 'swoop'; box.style.cssText = 'position:fixed;inset:0;z-index:2147483647;background:#fff;display:flex;align-items:center;justify-content:center';
    img.style.cssText = 'max-width:100%;height:100%;object-fit:contain'; img.src = all[n]; box.append(img); document.documentElement.append(box);
    await Promise.race([img.decode().catch(() => {}), new Promise(r => setTimeout(r, 8000))]);
    const r = img.getBoundingClientRect();
    return JSON.stringify({x: r.left, y: r.top, w: r.width, h: r.height, next: n + 1 < all.length});
    """
}
