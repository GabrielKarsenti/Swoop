import Foundation
import Testing

@testable import Policy

private func mouse(_ line: String) -> MouseStep? {
  guard case .mouse(let step)? = Move.parse(line) else { return nil }
  return step
}

@Test func dragsAreRead() {
  #expect(mouse("drag 4 Budget to 9 Archive") == MouseStep(.drag, [.item(4, "Budget"), .item(9, "Archive")]))
  #expect(mouse("drag 4 to 9") == MouseStep(.drag, [.item(4, nil), .item(9, nil)]))
  // “to” inside a name is part of it.
  #expect(mouse("drag 4 Letter to Sam onto 9 Mail to send") == MouseStep(.drag, [.item(4, "Letter to Sam"), .item(9, "Mail to send")]))
  #expect(mouse("drag point 100 200 a file to point 800 900 the folder") == MouseStep(.drag, [.spot(100, 200, "a file"), .spot(800, 900, "the folder")]))
  #expect(mouse("drag 12 Report to display 2 300 400 Desktop") == MouseStep(.drag, [.item(12, "Report"), .display(2, 300, 400, "Desktop")]))
  #expect(mouse("drag 3 A to 5 B to 7 C")?.places.count == 3)
  #expect(mouse("drag 1s 4 Budget to 9 Archive") == MouseStep(.drag, [.item(4, "Budget"), .item(9, "Archive")], seconds: 1))
  #expect(mouse("drag 6 Volume to 40%") == MouseStep(.drag, [.item(6, "Volume"), .share(40)]))
  #expect(mouse("option+drag 4 Budget to 9 Archive")?.keys == [.option])
  #expect(mouse("Drag and drop 4 Budget to 9 Archive")?.kind == .drag)
  for bad in ["drag 4 Budget", "drag", "drag 40% to 4 Volume", "drag Budget to Archive", "drag 4 a to point 2000 1 b", "drag 6 Volume to 140%"] {
    #expect(Move.parse(bad) == nil, "\(bad)")
  }
}

@Test func otherButtonsAreRead() {
  #expect(mouse("rightclick 4 Budget") == MouseStep(.right, [.item(4, "Budget")]))
  #expect(mouse("right click 4 Budget") == mouse("right-click 4: Budget"))
  #expect(mouse("doubleclick point 500 400 the word") == MouseStep(.double, [.spot(500, 400, "the word")]))
  #expect(mouse("triple click 8")?.kind == .triple && mouse("middleclick 8 Link")?.kind == .middle)
  #expect(mouse("hold 4 Record") == MouseStep(.hold, [.item(4, "Record")]))
  #expect(mouse("hold 3s 4 Record")?.seconds == 3 && mouse("press and hold 3 seconds 4 Record")?.seconds == 3)
  #expect(mouse("hold 99s 4 Record")?.seconds == MouseStep.longest)
  #expect(mouse("hover 4 Budget")?.kind == .hover && mouse("hover over 4 Budget") == mouse("hover 4 Budget"))
  #expect(mouse("cmd+click 4 Budget") == MouseStep(.click, [.item(4, "Budget")], keys: [.command]))
  #expect(mouse("cmd+shift+click 4 Budget")?.keys == [.command, .shift])
  // Pixels aren't places. It is told so, instead of dropping something in the wrong window.
  #expect(mouse("drag display 1 1137 470 invoice.txt to display 1 487 484 Archive") == nil)
  #expect(MouseStep.isOffScale("drag display 1 1137 470 invoice.txt to display 1 487 484 Archive"))
  #expect(MouseStep.isOffScale("rightclick point 300 1200 Photos"))
  #expect(!MouseStep.isOffScale("drag 12 Report to display 2 300 400 Desktop"))
  #expect(!MouseStep.isOffScale("fly to point"))
  #expect(mouse("click display 1 300 400 Dock icon") == MouseStep(.click, [.display(1, 300, 400, "Dock icon")]))
  // A plain click stays what it was, and a spot that acts needs a name.
  #expect(Move.parse("press 12") == .press(12) && Move.parse("click 12 Budget") == .press(12, "Budget"))
  #expect(Move.parse("point 500 930 Prompt box") == .point(500, 930, "Prompt box"))
  #expect(mouse("doubleclick point 500 400") == nil && mouse("rightclick point 500 400") != nil)
  // Keys are still keys.
  #expect(Move.parse("key cmd+c") == .key(Key("cmd+c")!))
}

