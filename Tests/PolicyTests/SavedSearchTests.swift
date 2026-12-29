import Foundation
import Testing

@testable import Policy

@Test func askingForSomethingShared() {
  func ask(_ text: String) -> SavedSearch.Ask? { SavedSearch.parse(Rules.normal(text)) }
  // Those could be on a website too.
  #expect(ask("Find that reel about glass cards") == .init("glass cards", place: .instagram, isSure: false))
  #expect(ask("find the post about boats") == .init("boats", isSure: false) && ask("show my latest reel") == .init("", place: .instagram, isSure: false))
  #expect(ask("open the Instagram post about Swift animations I shared") == .init("swift animations", place: .instagram))
  #expect(ask("pull up the TikTok I sent you about video hooks") == .init("video hooks", place: .tiktok, isSure: false))
  #expect(ask("find the video I saved about local models") == .init("local models"))
  #expect(ask("open my saved links about 3D printing") == .init("3d printing"))
  #expect(ask("where’s the repo about menu bars that I shared") == .init("menu bars", place: .github))
  #expect(ask("What did I save about local models?") == .init("local models", opens: false))
  #expect(ask("what have I shared about design") == .init("design", opens: false))
  #expect(ask("did I save anything about fonts") == .init("fonts", opens: false))
  #expect(ask("do I have anything saved about fonts") == .init("fonts", opens: false))
  #expect(ask("open the last thing I shared") == .init(""))
  #expect(ask("open the last video I sent to swoop") == .init(""))
  #expect(ask("open the last file I saved to Swoop") == .init("", place: .file) && ask("open the last PDF I saved from my phone") == .init("", place: .file) && ask("show me the last link I sent you") == .init("", isSure: false))
  // “Please” and “last week” aren't what it is about.
  for end in [" please", " for me", " again", " now", " yesterday", " last week", ", thanks"] { #expect(ask("find the reel I saved about sourdough" + end) == .init("sourdough", place: .instagram), "\(end)") }
  #expect(ask("open the last thing I shared please") == .init("") && ask("find the reel I saved last week about sourdough") == .init("sourdough", place: .instagram) && ask("find the reel I saved about sourdough and how it works") == .init("sourdough and how it works", place: .instagram))
  // The way people say it, too.
  #expect(ask("find that sourdough reel") == .init("sourdough", place: .instagram, isSure: false) && ask("where’s that sourdough reel I saved") == .init("sourdough", place: .instagram) && ask("find the sourdough post I saved") == .init("sourdough"))
  #expect(ask("what have I saved") == .init("", opens: false) && ask("show me everything I saved about sourdough") == .init("sourdough", opens: false) && ask("what was that reel about sourdough") == .init("sourdough", place: .instagram, isSure: false))
  #expect(ask("find the post I saved about sourdough on Instagram") == .init("sourdough", place: .instagram))
  // Files and notes are saved on this Mac as well, so these go on when nothing fits.
  for (text, place) in [("find the file I saved called resume", PostLink.Place.file), ("open the PDF I saved called budget", .file), ("find the photos I saved about the trip", .file), ("open the notes I saved about chemistry", nil), ("open the saved page about taxes in my bookmarks", nil)] as [(String, PostLink.Place?)] {
    #expect(ask(text).map { !$0.isSure && $0.place == place } == true, "\(text)")
  }
  // These are about something else.
  for other in [
    "open the note about taxes", "find the file about propellers", "open my last email", "what did I do yesterday", "post this on Instagram", "find a video about cats on YouTube", "open Instagram", "share this link with Sam",
    "save this page", "open the last tab", "show the latest message from Sam", "where is my resume", "find my phone",
    "read the post on my screen", "search for posts about", "find the file I saved on my desktop", "open the link I sent on Slack", "what did I send on Slack today", "open my shared notes with Sam", "open the last file I saved", "open the last PDF I saved",
    "find the reel for the presentation", "show me the video where the bridge falls", "get the photos I sent for the yearbook",
    "find the post about sourdough and delete it", "open the post about sourdough and like it", "find the reel about sourdough then send it to Anna", "open the latest post", "read this post about sourdough", "find posts about heat pumps on LinkedIn", "find the post about heat pumps on Reddit", "show me the latest posts",
    "open the page I saved about chemistry in Safari",
  ] { #expect(ask(other) == nil, "\(other)") }
}
@Test func findingWhatFits() {
  let items: [SavedSearch.Item] = [
    .init(title: "Liquid glass cards in SwiftUI anna", text: "A card that bends light. Tools: Figma.", place: .instagram),
    .init(title: "Five hooks for short videos", text: "Start with a question. Cards with text.", place: .tiktok),
    .init(title: "openai/whisper", text: "Turns speech into text on your own computer with local models.", place: .github),
    .init(title: "Printing guide", text: "Glass transition temperature of plastics.", place: .file),
  ]
  func rank(_ words: String, _ place: PostLink.Place? = nil) -> [Int] { SavedSearch.rank(.init(words, place: place), in: items) }
  #expect(rank("glass cards") == [0])
  #expect(rank("glass") == [0, 3])
  #expect(rank("the card") == [0, 1])
  #expect(rank("card", .tiktok).first == 0 && rank("glass", .file).first == 0)
  #expect(rank("local model") == [2])
  #expect(rank("horses").isEmpty && rank("horse riding with glass in winter").isEmpty)
  #expect(rank("") == [0, 1, 2, 3] && rank("", .github) == [2])
}
@Test func findingByATopic() {
  let items: [SavedSearch.Item] = [
    .init(title: "Liquid glass cards in SwiftUI anna", text: "A card that bends light. Tools: Figma.", kind: "app design", place: .instagram),
    .init(title: "Sourdough starter in a jar", text: "Flour and water, and a week of waiting.", kind: "idea", place: .tiktok),
    .init(title: "openai/whisper", text: "Turns speech into text on your own computer with local models.", kind: "repositories", place: .github),
    .init(title: "Five free tools for coding", text: "Local models in an editor. An app for each.", kind: "repositories", place: .instagram),
    .init(title: "Kitchen plan", text: "Measures of the kitchen.", kind: "document", place: .file),
    .init(title: "Lighting a face", text: "Two lamps and a window.", kind: "video technique", place: .youtube),
  ]
  func rank(_ topic: String) -> [Int] { SavedSearch.rank(.topic(topic), in: items) }
  // What Claude and ChatGPT send are a few words, in no order and with the site among them.
  #expect(rank("app design") == [0] && rank("App design ideas") == [0] && rank("design") == [0], "\(rank("app design"))")
  for topic in ["sourdough", "sourdough TikTok", "sourdough video", "sourdough recipe", "the Tik Tok about sourdough", "TikTok", "tiktok video"] { #expect(rank(topic) == [1], "\(topic): \(rank(topic))") }
  #expect(rank("local models").sorted() == [2, 3] && rank("GitHub repos for local models").first == 2 && rank("instagram reel about local models").first == 3)
  #expect(rank("repositories").sorted() == [2, 3] && rank("github") == [2] && rank("reels") == [0, 3] && rank("pdf") == [4] && rank("video techniques") == [5])
  for topic in ["", "everything", "the latest posts", "all saved posts", "anything new"] { #expect(rank(topic) == Array(items.indices), "\(topic): \(rank(topic))") }
  #expect(rank("horses").isEmpty && rank("horse riding in winter").isEmpty && rank("horse videos").isEmpty)
  // The same words said to Swoop itself.
  #expect(SavedSearch.rank(.init("app design"), in: items) == [0] && SavedSearch.rank(.init("sourdough recipe"), in: items).isEmpty)
}
@Test func titlesThatSaySomething() {
  func title(_ title: String, _ what: String) -> String? { PostNote("{\"title\":\"\(title)\",\"kind\":\"idea\",\"what\":\"\(what)\"}")?.title }
  #expect(title("Glass cards in SwiftUI", "A card.") == "Glass cards in SwiftUI")
  #expect(title("Check out this post! instagram.com/reel/abc", "This post shows five ways to light a small room at home for videos. It is long.") == "Five ways to light a small room at")
  #expect(title("Check this out", "A guide to propeller guards for the drone.") == "A guide to propeller guards for the drone")
  #expect(title("Shared document", "The document explains how heat pumps work.") == "How heat pumps work")
  #expect(title("PDF", "Rules for the lab.") == "Rules for the lab" && title("Untitled", "Node.js in five steps: a guide.") == "Node.js in five steps")
  #expect(title("Check valves in pumps", "How they close.") == "Check valves in pumps" && title("Post production tips", "x y") == "Post production tips")
}
@Test func theRightOneFirst() {
  let items: [SavedSearch.Item] = [
    .init(title: "Photo editing with Snapseed", text: "Curves and a mask.", kind: "idea", place: .instagram),
    .init(title: "CapCut keyframes for smooth cuts", text: "Makes video editing faster.", kind: "video technique", place: .instagram),
    .init(title: "Landing gear that folds by itself", text: "A small motor turns it.", kind: "idea", place: .tiktok),
    .init(title: "Hero sections that sell", text: "What good landing pages have at their top.", kind: "app design", place: .other),
    .init(title: "Kitchen measures", text: "Drawers and the sink.", kind: "document", place: .file),
    .init(title: "Portraits by a window", text: "Photography with one lamp.", kind: "idea", place: .other),
  ]
  func said(_ words: String) -> [Int] { SavedSearch.rank(.init(words), in: items) }
  func topic(_ words: String) -> [Int] { SavedSearch.rank(.topic(words), in: items) }
  #expect(said("video editing").first == 1 && said("landing pages") == [3] && topic("landing pages").first == 3 && topic("video editing").first == 1)
  // “Photography” is about photos, and isn't every file that came from the phone.
  #expect(Set(said("photography")) == [0, 5] && Set(topic("photography")) == [0, 5] && said("documentaries").isEmpty && topic("documentation").isEmpty)
  // One kind of thing, the newest first.
  #expect(topic("websites") == [3, 5] && topic("recent videos") == [0, 1, 2] && topic("links") == Array(items.indices) && topic("notes") == Array(items.indices) && topic("PDF") == [4])
  #expect(said("landing sites").isEmpty)
}
