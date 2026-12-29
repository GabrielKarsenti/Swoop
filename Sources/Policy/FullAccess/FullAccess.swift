import Foundation

/// The one thing that says what Swoop may do. While every switch under Access is on, each check in Swoop
/// comes here, and here nothing is refused, asked about or counted down because of what it is. A step
/// only fails when it can't work, such as a button that isn't there any more.
///
/// The older rules, for Careful and Standard, are in the folders called AskFirst.
///
/// Two things aren't about how much Swoop may do and so stay as they were:
/// - Claude and ChatGPT ask the person before a step of their own. That is the person's check on them, so
///   Swoop doesn't answer it (`Proposal.answersClaude`).
/// - A window that only calls itself macOS's password window doesn't get a password (`Target.poses`).
public enum FullAccess {
  public static var isOn: Bool { Access.now == .full }

  static func care(label: String) -> ActionPolicy.Care { Deed.of(label) == nil ? .open : .confirm }
  static func care(_ item: Control) -> ActionPolicy.Care {
    guard item.id > 0, ActionPolicy.buttons.contains(item.role), !item.label.isEmpty else { return .never }
    return ActionPolicy.content(item.role, item.label) ? .open : care(label: item.label)
  }
  /// `.confirm` only says that a step is one worth naming while it happens, such as “Deleting”. Nothing waits for it.
  static func decide(_ action: SwoopAction, bundle: String, controls: [Control], app: AppChoice?) -> ActionPolicy.Decision {
    func named(_ label: String?) -> ActionPolicy.Decision { label.flatMap(Deed.of) == nil ? .review : .confirm }
    switch action {
    case .open(let id): return app?.bundle == id && app?.eligible == true ? .quick : .blocked
    case .browse(let url): return ActionPolicy.safeWebsite(url) ? .review : .blocked
    case .reveal(let url): return ActionPolicy.opens(url) ? .quick : .blocked
    default: guard ActionPolicy.allowsApp(bundle) else { return .blocked }
    }
    switch action {
    case .press(let id):
      // It has to be there, once.
      let found = controls.filter { $0.id == id }
      return found.count == 1 ? named(found[0].label) : .blocked
    case .focus(let id): return controls.filter({ $0.id == id && ActionPolicy.fields.contains($0.role) }).count == 1 ? .review : .blocked
    case .click(let label): return named(label)
    case .mouse(_, let labels): return labels.contains { Deed.of($0) != nil } ? .confirm : .review
    case .pick(let path): return path.count > 1 ? named(path.last) : .blocked
    case .send: return .confirm
    case .key(let key):
      switch key.care(inField: true, searching: true) {
      case .free, .asked: return .review
      case .send, .delete, .act: return .confirm
      }
    case .insert(let text): return text.isEmpty ? .blocked : .review
    default: return .review
    }
  }
}
