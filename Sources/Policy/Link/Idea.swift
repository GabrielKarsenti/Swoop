import Foundation

/// Something to ask for, shown before anything was asked. `symbol` is the picture beside it.
public struct Idea: Codable, Equatable, Sendable, Identifiable {
  public var symbol: String
  public var text: String
  public var id: String { text }
  public init(symbol: String, text: String) { (self.symbol, self.text) = (symbol, text) }
}
