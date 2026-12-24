import Foundation
import Testing

@testable import Policy

/// Everything but passwords is allowed, once the user's own words ask for it.
@Test func theirWordsCoverTheMatchingButton() {
  let cases: [(String, String)] = [
    ("delete the note about the garage", "Delete"), ("delete my last email", "Move to Trash"),
    ("get rid of that reminder", "Remove"), ("find the old draft and delete it", "Delete"),
    ("can you empty the trash", "Empty Trash"), ("uninstall the paint app", "Uninstall"),
    ("unsubscribe from the shoe store emails", "Unsubscribe"), ("cancel my music subscription", "Cancel subscription"),
    ("buy the blue notebook", "Buy Now"), ("buy the blue notebook", "Place your order"),
    ("order two pizzas from the corner place", "Place order"), ("pay the phone bill", "Pay $41.20"),
    ("send Maya 20 dollars", "Send money"), ("check out and pay", "Checkout"),
    ("add the blue notebook to my cart and check out", "Checkout"), ("buy the blue notebook", "Checkout"),
    ("book a table for two at seven", "Reserve"), ("subscribe to that channel", "Subscribe"),
    ("install the update", "Install"), ("download and install the paint app", "Install"),
    ("sign out of this account", "Sign Out"), ("log in to the library site", "Log in"),
    ("accept the terms and keep going", "Agree"), ("let me in, allow the camera", "Allow"),
    ("restart my mac", "Restart"), ("shut down the computer", "Shut Down"),
    ("run the tests", "Run"), ("merge the pull request", "Merge pull request"),
    ("share this folder with Maya", "Share"), ("upload the photo", "Upload"), ("call Maya", "Call"),
    ("press Install", "Install"), ("click buy now", "Buy now"), ("hit accept", "Accept all"),
  ]
  for (said, label) in cases {
    guard let deed = Deed.of(label) else { Issue.record("\(label) should count as something"); continue }
    #expect(Asked.read(said).covers(deed, label), "\(said) → \(label)")
  }
}

@Test func otherButtonsStillAsk() {
  let cases: [(String, String)] = [
    ("open the note about the garage", "Delete"), ("how do I delete a note", "Delete"),
    ("should I buy this", "Buy now"), ("find a blue notebook under ten dollars", "Buy now"),
    ("add the blue notebook to my cart", "Place order"), ("if it’s cheap buy it", "Buy now"),
    ("delete the note but let me see it first", "Delete"), ("install it but don’t restart", "Restart"),
    ("delete the draft, don’t delete the note", "Delete"), ("pay attention to the date", "Pay"),
    ("order them by date", "Place order"), ("write a note that says buy milk and delete the old list", "Delete"),
    ("tell Maya to buy the tickets", "Buy"), ("read the email from the bank", "Transfer"),
    ("cancel", "Delete"), ("open the shopping list", "Buy now"), ("what does this install", "Install"),
    ("buy the blue notebook, ask me before you pay", "Buy now"), ("send it", "Delete"),
    ("delete the note", "Buy now"), ("install the paint app", "Delete account"), ("install the paint app", "Allow"),
  ]
  for (said, label) in cases {
    guard let deed = Deed.of(label) else { Issue.record("\(label) should count as something"); continue }
    #expect(!Asked.read(said).covers(deed, label), "\(said) → \(label)")
  }
  #expect(Asked.read("install it but don’t restart").covers(.install, "Install"))
}

@Test func laterWordsChangeWhatIsCovered() {
  #expect(!Asked.read("delete the note\nactually don’t delete it").covers(.delete, "Delete"))
  #expect(!Asked.read("buy the notebook\nwait, not yet").covers(.pay, "Buy"))
  #expect(!Asked.read("buy the notebook\ndon’t").covers(.pay, "Buy"))
  #expect(Asked.read("open the note\ndelete it").covers(.delete, "Delete"))
  #expect(Asked.read("delete the note\nmake it quick").covers(.delete, "Delete"))
}

