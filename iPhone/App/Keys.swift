import SwiftUI
import UIKit

/// Brings up the keyboard to type on the Mac, where its cursor is.
struct KeysToggle: View {
  @Binding var isKeying: Bool
  var body: some View {
    RoundToggle(title: "Type on the Mac", symbol: "character.cursor.ibeam", isOn: isKeying) { isKeying.toggle() }
      .accessibilityHint("What you type goes where the cursor is on your Mac.")
  }
}

/// The keys an iPhone's keyboard doesn't have. It sits on top of that keyboard.
struct KeyBar: View {
  let mac: Mac
  @Binding var isKeying: Bool
  /// The next letter is a shortcut.
  @State private var isCommand = false
  /// Counts up, so the box forgets what it wrote once the Mac's cursor is somewhere else.
  @State private var moves = 0
  @AppStorage("correctsTyping") private var corrects = true
  var body: some View {
    HStack(spacing: 0) {
      Group {
        Button { press("escape") } label: { Text(verbatim: "esc") }.accessibilityLabel("Escape")
        Button { press("tab") } label: { Text(verbatim: "tab") }.accessibilityLabel("Tab")
        Toggle("Command", systemImage: "command", isOn: $isCommand).toggleStyle(.button)
        Button("Left", systemImage: "arrow.left") { press("left") }
        Button("Up", systemImage: "arrow.up") { press("up") }
        Button("Down", systemImage: "arrow.down") { press("down") }
        Button("Right", systemImage: "arrow.right") { press("right") }
        Toggle("Correct My Typing", systemImage: "textformat.abc.dottedunderline", isOn: $corrects).toggleStyle(.button)
        Button("Hide Keyboard", systemImage: "keyboard.chevron.compact.down") { isKeying = false }
      }
      .buttonRepeatBehavior(.enabled)
      .frame(maxWidth: .infinity, minHeight: 44)
      .contentShape(.rect)
    }
    .labelStyle(.iconOnly).buttonStyle(.plain).tint(.primary).font(.body)
    .padding(.horizontal, 8)
    .frame(maxWidth: 520)
    .glassEffect(.regular, in: .capsule)
    .background {
      KeyBox(corrects: corrects, isCommand: isCommand, moves: moves + mac.screen.moves) { mac.screen.type($0) } key: {
        mac.screen.key($0)
        isCommand = false
      } end: { isKeying = false }
      // Out of sight, because iOS also marks the word it is about to correct.
      .frame(width: 1, height: 1).offset(x: -3000).allowsHitTesting(false).accessibilityHidden(true)
    }
    // A correction that was still waiting must not land in the middle of a shortcut.
    .onChange(of: isCommand) { if isCommand { moves += 1 } }
  }
  private func press(_ name: String) {
    moves += 1
    mac.screen.key(isCommand ? "cmd+" + name : name)
    isCommand = false
  }
}

/// A box nobody sees, so the keyboard has words to correct. Only what changes in it goes to the Mac.
private struct KeyBox: UIViewRepresentable {
  let corrects: Bool
  let isCommand: Bool
  let moves: Int
  let type: (Typed) -> Void
  let key: (String) -> Void
  let end: () -> Void
  func makeUIView(context: Context) -> KeyField { KeyField() }
  func updateUIView(_ box: KeyField, context: Context) {
    (box.type, box.key, box.end, box.isCommand) = (type, key, end, isCommand)
    if box.moves != moves {
      box.moves = moves
      box.forget()
    }
    box.correct(corrects)
  }
}
private final class KeyField: UITextView, UITextViewDelegate {
  var type: (Typed) -> Void = { _ in }
  var key: (String) -> Void = { _ in }
  var end: () -> Void = {}
  var isCommand = false
  var moves = 0
  /// What the Mac has of it.
  private var sent = ""

  init() {
    super.init(frame: .zero, textContainer: nil)
    delegate = self
    // The Mac gets exactly what was typed.
    (smartQuotesType, smartDashesType, smartInsertDeleteType, autocapitalizationType) = (.no, .no, .no, .none)
    isScrollEnabled = false
  }
  required init?(coder: NSCoder) { nil }
  override func didMoveToWindow() {
    super.didMoveToWindow()
    if window != nil { becomeFirstResponder() }
  }
  /// Three fingers move the Mac, so here they don't undo or copy.
  override var editingInteractionConfiguration: UIEditingInteractionConfiguration { .none }
  func correct(_ on: Bool) {
    let kind = on ? UITextAutocorrectionType.yes : .no
    guard autocorrectionType != kind else { return }
    (autocorrectionType, spellCheckingType) = (kind, on ? .yes : .no)
    reloadInputViews()
  }
  func forget() {
    guard !text.isEmpty else { return }
    text = ""
    sent = ""
  }
  /// There is nothing here to delete, but there may be on the Mac.
  override func deleteBackward() {
    if text.isEmpty { key("delete") } else { super.deleteBackward() }
  }
  func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText new: String) -> Bool {
    if isCommand, new.count == 1 {
      key("cmd+" + (new == " " ? "space" : new == "\n" ? "return" : new.lowercased()))
      forget()
      return false
    }
    guard new == "\n" else { return true }
    key("return")
    forget()
    return false
  }
  func textViewDidChange(_ textView: UITextView) {
    // Some languages build a letter from several keys. It goes over once it is whole.
    guard markedTextRange == nil else { return }
    if let typed = Typed(from: sent, to: text) { type(typed) }
    sent = text
  }
  func textViewDidEndEditing(_ textView: UITextView) { end() }
}
