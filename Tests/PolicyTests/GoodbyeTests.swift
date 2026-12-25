import Testing

@testable import Policy

@Test func aGoodbyeEndsTheCall() {
  for said in [
    "End the call.", "Hang up.", "Bye-bye.", "Bye bye", "Bye.", "Goodbye.", "Good bye, Swoop.", "By by.", "Buy buy.", "Bye, bye, bye!", "Bye-bye, Swoop.",
    "Okay, bye.", "Okay thanks, bye-bye.", "Thank you so much. Goodbye!", "Bye. Thanks.", "Hang up the phone.", "Can you hang up?", "Can you end the call please?",
    "You can hang up now.", "Please end this call now.", "I want to end the call.", "Let's end the call.", "End call.", "Stop the call.", "Close the call.",
    "Leave the call.", "Disconnect.", "I'm going to hang up now.", "No, I said hang up.", "Okay, that's great, bye bye.", "All right, talk to you later.",
    "See you later.", "See ya.", "Good night, Swoop.", "I gotta go.", "Okay I have to go, bye.", "That's all for now.", "That's all for now, thank you.",
    "I'm done for today.", "Hang it up.", "Perfect, thanks for your help. Talk later.", "Hang up on me.", "Never mind, hang up.", "I'm done with this call.",
  ] {
    #expect(Goodbye.rest(of: said) == "", "\(said)")
  }
}
@Test func otherWordsKeepTheCall() {
  for said in [
    "", "Say goodbye to Sam.", "Tell mom bye.", "Text Sam see you later.", "Don't hang up.", "Do not end the call.", "Never hang up.", "What does bye bye mean?",
    "How do I hang up on someone?", "How do I pick up and hang up?", "Tell Sam to call me and hang up.", "Call Sam.", "Join the call.", "End the meeting.", "Stop.",
    "Cancel the call with Dana.", "Close the window.", "I have to go to the store tomorrow.", "I need to go over my notes.", "Buy bread.", "Play Bye Bye Bye by NSYNC.",
    "Thanks.", "Okay.", "That's all.", "That's it.", "Good.", "I'm done.", "When does the call end?", "Leave it.", "Bye is a word. Open Safari.", "See you in the calendar.",
    "Later.", "Go to the next one.", "Can you see my screen?", "Put the call on my calendar.",
  ] {
    #expect(Goodbye.rest(of: said) == nil, "\(said)")
  }
}
@Test func whatComesBeforeAGoodbyeIsStillDone() {
  #expect(Goodbye.rest(of: "Open Safari. Bye.") == "Open Safari.")
  #expect(Goodbye.rest(of: "Open Safari and then hang up.") == "Open Safari")
  #expect(Goodbye.rest(of: "Pause the music, then end the call please.") == "Pause the music")
  #expect(Goodbye.rest(of: "Turn the volume down. Thanks. Bye-bye!") == "Turn the volume down.")
  #expect(Goodbye.rest(of: "What time is it? Open my calendar and hang up.") == "What time is it? Open my calendar")
}
@Test func aGoodbyeCanBelongInATextOrAnAnswer() {
  #expect(Goodbye.rest(of: "Bye.", .typing) == nil && Goodbye.rest(of: "See you at five. Bye.", .typing) == nil)
  #expect(Goodbye.rest(of: "Hang up.", .typing) == "" && Goodbye.rest(of: "Okay, end the call.", .typing) == "")
  #expect(Goodbye.rest(of: "See you tomorrow.", .answering) == nil && Goodbye.rest(of: "Have a good day.", .answering) == nil)
  #expect(Goodbye.rest(of: "Bye-bye.", .answering) == "" && Goodbye.rest(of: "Hang up.", .answering) == "")
}
