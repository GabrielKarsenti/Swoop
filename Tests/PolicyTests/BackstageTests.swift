import Testing

@testable import Policy

@Test func backgroundRequests() throws {
  let pause = Backstage("Pause", in: "Spotify")
  func same(_ text: String, _ thing: String, _ app: String) throws {
    let steps = try Router.route(text, spoken: true)
    guard case .backstage(let wish)? = steps.first, steps.count == 1 else {
      Issue.record("Not a background request: \(text)")
      return
    }
    #expect(Rules.normal(wish.thing) == thing && Rules.normal(wish.app) == app, "\(text)")
  }
  #expect(Rules.normal(pause.thing) == "pause")
  try same("Press Pause in Spotify in the background", "pause", "spotify")
  try same("press pause on Spotify without switching", "pause", "spotify")
  try same("In the background, click Next in Calendar.", "next", "calendar")
  try same("In Spotify, press Pause in the background", "pause", "spotify")
  try same("in calculator press 5 in the background", "5", "calculator")
  try same("Pause Spotify in the background", "pause", "spotify")
  try same("toggle shuffle in Spotify without leaving this window", "toggle shuffle", "spotify")
}
@Test func backgroundIsOnlyForPresses() throws {
  // Dictated words and questions that happen to end this way stay what they are.
  for text in [
    "type it runs in the background", "write a prompt that says run the tests in the background",
    "ask what runs in the background", "what is running in the background", "open Spotify in the background",
    "Press Pause in Spotify", "press pause in the background", "click on Next in the background",
  ] {
    #expect(Backstage.parse(text) == nil || text.hasPrefix("type"), "\(text)")
    let steps = try Router.route(text)
    #expect(!steps.contains { if case .backstage = $0 { true } else { false } }, "\(text)")
  }
}
@Test func backgroundPicksOneExactButton() {
  let controls = [
    Control(1, "AXButton", "Shuffle"), Control(2, "AXButton", "Pause"), Control(3, "AXButton", "Delete"),
    Control(4, "AXButton", "Delete"), Control(5, "AXStaticText", "Next"), Control(6, "AXTextField", "Search"),
  ]
  #expect(Backstage("pause", in: "spotify").pick(from: controls) == 2)
  #expect(Backstage("toggle shuffle", in: "spotify").pick(from: controls) == 1)
  #expect(Backstage("the pause button", in: "spotify").pick(from: controls) == 2)
  for thing in ["delete", "next", "search", "paus", "pause everything"] {
    #expect(Backstage(thing, in: "spotify").pick(from: controls) == nil, "\(thing)")
  }
}