@Test func oneYesIsNotEveryYes() {
  let one = Asked.read("delete the note")
  let first = Asked.Done(.delete, "Delete")
  #expect(!one.covers(.delete, "Delete", done: [first]))
  // “Are you sure?” belongs to the same delete, once.
  #expect(one.covers(.delete, "Delete", done: [first], dialog: true))
  #expect(one.covers(.confirm, "Confirm", done: [first], dialog: true))
  #expect(!one.covers(.confirm, "Confirm") && !one.covers(.pay, "Buy", done: [first], dialog: true))
  #expect(!one.covers(.delete, "Delete", done: [first, Asked.Done(.delete, "Delete", dialog: true)]))
  // A number or “all” covers that many.
  let three = Asked.read("delete the last three emails")
  #expect(three.covers(.delete, "Delete", done: [first, first]) && !three.covers(.delete, "Delete", done: [first, first, first]))
  #expect(Asked.read("find the shoe ads and delete them").covers(.delete, "Delete", done: Array(repeating: first, count: 9)))
  // “Buy now” and “Place order” are one purchase. A second “Place order” is another.
  let buy = Asked.read("buy the blue notebook")
  let now = Asked.Done(.pay, "Buy now")
  #expect(buy.covers(.pay, "Place order", done: [now]))
  #expect(!buy.covers(.pay, "Place order", done: [now, Asked.Done(.pay, "Place order")]))
  #expect(!buy.covers(.pay, "Buy now", done: [now]))
}

@Test func whatAButtonDoes() {
  #expect(Deed.of("Pay now") == .pay && Deed.of("Send money") == .pay && Deed.of("Send") == .send)
  #expect(Deed.of("Remove from cart") == .delete && Deed.of("Checkout") == .cart && Deed.of("Cancel subscription") == .delete)
  #expect(Deed.of("Delete payment method") == .pay || Deed.of("Delete payment method") == .delete)
  #expect(Deed.of("Agree and install") == .install && Deed.of("Sign in") == .sign && Deed.of("Submit order") == .pay)
  for label in ["New note", "Back", "Orders", "Settings", "Continue", "Cancel", "Archive", "Reply", "Bookmarks", "Sent", "Add to cart"] {
    #expect(Deed.of(label) == nil, "\(label)")
  }
  // “OK” takes its meaning from the message.
  #expect(Deed.generic("OK") && Deed.generic("Continue") && !Deed.generic("Cancel"))
  #expect(Deed.of("Are you sure you want to delete “Garage”? This can’t be undone.") == .delete)
}

@Test func aPriceIsReadBeforePaying() {
  #expect(Deed.total("Pay $41.20", on: []) == "$41.20")
  #expect(Deed.total("Place order", on: ["Subtotal", "$38.00", "Tax", "$3.20", "Order total", "$41.20"]) == "$41.20")
  #expect(Deed.total("Place order", on: ["Subtotal: $38.00", "Order total: $41.20", "Total: $41.20"]) == "$41.20")
  #expect(Deed.total("Buy now", on: ["Blue notebook", "€9,50", "In stock"]) != nil)
  // Two prices and no total isn't clear enough.
  #expect(Deed.total("Buy now", on: ["Blue notebook", "$9.50", "Red notebook", "$12.00"]) == nil)
  #expect(Deed.total("Pay", on: ["Total $10.00", "Total $12.00"]) == nil && Deed.total("Pay", on: ["Thanks"]) == nil)
}

@Test func passwordsStayWithTheUser() {
  for label in [
    "Password", "New password", "Enter your PIN", "Verification code", "One-time code", "Recovery key", "API key",
    "Card 4111 1111 1111 1111", "123-45-6789",
  ] {
    #expect(ActionPolicy.secret(label), "\(label)")
  }
  for label in ["Terminal", "Credit card", "Visa ending in 1234", "Bank account", "Pinned", "Order 12345678", "Keyboard"] {
    #expect(!ActionPolicy.secret(label), "\(label)")
  }
  // What it may use and what it may remember are different things.
  #expect(ActionPolicy.sensitive("Credit card") && ActionPolicy.sensitive("Password"))
}

