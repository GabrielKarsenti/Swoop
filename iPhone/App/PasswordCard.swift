import Observation
import SwiftUI

/// The password while it is being said or typed. This is the only place that has all of it.
@MainActor
@Observable
final class PasswordEntry: Identifiable {
  let box: PasswordBox
  var draft = PasswordDraft()
  var isSending = false
  /// Keep it on this device once it worked.
  var saves = false
  /// It came from this device's own keychain.
  @ObservationIgnored var isSaved = false
  @ObservationIgnored var toSave: String?
  init(_ box: PasswordBox) {
    self.box = box
    saves = box.unlocks == true && MacPassword.isThere
  }
}

/// Fills the password box on the Mac. What is said meanwhile lands here and nowhere else.
struct PasswordCard: View {
  let mac: Mac
  @Bindable var entry: PasswordEntry
  /// One row, for an iPhone on its side with the keyboard up.
  let isFlat: Bool
  @State private var isShown = false
  @FocusState private var isFocused: Bool
  @Environment(\.scenePhase) private var scenePhase
  private var isEmpty: Bool { entry.draft.text.isEmpty }
  var body: some View {
    VStack(alignment: .leading, spacing: isFlat ? 8 : 12) {
      VStack(alignment: .leading, spacing: 3) {
        Label("Password for \(entry.box.place)", systemImage: "key.fill").font(.headline).lineLimit(isFlat ? 1 : 2)
        if !entry.box.isSafe {
          Text("This page isn’t encrypted, so others could read what you send it.").font(.footnote).foregroundStyle(.orange)
        }
        if mac.isCalling {
          Text(mac.isMuted ? "Type it here, or tap to talk and say it." : "Say it, with “capital” before a big letter. Then say “type it”.")
            .font(.footnote).foregroundStyle(.secondary).lineLimit(isFlat ? 1 : 3).fixedSize(horizontal: false, vertical: true)
        }
      }
      if isFlat {
        HStack(spacing: 10) {
          field
          buttons
        }
      } else {
        field
        if entry.box.unlocks == true, let name = MacPassword.guardian { Toggle("Remember it with \(name)", isOn: $entry.saves).font(.callout) }
        HStack(spacing: 10) { buttons }.frame(maxWidth: .infinity, alignment: .trailing)
      }
    }
    .padding(isFlat ? 14 : 18)
    .glassEffect(.regular, in: .rect(cornerRadius: 26, style: .continuous))
    .disabled(entry.isSending)
    .onAppear { if !mac.isCalling { isFocused = true } }
    // The picture iOS keeps of the app must not show it.
    .onChange(of: scenePhase) { if scenePhase != .active { isShown = false } }
  }
  private var field: some View {
    HStack(spacing: 4) {
      Group {
        if isShown {
          TextField("Password", text: $entry.draft.text)
        } else {
          SecureField("Password", text: $entry.draft.text)
        }
      }
      .textContentType(.password).textInputAutocapitalization(.never).autocorrectionDisabled()
      .font(.body.monospaced()).privacySensitive()
      .focused($isFocused).submitLabel(.done).onSubmit(mac.typePassword)
      .onChange(of: entry.draft.text) {
        if entry.draft.text.count > PasswordDraft.limit { entry.draft.text = String(entry.draft.text.prefix(PasswordDraft.limit)) }
      }
      Button(isShown ? "Hide Password" : "Show Password", systemImage: isShown ? "eye.slash" : "eye") {
        let wasFocused = isFocused
        isShown.toggle()
        if wasFocused { Task { isFocused = true } }
      }
      .labelStyle(.iconOnly).foregroundStyle(.secondary).frame(width: 40, height: 40).contentShape(.rect)
    }
    .padding(.leading, 14).padding(.trailing, 4).frame(height: 46)
    .background(.quaternary, in: .rect(cornerRadius: 14, style: .continuous))
  }
  @ViewBuilder private var buttons: some View {
    Button("Cancel", role: .cancel, action: mac.leavePassword).buttonStyle(.glass)
    Button(action: mac.typePassword) {
      if entry.isSending { ProgressView() } else { Text(entry.box.unlocks == true ? "Unlock" : "Type It") }
    }
    .buttonStyle(.glassProminent).tint(.swoopFill).disabled(isEmpty)
  }
}
/// Opens the card for the password box in front on the Mac.
struct PasswordToggle: View {
  let mac: Mac
  var body: some View {
    RoundToggle(title: "Password", symbol: "key.fill", isOn: mac.password != nil) {
      if mac.password == nil { mac.askPassword() } else { mac.leavePassword() }
    }
  }
}