@Test func theWheelIsRead() {
  #expect(Move.parse("scroll down 3") == .scroll(0, -3) && Move.parse("scroll up") == .scroll(0, 1))
  #expect(mouse("scroll right 2") == MouseStep(.wheel(-2, 0), []))
  #expect(mouse("scroll down 2 at 14 Sidebar") == MouseStep(.wheel(0, -2), [.item(14, "Sidebar")]))
  #expect(mouse("scroll left over point 100 300 the table") == MouseStep(.wheel(1, 0), [.spot(100, 300, "the table")]))
  #expect(mouse("cmd+scroll up 2 at point 500 500 map") == MouseStep(.wheel(0, 2), [.spot(500, 500, "map")], keys: [.command]))
  let plan = Plan(#"{"do":["scroll down at 3 Orders"],"say":"","more":false}"#)!
  #expect(plan.readsOn(for: "what is in the table") && !plan.readsOn(for: "scroll the table down"))
}

@Test func mouseStepsAreWeighed() {
  func decide(_ kind: MouseStep.Kind, _ names: [String]) -> ActionPolicy.Decision {
    ActionPolicy.decide(.mouse(kind, names), bundle: "com.apple.finder", controls: [], app: nil, explicit: true, quick: true)
  }
  for access: Access in [.full, []] {
    Access.$trial.withValue(access) {
      #expect(decide(.drag, ["Archive"]) == .review && decide(.right, []) == .review && decide(.hover, []) == .review)
      // Dropping in the Trash deletes, and a double click on Send sends.
      #expect(decide(.drag, ["Trash"]) == .confirm && decide(.double, ["Send"]) == .confirm && decide(.hold, ["Delete"]) == .confirm)
    }
  }
  Access.$trial.withValue([]) {
    #expect(ActionPolicy.decide(.mouse(.drag, ["Archive"]), bundle: "com.apple.keychainaccess", controls: [], app: nil, explicit: true, quick: true) == .blocked)
  }
  #expect(!Rules.permits(.mouse(.click, ["A"]), bundle: "com.apple.finder", controls: []))
}

@Test func anotherAppStaysInFront() {
  let away = MouseStep(.drag, [.item(1, "A"), .display(1, 10, 10, "B")])
  #expect(away.leaves && !MouseStep(.drag, [.item(1, "A"), .item(2, "B")]).leaves)
  Visitor.$trial.withValue(true) {
    #expect(Visitor.refuses(.mouse(away)) != nil && Visitor.refuses(.mouse(MouseStep(.right, [.item(1, "A")]))) == nil)
    #expect(Visitor.needsYes(.mouse(.double, ["report.command"]), label: "report.command", in: "com.apple.finder"))
    #expect(!Visitor.needsYes(.mouse(.right, []), label: nil, in: "com.apple.finder"))
  }
  Visitor.$trialTrust.withValue(true) { #expect(Visitor.refuses(.mouse(away)) == nil) }
}

@Test func mouseStepsHaveWords() {
  let drag = MouseStep(.drag, [.item(1, nil), .item(2, nil)])
  #expect(drag.words(["Budget", "Archive"]) == "Drag “Budget” to “Archive”")
  #expect(drag.words(["Budget", "Archive"], .going) == "Dragging “Budget” to “Archive”")
  #expect(MouseStep(.right, []).words(["Budget"], .done) == "Right-clicked “Budget”")
  #expect(MouseStep(.click, [], keys: [.command]).words(["Budget"]) == "⌘-click “Budget”")
  #expect(MouseStep(.wheel(-1, 0), []).words([]) == "Scroll right" && MouseStep(.right, []).words([""]) == "Right-click that spot")
}

@Test func aDragStartsSlowlyAndArrives() {
  let points = DragPath.points(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 600, y: 300))
  #expect(points.last == CGPoint(x: 600, y: 300) && points.count >= 14 && points.count <= 90)
  #expect(points[0].x < 5 && zip(points, points.dropFirst()).allSatisfy { $0.x <= $1.x })
  #expect(DragPath.points(from: .zero, to: .zero) == [.zero])
}