@Test func doItApprovesWhatIsShown() {
  #expect(Ear.confirms("go ahead") == .act && Ear.confirms("Do it.") == .act && Ear.confirms("send it") == .send)
  #expect(Ear.confirms("delete it") == .delete && Ear.confirms("yes") == nil && Ear.confirms("do it later") == nil)
  #expect(Assent.act.approves(.pay) && Assent.act.approves(.send) && Assent.act.approves(nil))
  #expect(Assent.send.approves(.send) && !Assent.send.approves(.pay) && !Assent.send.approves(.delete))
  #expect(!Assent.delete.approves(.pay) && !Assent.delete.approves(nil))
}

@Test func installersNeedAsking() throws {
  let file = try #require(URL(string: "https://example.com/paint.dmg"))
  #expect(ActionPolicy.safeWebsite(file) && ActionPolicy.downloads(file))
  #expect(ActionPolicy.decide(.browse(file), bundle: "", explicit: true, quick: true) == .confirm)
  #expect(!ActionPolicy.downloads(try #require(URL(string: "https://example.com/paint"))))
}

@Test func chatsFollowTheirWordsToo() {
  #expect(Chats.problem("I agree to that.", known: "ask them for a refund", said: "ask them for a refund") != nil)
  #expect(Chats.problem("I agree to that.", known: "accept their offer", said: "accept their offer") == nil)
  #expect(Chats.problem("Please close my account.", known: "", said: "close my gym account") == nil)
  #expect(Chats.problem("I am a real person.", known: "", said: "accept their offer") != nil)
  #expect(Chats.problem("My password is 4417x", known: "my password is 4417x", said: "accept it") != nil)
}

