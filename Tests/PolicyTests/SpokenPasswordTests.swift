import Foundation
import Policy
import Testing

private func typed(_ said: String) -> String {
  var draft = PasswordDraft()
  for edit in SpokenPassword.read(said) { _ = draft.apply(edit) }
  return draft.text
}

@Test func aSpokenPasswordIsWhatWasSpelled() {
  // The left side is what the recognizer really wrote for these made-up passwords.
  for (said, password) in [
    ("Capital T U L I P42", "Tulip42"), ("TULIP42 exclamation point.", "tulip42!"), ("Capital tulip dash 77 underscore Bob.", "Tulip-77_bob"),
    ("H-U-N-T-E R2.", "hunter2"), ("All caps River Dollar Sign 99.", "RIVER$99"), ("B as in boy, 0 at sine k.", "b0@k"),
    ("Hashtag 9% ampersand star.", "#9%&*"), ("Blue Horse 2026 question mark.", "bluehorse2026?"), ("Capital S, capital W dot OOP", "SW.oop"),
    ("The password is Correct Horse Battery Staple.", "correcthorsebatterystaple"), ("1, 2, 3, 4, 5, 6.", "123456"), ("WXYZ0-1", "wxyz0-1"),
    ("my password is tulip forty two", "tulip42"), ("It's Tulip 42.", "tulip42"), ("uppercase b lower case C", "Bc"),
    ("correct space horse", "correct horse"), ("the word star, word dash", "stardash"), ("twenty twenty six", "2026"),
    ("capital letter Q um 7", "Q7"), ("open bracket a close bracket", "[a]"),
  ] {
    #expect(typed(said) == password, "\(said) gave \(typed(said))")
  }
}

@Test func thePasswordCardTakesOrders() {
  #expect(SpokenPassword.read("Type it.") == [.type] && SpokenPassword.read("Start over.") == [.clear])
  #expect(SpokenPassword.read("Tulip 42, type it.") == [.add("tulip42"), .type] && SpokenPassword.read("tulip and type it in") == [.add("tulip"), .type])
  #expect(SpokenPassword.read("never mind") == [.cancel] && SpokenPassword.read("Cancel.") == [.cancel])
  #expect(SpokenPassword.read("scratch that") == [.undo] && SpokenPassword.read("backspace") == [.erase] && SpokenPassword.read("") == [])
  var draft = PasswordDraft()
  #expect(!draft.apply(.type) && !draft.apply(.add("blue")) && !draft.apply(.add("horse")) && !draft.apply(.undo))
  #expect(draft.text == "blue" && draft.apply(.type))
  _ = draft.apply(.erase)
  #expect(draft.text == "blu")
  // The person changed it by hand, so there is nothing left to take back.
  _ = draft.apply(.add("x"))
  draft.text = "other"
  _ = draft.apply(.undo)
  #expect(draft.text == "other")
  _ = draft.apply(.add(String(repeating: "a", count: 500)))
  #expect(draft.text == "other")
}

@Test func askingForThePasswordCard() {
  for (said, rest) in [
    ("Type my password.", ""), ("Enter my password for Github.", ""), ("Swoop, please enter the password", ""), ("put in my GitHub password", ""),
    ("My password is Tulip42!", "Tulip42!"), ("the password for GitHub is blue horse", "blue horse"), ("I want to type my password", ""),
  ] {
    #expect(SpokenPassword.mayOpen(said) && SpokenPassword.opens(said) == rest, "\(said)")
  }
  for said in ["what is my password", "open Passwords", "My password is wrong", "the password is not working", "type hello", "reset my password", "type my name"] {
    #expect(SpokenPassword.opens(said) == nil, "\(said)")
  }
  // The start of the sentence is enough to stop showing it.
  #expect(SpokenPassword.mayOpen("my password is") && SpokenPassword.mayOpen("my password is tul") && !SpokenPassword.mayOpen("my pass"))
}

@Test func passwordMessagesArrive() throws {
  let id = UUID()
  for message in [PhoneMessage.askPassword, .password(id, "T!\"é\\ 1"), .leavePassword(id)] { #expect(try Packet(message).fromPhone == message) }
  for message in [
    MacMessage.passwordBox(PasswordBox(id: id, place: "example.com", isSafe: true)), .passwordSaid(id, [.add("a"), .undo, .type]), .passwordOver(id, ""),
  ] { #expect(try Packet(message).fromMac == message) }
}

@Test func wordsForThePasswordBoxAreFoundInOneSentence() {
  #expect(SpokenPassword.fills("Type tulip 42 in the password box.") == "tulip 42")
  #expect(SpokenPassword.fills("type tulip in the password box and press return") == nil && SpokenPassword.fills("type hello in the search box") == nil)
}
