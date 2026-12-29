import Foundation

extension Hearing {
  /// The careful model reads a sentence together with what came before it, since it needs that to understand
  /// it. This finds the new words in what it wrote: `earlier` was handed over already, and `quick` is what the
  /// quick model heard after that.
  public static func tail(of careful: String, after earlier: String, like quick: String) -> String {
    func words(_ text: String) -> [String] { text.split(whereSeparator: \.isWhitespace).map(String.init) }
    func plain(_ word: String) -> String { word.lowercased().filter { $0.isLetter || $0.isNumber } }
    let (all, old) = (words(careful), words(earlier))
    guard !old.isEmpty else { return careful }
    let (a, b) = ((old + words(quick)).map(plain), all.map(plain))
    guard a.count < 1500, b.count < 1500 else { return quick }
    // The cheapest way to turn one into the other. A changed word costs a little less than leaving one out and adding one.
    var cost = [[Double]](repeating: (0...b.count).map(Double.init), count: a.count + 1)
    for i in 0..<a.count {
      cost[i + 1][0] = Double(i + 1)
      for j in 0..<b.count {
        cost[i + 1][j + 1] = min(cost[i][j] + (a[i] == b[j] ? 0 : 1.2), cost[i][j + 1] + 1, cost[i + 1][j] + 1)
      }
    }
    var (i, j) = (a.count, b.count)
    while i > old.count {
      if j > 0, cost[i][j] == cost[i - 1][j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1.2) {
        (i, j) = (i - 1, j - 1)
      } else if cost[i][j] == cost[i - 1][j] + 1 {
        i -= 1
      } else {
        j -= 1
      }
    }
    return all[j...].joined(separator: " ")
  }
}
