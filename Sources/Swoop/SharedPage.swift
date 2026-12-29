import Policy
import SwiftUI

/// What was shared from the iPhone, and the notes that came out of it. Links and files can be dropped here too.
struct SharedPage: View {
  let inbox: Inbox
  @State private var pasted = ""
  @State private var isPasting = false
  var body: some View {
    let posts = inbox.list.shown
    Group {
      if posts.isEmpty {
        ContentUnavailableView {
          Label("Nothing shared yet", systemImage: "square.and.arrow.down")
        } description: {
          Text("On your iPhone, open anything you want to keep, tap Share and choose Swoop. That can be a post, a video, a website, a picture or a file. A note about it shows up here and in Obsidian.\n\nSwoop in that list is a shortcut. Add it once, and it is on all devices with your Apple Account. You can also drop links and files here.")
            .foregroundStyle(Color.onSky)
        }
        .skyToTheTop()
      } else {
        Form {
          Section {
            ForEach(posts) { PostRow(post: $0, stage: inbox.stage?.id == $0.id ? inbox.stage?.text : nil, waits: inbox.waits, isHeld: inbox.list.holds($0.link.place), inbox: inbox) }
          } footer: {
            Text("Swoop opens each link once, without sound, and writes the note on this Mac. It looks up tools on GitHub. It never sends your own files anywhere." + signedIn)
              .foregroundStyle(Color.onSky).fixedSize(horizontal: false, vertical: true)
          }
        }
        .cardForm()
      }
    }
    .dropDestination(for: URL.self) { items, _ in inbox.add(items) }
    .toolbar {
      Button("Notes Folder", systemImage: "folder") { NSWorkspace.shared.open(inbox.notes) }
        .help("Show the notes in Finder")
      Button("Add Link", systemImage: "plus") { isPasting = true }
        .help("Add a link from this Mac")
        .popover(isPresented: $isPasting, arrowEdge: .bottom) {
          HStack {
            TextField("Paste a link", text: $pasted).frame(width: 300).onSubmit(add)
            Button("Add", action: add).keyboardShortcut(.defaultAction).disabled(PostLink.all(in: pasted).isEmpty)
          }
          .padding(14)
        }
      Menu("Options", systemImage: "ellipsis.circle") {
        Button("Choose Notes Folder…") { inbox.chooseNotes() }
        Divider()
        ForEach(SiteSignIn.places, id: \.self) { place in
          if inbox.accounts.contains(place) {
            Button("Forget My " + place.title + " Sign-In") { inbox.forgetSignIn(place) }
          } else {
            Button("Sign In to " + place.title + "…") { inbox.signIn(place) }
          }
        }
      }
      .help("Where the notes go, and signing in for posts that need it")
    }
  }
  private var signedIn: String {
    let names = SiteSignIn.places.filter(inbox.accounts.contains).map(\.title)
    return names.isEmpty ? "" : " Your sign-in for " + names.joined(separator: " and ") + " is only used for posts that aren’t shown without it."
  }
  private func add() {
    guard inbox.add(pasted) else { return }
    (pasted, isPasting) = ("", false)
  }
}
private struct PostRow: View {
  let post: SharedPost
  let stage: String?
  let waits: String
  let isHeld: Bool
  let inbox: Inbox
  private var title: String {
    if !post.title.isEmpty { return post.title }
    let kind: String
    switch post.link.place {
    case .github where post.link.kind != .page: return String(post.link.url.path.dropFirst())
    case .file: return post.original.map { ($0 as NSString).lastPathComponent } ?? "Text from your iPhone"
    case .other: return "Page on " + post.link.from
    case .youtube where post.link.kind != .page: return "YouTube video"
    case .tiktok where post.link.kind != .page: kind = "TikTok"
    case .instagram where post.link.kind != .page: kind = "Instagram post"
    default: return "Link to " + post.link.place.title
    }
    return post.handle.isEmpty ? kind : kind + " from @" + post.handle
  }
  private var story: String {
    if let stage { return stage + "…" }
    switch post.state {
    case .ready:
      let who = post.handle.isEmpty || post.link.place == .github ? "" : post.link.place == .instagram || post.link.place == .tiktok ? "@" + post.handle : post.handle
      return [who, post.link.place == .file ? "From your iPhone" : post.link.from].filter { !$0.isEmpty }.joined(separator: " · ")
    case .waiting:
      if isHeld, post.text == nil { return "Waits, because \(post.link.place.title) asked for something at another post." }
      if !post.why.isEmpty { return post.why + " Swoop tries again soon." }
      return waits.isEmpty ? "Waiting" : waits
    case .needsYou, .failed: return post.why
    }
  }
  var body: some View {
    HStack(spacing: 12) {
      Group {
        if stage != nil {
          ProgressView().controlSize(.small)
        } else {
          switch post.state {
          case .ready: Image(systemName: symbol).foregroundStyle(.tint)
          case .waiting: Image(systemName: "clock").foregroundStyle(Color.onCard)
          case .needsYou: Image(systemName: "hand.raised").foregroundStyle(Color.ask)
          case .failed: Image(systemName: "exclamationmark.circle").foregroundStyle(Color.onCard)
          }
        }
      }
      .frame(width: 22)
      .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 2) {
        HStack(alignment: .firstTextBaseline) {
          Text(title).lineLimit(1)
          Spacer(minLength: 12)
          Text(post.added, format: .relative(presentation: .named)).font(.callout).foregroundStyle(Color.onCard)
        }
        HStack(alignment: .firstTextBaseline, spacing: 6) {
          Text(story).font(.callout).foregroundStyle(post.state == .needsYou ? Color.ask : Color.onCard).fixedSize(horizontal: false, vertical: true)
          Spacer(minLength: 0)
        }
        // Their own words, until the note has them.
        if let said = post.unwritten { Text("“" + said + "”").font(.callout).foregroundStyle(Color.onCard).lineLimit(2).truncationMode(.tail) }
      }
      buttons.fixedSize()
    }
    .contentShape(.rect)
    .contextMenu { choices }
  }
  private var symbol: String {
    switch post.link.place {
    case .youtube: return "play.rectangle"
    case .github: return "chevron.left.forwardslash.chevron.right"
    case .other: return "safari"
    case .file: return "doc"
    default: return "doc.text"
    }
  }
  @ViewBuilder private var buttons: some View {
    HStack(spacing: 6) {
      switch post.state {
      case .ready:
        Button("Open Note") { inbox.open(post) }
        if !Inbox.Helper.here.isEmpty {
          Menu("Ask") { ForEach(Inbox.Helper.here, id: \.self) { helper in Button(helper.title) { inbox.hand(post, to: helper) } } }
            .fixedSize().help("Start a chat about it. You send it yourself")
        }
      case .needsYou where post.trouble == .signIn && SiteSignIn.places.contains(post.link.place) && !inbox.accounts.contains(post.link.place): Button("Sign In…") { inbox.signIn(post.link.place) }
      case .needsYou: Button("Try Again") { inbox.again(post.id) }
      case .failed where post.link.kind != .page && (post.link.place != .file || post.original != nil || post.text != nil): Button("Try Again") { inbox.again(post.id) }
      default: EmptyView()
      }
      Menu("More", systemImage: "ellipsis") { choices }.labelStyle(.iconOnly).menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 24)
    }
  }
  @ViewBuilder private var choices: some View {
    if post.state == .ready {
      Button("Open Note") { inbox.open(post) }
      ForEach(Inbox.Helper.here, id: \.self) { helper in Button("Ask " + helper.title + " About It") { inbox.hand(post, to: helper) } }
      // Only their own words became a note, because the post wasn't there.
      if post.trouble == .gone { Button("Try the Post Again") { inbox.again(post.id) } }
    }
    if post.link.place == .file {
      if post.original != nil { Button("Show the Original") { inbox.showOriginal(post) } }
    } else {
      Link(post.link.kind == .post ? "Open the Post" : "Open the Page", destination: post.link.url)
      Button("Copy Link") {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(post.link.url.absoluteString, forType: .string)
      }
    }
    Divider()
    Button("Remove from List") { inbox.remove(post.id) }
  }
}
