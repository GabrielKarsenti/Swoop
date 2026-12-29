import AVFoundation
import AppKit
import CryptoKit
import PDFKit
import Policy
import UniformTypeIdentifiers

/// Reads what isn't a post: a repository, a PDF, or a file from the phone. Nothing is opened or run.
enum SharedReader {
  struct Found {
    var text: PostText
    /// For the model, which can look at one picture.
    var picture: Data?
  }

  // MARK: GitHub

  private struct Repo: Decodable {
    struct License: Decodable { let spdx_id: String? }
    let full_name: String
    let description, language, pushed_at, homepage: String?
    let stargazers_count: Int
    let license: License?
    let archived: Bool?
    let topics: [String]?
  }
  private struct Readme: Decodable { let content: String }
  /// What GitHub says about a repository, and its own description. Swoop never downloads its code.
  static func repository(_ about: Data, readme: Data?) throws -> PostText {
    let repo = try JSONDecoder().decode(Repo.self, from: about)
    let words = readme.flatMap { try? JSONDecoder().decode(Readme.self, from: $0) }.flatMap { Data(base64Encoded: $0.content, options: .ignoreUnknownCharacters) }
    var facts = [repo.stargazers_count.formatted() + (repo.stargazers_count == 1 ? " star" : " stars")]
    if let name = repo.license?.spdx_id, name != "NOASSERTION" { facts.append(name + " license") } else { facts.append("no clear license") }
    if let language = repo.language { facts.append("mostly " + language) }
    if let day = repo.pushed_at.flatMap({ try? Date($0, strategy: .iso8601) }) { facts.append("last change " + day.formatted(.dateTime.month(.abbreviated).day().year())) }
    if repo.archived == true { facts.append("archived, so nobody works on it anymore") }
    let topics = (repo.topics ?? []).prefix(12).joined(separator: ", ")
    return PostText(
      title: repo.full_name, about: [repo.description ?? "", topics.isEmpty ? "" : "Topics: " + topics].filter { !$0.isEmpty }.joined(separator: "\n"),
      page: plain(readme: String(decoding: words ?? Data(), as: UTF8.self)), facts: facts)
  }
  /// Without badges, pictures and the addresses behind links.
  private static func plain(readme text: String) -> String {
    let swaps = [
      ("(?s)<!--.*?-->", " "), ("(?s)<(style|script|svg)\\b.*?</\\1>", " "), ("<[^>\\n]{1,2000}>", " "), ("!\\[[^\\]]*\\]\\([^)]*\\)", " "), ("\\[([^\\]]*)\\]\\([^)]*\\)", "$1"),
      ("[ \\t]+", " "), ("\\n\\s*\\n\\s*(\\n\\s*)+", "\n\n"),
    ]
    return swaps.reduce(text) { $0.replacingOccurrences(of: $1.0, with: $1.1, options: .regularExpression) }.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  // MARK: Files

  static func mark(_ file: URL) throws -> String {
    let handle = try FileHandle(forReadingFrom: file)
    defer { try? handle.close() }
    var hash = SHA256()
    while let part = try handle.read(upToCount: 4_000_000), !part.isEmpty { hash.update(data: part) }
    return hash.finalize().prefix(10).map { String(format: "%02x", $0) }.joined()
  }
  static func mark(_ text: String) -> String { SHA256.hash(data: Data(text.utf8)).prefix(10).map { String(format: "%02x", $0) }.joined() }

  static func pdf(_ file: PDFDocument?, title: String) async throws -> Found {
    guard let file, !file.isLocked, file.pageCount > 0 else { throw Problem("This PDF is locked or damaged.") }
    var words = ""
    for n in 0..<min(file.pageCount, 60) where words.count < 60_000 { words += (file.page(at: n)?.string ?? "") + "\n" }
    let name = (file.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String).flatMap { $0.count > 3 ? $0 : nil } ?? title
    let facts = [file.pageCount == 1 ? "1 page" : "\(file.pageCount) pages"]
    if words.count > 40 * min(file.pageCount, 60) {
      var text = PostText(title: name, page: words, facts: facts)
      if file.pageCount > 60 { text.isCut = true }
      return Found(text: text)
    }
    // A scan. Read its pictures.
    let eyes = PostReader.Eyes()
    for n in 0..<min(file.pageCount, 10) {
      guard let page = file.page(at: n) else { continue }
      let size = page.bounds(for: .cropBox).size, scale = 1800 / max(size.width, size.height, 1)
      guard let jpg = jpeg(page.thumbnail(of: NSSize(width: size.width * scale, height: size.height * scale), for: .cropBox)) else { continue }
      await eyes.read(.init(at: Double(n), jpg: jpg), isVideo: false)
    }
    var text = PostText(title: name, page: words, facts: facts)
    text.screen = await eyes.screen.large
    text.isCut = file.pageCount > 10
    return Found(text: text)
  }

  static func file(_ url: URL, hear: ([Float]) async throws -> String) async throws -> Found {
    let type = UTType(filenameExtension: url.pathExtension) ?? .data
    if type.conforms(to: .pdf) { return try await pdf(PDFDocument(url: url), title: "") }
    if type.conforms(to: .image) {
      guard let image = NSImage(contentsOf: url), let jpg = jpeg(image) else { throw Problem("This picture can’t be opened.") }
      let eyes = PostReader.Eyes()
      await eyes.read(.init(at: 0, jpg: jpg), isVideo: false)
      var text = PostText(title: "", page: "")
      text.screen = await eyes.screen.large
      return Found(text: text, picture: png(image, longest: 1280))
    }
    if type.conforms(to: .audiovisualContent) { return try await recording(url, hear: hear) }
    let kinds: [(UTType, NSAttributedString.DocumentType)] = [(.rtf, .rtf), (UTType("org.openxmlformats.wordprocessingml.document") ?? .data, .officeOpenXML), (UTType("com.microsoft.word.doc") ?? .data, .docFormat)]
    if let kind = kinds.first(where: { $0.0 != .data && type.conforms(to: $0.0) })?.1, let words = try? NSAttributedString(url: url, options: [.documentType: kind], documentAttributes: nil).string {
      return Found(text: PostText(title: "", page: words))
    }
    if type.conforms(to: .text), let data = try? Data(contentsOf: url), data.count < 5_000_000, let words = words(in: data) { return Found(text: PostText(title: "", page: words)) }
    throw Unread(why: "Swoop can’t read this kind of file. The original is in Documents, in Saved from Phone.")
  }
  /// The text of a file, however it is written down. Older ones say that with their first signs.
  private static func words(in data: Data) -> String? {
    if let text = String(data: data, encoding: .utf8) { return text }
    var text: NSString?
    guard NSString.stringEncoding(for: data, encodingOptions: [.allowLossyKey: false], convertedString: &text, usedLossyConversion: nil) != 0 else { return nil }
    return text as String?
  }
  /// The picture for the model again, for a file that was read before.
  static func picture(of url: URL) async -> Data? {
    let type = UTType(filenameExtension: url.pathExtension) ?? .data
    if type.conforms(to: .image) { return NSImage(contentsOf: url).flatMap { png($0, longest: 1280) } }
    guard type.conforms(to: .movie), let frame = try? await camera(AVURLAsset(url: url)).image(at: CMTime(seconds: 0.2, preferredTimescale: 600)).image else { return nil }
    return png(NSImage(cgImage: frame, size: .zero), longest: 1280)
  }
  private static func camera(_ asset: AVURLAsset) -> AVAssetImageGenerator {
    let camera = AVAssetImageGenerator(asset: asset)
    camera.appliesPreferredTrackTransform = true
    camera.maximumSize = CGSize(width: 1600, height: 1600)
    return camera
  }
  /// Trying again wouldn't help.
  struct Unread: Error { let why: String }

  /// A video or a voice memo: what it shows and what is said.
  private static func recording(_ url: URL, hear: ([Float]) async throws -> String) async throws -> Found {
    let asset = AVURLAsset(url: url)
    let length = try await asset.load(.duration).seconds
    guard length.isFinite, length > 0 else { throw Unread(why: "This recording can’t be played.") }
    var text = PostText(title: "", page: "", facts: [Duration.seconds(length).formatted(.time(pattern: length < 3600 ? .minuteSecond : .hourMinuteSecond))])
    text.isCut = length > PostPage.limit
    var first: Data?
    if try await !asset.loadTracks(withMediaType: .video).isEmpty {
      let camera = camera(asset), eyes = PostReader.Eyes(), step = max(2, min(length, PostPage.limit) / 100)
      for at in stride(from: 0.2, to: min(length, PostPage.limit), by: step) {
        guard let frame = try? await camera.image(at: CMTime(seconds: at, preferredTimescale: 600)).image else { continue }
        let image = NSImage(cgImage: frame, size: .zero)
        guard let jpg = jpeg(image) else { continue }
        if first == nil { first = png(image, longest: 1280) }
        await eyes.read(.init(at: at, jpg: jpg), isVideo: true)
      }
      (text.screen, text.small) = await eyes.screen
    }
    let samples = try await PostReader.samples(in: url, upTo: PostPage.limit)
    if !samples.isEmpty { text.speech = try await hear(samples) }
    return Found(text: text, picture: first)
  }
  private static func jpeg(_ image: NSImage) -> Data? {
    image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))?.representation(using: .jpeg, properties: [.compressionFactor: 0.9])
  }
  private static func png(_ image: NSImage, longest: CGFloat) -> Data? {
    guard let whole = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
    let scale = min(1, longest / CGFloat(max(whole.width, whole.height)))
    let (w, h) = (Int(CGFloat(whole.width) * scale), Int(CGFloat(whole.height) * scale))
    guard w > 0, h > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
      let page = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { return nil }
    page.interpolationQuality = .high
    page.draw(whole, in: CGRect(x: 0, y: 0, width: w, height: h))
    return page.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
  }
}
