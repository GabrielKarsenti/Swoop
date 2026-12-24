import Policy
import Testing

@Test func wordsWaitForTheWholeThought() {
  var draft = Draft()
  let nothing = draft.scratch()
  #expect(draft.isEmpty && !nothing)
  draft.add("Tell Sam")
  draft.add(" the keys are in the")
  draft.fix(3, "a blue box")
  #expect(!draft.isEmpty && draft.pieces.isEmpty)
  draft.pause()
  draft.add(" and the door is locked")
  draft.pause()
  #expect(draft.pieces == ["Tell Sam the keys are in a blue box", "and the door is locked"])
  // “Scratch that” takes back the last stretch, before it was ever typed.
  let dropped = draft.scratch()
  #expect(dropped)
  draft.add(" see you soon")
  let all = draft.take()
  #expect(all == ["Tell Sam the keys are in a blue box", "see you soon"])
  #expect(draft.isEmpty)
  // Taking back more than there is does no harm.
  draft.add("go")
  draft.fix(9, "")
  draft.pause()
  #expect(draft.isEmpty)
}
