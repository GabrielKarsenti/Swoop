import Policy
import SwiftUI
import UniformTypeIdentifiers

/// What the sheet is open for: a new password, or another one in the place of `old`.
struct PasswordEntry: Identifiable {
  let id = UUID()
  var old: SavedPassword? = nil
}

struct PasswordSection: View {
  @Bindable var model: HubModel
  var body: some View {
    Section("Saved passwords") {
      ForEach(model.passwords) { saved in
        PasswordRow(saved: saved, replace: { model.entry = PasswordEntry(old: saved) }, delete: { model.delete(saved) })
      }
      LabeledContent {
        Button(model.passwords.isEmpty ? "Add…" : "Add Another…") { model.entry = PasswordEntry() }
      } label: {
        Text("Passwords Swoop types for you")
        Text(
          model.passwordProblem.isEmpty
            ? "Say “type my password” on the sign-in page. Each one stays in this Mac’s Keychain and is only typed on its own site or in its own app."
            : model.passwordProblem)
      }
      .sheet(item: $model.entry) { PasswordSheet(old: $0.old, save: model.save) }
      if !model.mayTypePasswords {
        LabeledContent {
          Button("Turn On…") { model.allowPasswords() }
        } label: {
          Text("Typing in password boxes is off")
          Text("Swoop can’t type a saved password until you turn it on. It’s the same switch as under Access in Swoop’s menu.")
        }
      }
    }
  }
}
private struct PasswordRow: View {
  let saved: SavedPassword
  let replace: () -> Void
  let delete: () -> Void
  @State private var isAsking = false
  var body: some View {
    LabeledContent {
      Button("Replace…", action: replace).accessibilityLabel("Replace \(saved.label)…")
      Button("Delete…") { isAsking = true }.accessibilityLabel("Delete \(saved.label)…")
    } label: {
      Text(saved.name)
      Text(saved.place.title)
    }
    .confirmationDialog("Delete your \(saved.label)?", isPresented: $isAsking) {
      Button("Delete", role: .destructive, action: delete)
    } message: {
      Text("It is removed from the Keychain. Your account at \(saved.place.title) stays as it is.")
    }
  }
}
struct PasswordSheet: View {
  private enum Kind { case site, app }
  let old: SavedPassword?
  /// Gives what went wrong, or nil once it is saved.
  let save: (SavedPassword, String) -> String?
  @Environment(\.dismiss) private var dismiss
  @State private var kind: Kind
  @State private var name: String
  @State private var address: String
  @State private var app: SavedPassword.Place?
  @State private var password = ""
  @State private var problem = ""
  @State private var isChoosing = false
  init(old: SavedPassword?, save: @escaping (SavedPassword, String) -> String?) {
    (self.old, self.save) = (old, save)
    _name = State(initialValue: old?.name ?? "")
    switch old?.place {
    case .app?:
      (_kind, _address, _app) = (State(initialValue: .app), State(initialValue: ""), State(initialValue: old?.place))
    case .site(let address)?:
      (_kind, _address, _app) = (State(initialValue: .site), State(initialValue: address), State(initialValue: nil))
    case nil:
      (_kind, _address, _app) = (State(initialValue: .site), State(initialValue: ""), State(initialValue: nil))
    }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text(old == nil ? "Save a password" : "Replace your \(old?.label ?? "password")").font(.title2.bold())
      Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 12) {
        GridRow {
          Text("Name").gridColumnAlignment(.trailing)
          TextField("Name", text: $name, prompt: Text("GitHub"))
        }
        GridRow {
          Text("For")
          Picker("For", selection: $kind) {
            Text("A website").tag(Kind.site)
            Text("An app").tag(Kind.app)
          }
          .pickerStyle(.segmented).fixedSize()
        }
        GridRow {
          Text(kind == .site ? "Address" : "App")
          if kind == .site {
            TextField("Address", text: $address, prompt: Text("github.com"))
          } else {
            HStack {
              if let app { Text(app.title).lineLimit(1) }
              Button(app == nil ? "Choose App…" : "Change…") { isChoosing = true }
            }
          }
        }
        GridRow {
          Text("Password")
          SecureField("Password", text: $password, prompt: Text(old == nil ? "Password" : "New password"))
        }
      }
      .labelsHidden().textFieldStyle(.roundedBorder)
      Text(
        kind == .site
          ? "Use the address of the page with the password box. For Google, that is accounts.google.com. Swoop types it on that exact address and no other."
          : "Swoop types it in this app and no other.")
        .font(.callout).fixedSize(horizontal: false, vertical: true)
      if !problem.isEmpty {
        Label(problem, systemImage: "exclamationmark.triangle").fixedSize(horizontal: false, vertical: true)
      }
      HStack {
        Spacer()
        Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
        Button(old == nil ? "Save" : "Replace", action: finish).keyboardShortcut(.defaultAction)
      }
    }
    .padding(24).frame(width: 440)
    .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.application]) { choose($0) }
    .fileDialogDefaultDirectory(URL(filePath: "/Applications"))
    .onDisappear { password = "" }
  }
  private func choose(_ result: Result<URL, any Error>) {
    guard case .success(let url) = result else { return }
    do {
      app = try PasswordStore.place(of: url)
      problem = ""
      if name.isEmpty { name = app?.title ?? "" }
    } catch { problem = error.localizedDescription }
  }
  private func finish() {
    if let wrong = SavedPassword.problem(name: name, password: password) { return problem = wrong }
    let place: SavedPassword.Place
    switch kind {
    case .site:
      guard let site = SavedPassword.site(address) else { return problem = "Enter the address of the sign-in page, such as github.com. It has to be an encrypted page (https)." }
      place = .site(site)
    case .app:
      guard let app else { return problem = "Choose the app it belongs to." }
      place = app
    }
    let saved = SavedPassword(id: old?.id ?? UUID(), name: name.trimmingCharacters(in: .whitespaces), place: place)
    if let wrong = save(saved, password) { return problem = wrong }
    dismiss()
  }
}