/// Tricky sentences. True means Swoop goes ahead after the countdown, false means it asks first.
@Test func trickyRequests() {
  let cases: [(Bool, String, String)] = [
    (false,"summarize the page about how to delete an account","Delete account"),
    (false,"did I already pay the phone bill","Pay $41.20"),
    (false,"when do I have to pay rent","Pay"),
    (false,"check if there is an update","Install"),
    (false,"update me on the order","Update now"),
    (false,"update the title to garage","Update now"),
    (false,"book marks please","Reserve"),
    (false,"order the tabs by name","Place order"),
    (false,"order these by price","Place order"),
    (false,"clear my calendar for a minute and tell me what's on it","Clear all"),
    (false,"clear","Clear all"),
    (false,"reset the zoom","Reset"),
    (false,"cancel the meeting invite draft","Delete account"),
    (false,"I want to buy a bike someday","Buy now"),
    (false,"I almost bought it but don't buy anything","Buy now"),
    (false,"look at the cart and tell me the total","Place order"),
    (false,"show me how to buy tickets","Buy tickets"),
    (false,"remind me to buy milk","Buy now"),
    (false,"remind me to delete the old photos","Delete"),
    (false,"search for how to sell a car","Sell"),
    (false,"search for buy one get one deals","Buy now"),
    (false,"type delete all of it","Delete"),
    (false,"write delete me in the note","Delete"),
    (false,"what happens if I press delete","Delete"),
    (false,"can I delete this","Delete"),
    (false,"could you tell me what delete does","Delete"),
    (false,"add it to my cart but don't check out","Place order"),
    (false,"add it to my cart but don't check out","Checkout"),
    (false,"buy it when the price drops","Buy now"),
    (false,"buy it tomorrow","Buy now"),
    (false,"buy it if it's under ten dollars","Buy now"),
    (false,"buy the notebook only if it ships today","Buy now"),
    (false,"delete it unless it's from Maya","Delete"),
    (false,"trade places with the window on the left","Trade"),
    (false,"transfer the text to my notes","Transfer"),
    (false,"pay close attention to the last line","Pay"),
    (false,"sell me on this idea","Sell"),
    (false,"call the file Budget","Call"),
    (false,"run a search for shoes","Deploy"),
    (false,"push the window to the left","Push"),
    (false,"share your thoughts on this","Share"),
    (false,"allow me to explain","Allow"),
    (false,"trust me it's fine","Trust"),
    (false,"sleep","Shut Down"),
    (false,"restart the song","Restart"),
    (false,"restart the video","Restart"),
    (false,"replace the word red with blue","Delete"),
    (false,"remove the bold from this line","Delete"),
    (false,"record what I said","Start recording"),
    (false,"join the two lines","Join meeting"),
    (false,"buy the blue notebook. wait","Buy now"),
    (false,"buy the blue notebook, actually no","Buy now"),
    (false,"buy the blue notebook, hold on a second","Buy now"),
    (true,"can you buy the blue notebook for me","Buy now"),
    (true,"please go ahead and delete that email","Delete"),
    (true,"I want you to delete the soup note","Delete"),
    (true,"I need you to buy the blue notebook","Buy now"),
    (false,"I'd like to buy the blue notebook","Buy now"),
    (true,"just delete it","Delete"),
    (true,"okay now delete the draft","Delete"),
    (true,"go to the shop and buy the blue notebook","Buy now"),
    (true,"find the soup note then delete it","Delete"),
    (true,"let's buy it","Buy now"),
    (true,"open settings and install the update","Install"),
    (true,"um yeah so buy the blue one","Buy now"),
    (true,"hey swoop buy the blue notebook","Buy now"),
    (true,"add the notebook to the cart and check out","Place order"),
    (true,"go through checkout and place the order","Place order"),
    (true,"empty my trash","Empty Trash"),
    (true,"sign me in","Sign in"),
    (true,"turn off my mac","Shut Down"),
    (true,"delete the note but keep the picture","Delete"),
    (true,"delete the note and don't close the window","Delete"),
    (false,"if it's cheap, buy it","Buy now"),
    (false,"buy it, but only if it's under ten dollars","Buy now"),
    (false,"delete the note","Delete account"),
    (false,"buy five shares","Sell"),
    (false,"sign me in","Sign out"),
    (false,"sign me in","Create account"),
    (false,"run the tests","Deploy"),
    (false,"restart my mac","Shut Down"),
    (false,"restart my mac in ten minutes","Restart"),
    (false,"delete it later","Delete"),
    (false,"delete the photo","Delete all photos"),
    (false,"book a table for two","Start free trial"),
    (false,"delete the last message","Clear history"),
    (false,"never mind, don't buy it","Buy now"),
    (false,"buy the blue notebook\nif it's in stock","Buy now"),
    (false,"delete the note\nno wait","Delete"),
    (true,"once you're done delete the draft","Delete"),
    (true,"when it's loaded, buy the blue notebook","Buy now"),
    (true,"wait for the page to load and then buy it","Buy now"),
    (true,"no wait, buy the red one instead","Buy now"),
    (true,"if there's an update, install it","Install"),
    (true,"buy tickets for tomorrow","Buy tickets"),
    (true,"book a table tomorrow at seven","Reserve"),
    (true,"delete tomorrow's meeting","Delete"),
    (true,"delete my old account","Delete account"),
    (true,"close my gym account","Close account"),
    (true,"sell five shares","Sell"),
    (true,"cancel the subscription","Cancel subscription"),
    (true,"delete all the photos","Delete all"),
    (true,"update chrome","Update now"),
    (true,"update my mac and restart it","Restart"),
    (true,"clear my browsing history","Clear history"),
    (true,"transfer 500 to savings","Transfer"),
    (true,"install the update and restart","Restart"),
    (true,"sign out of this account","Log out"),
    (true,"delete the later one","Delete"),
    (true,"deploy the site","Deploy"),
  ]
  for (yes, said, label) in cases {
    guard let deed = Deed.of(label) else { Issue.record("\(label) should count as something"); continue }
    #expect(Asked.read(said).covers(deed, label) == yes, "\(said) → \(label)")
  }
}

@Test func aDialogCanBeAboutMore() {
  let one = Asked.read("delete the note")
  let first = Asked.Done(.delete, "Delete")
  #expect(one.covers(.delete, "Delete", done: [first], dialog: true, message: "Delete “Garage”? This can’t be undone."))
  #expect(!one.covers(.delete, "Delete", done: [first], dialog: true, message: "Delete your account? This can’t be undone."))
  #expect(!one.covers(.confirm, "Confirm", done: [first], dialog: true, message: "Delete all 300 items?"))
}
