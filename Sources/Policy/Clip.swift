import Foundation

/// Whether ⌘V in the bar means the picture or the words on the clipboard.
public enum Clip {
  private static let kinds: Set<String> = [
    "png", "jpg", "jpeg", "heic", "heif", "gif", "tif", "tiff", "webp", "bmp", "avif",
  ]
  public static func isPicture(file: String) -> Bool {
    kinds.contains((file as NSString).pathExtension.lowercased())
  }
  /// Browsers and Finder put the address or the file name beside the picture. Office apps put a
  /// picture beside real words, and then the words are what was copied.
  public static func prefersImage(over text: String?) -> Bool {
    let words = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    if words.isEmpty { return true }
    guard !words.contains(where: \.isNewline) else { return false }
    return words.range(of: #"^(https?|file|data|blob):\S+$"#, options: [.regularExpression, .caseInsensitive]) != nil
      || isPicture(file: words) && words.count < 300 && !words.contains("://")
  }
}
