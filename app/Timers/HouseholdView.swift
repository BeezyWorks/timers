import SwiftUI
import UIKit

struct HouseholdView: View {
  @Environment(Account.self) private var account
  @Environment(TimerStore.self) private var store
  @Environment(\.dismiss) private var dismiss
  @State private var invite: Invite?
  @State private var code = ""
  @State private var problem: String?
  @State private var confirmLeave = false
  @State private var confirmDelete = false
  @State private var busy = false

  var body: some View {
    NavigationStack {
      List {
        if let me = account.me { people(me) } else { Section { SignInView() } }
        timers
        if let me = account.me { rest(me) }
        Section { NavigationLink("About and privacy") { AboutView() } }
        if let problem { Text(problem).foregroundStyle(.red) }
      }
      .navigationTitle(account.me == nil ? "Settings" : "Household").navigationBarTitleDisplayMode(.inline)
      .toolbar { CloseButton { dismiss() } }
      .disabled(busy)
      .task(id: account.me?.user.id) { await reload() }
      .refreshable { await reload() }
      .confirmationDialog("Leave this household?", isPresented: $confirmLeave, titleVisibility: .visible) {
        Button("Leave", role: .destructive) {
          run {
            try await account.leaveHousehold()
            invite = nil
          }
        }
      } message: {
        Text("You’ll stop getting their timers. You’ll need a new invite to come back.")
      }
      .confirmationDialog("Delete your account?", isPresented: $confirmDelete, titleVisibility: .visible) {
        Button("Delete account", role: .destructive) { run { try await account.delete() } }
      } message: {
        Text("This deletes your Baderech account, for every Baderech app, and everything All the Timers keeps about you. Timers you started end for everyone else. It can’t be undone.")
      }
      // Waits for the sign-in, which is on this same screen.
      .sheet(item: Binding { account.me == nil ? nil : account.invite } set: { account.invite = $0 }) { JoinView(code: $0).tint(.ember) }
      .onChange(of: account.me?.household.id) { (invite, code) = (nil, "") }
    }
  }

  @ViewBuilder private func people(_ me: Me) -> some View {
    Section {
      ForEach(me.household.members) { member in
        HStack(spacing: 12) {
          Seat(name: member.name, state: .set, size: 32)
          Text(member.id == me.user.id ? "\(member.name) (you)" : member.name)
        }
      }
      if let invite {
        ShareLink(item: invite.url, message: Text("Join my household in All the Timers. This link works once, for a week.")) {
          Label("Send the invite", systemImage: "square.and.arrow.up")
        }
        LabeledContent("Or read out this code") { Text(invite.code).monospaced().textSelection(.enabled) }
      } else {
        Button("Invite someone", systemImage: "person.badge.plus") { run { invite = try await account.newInvite() } }
      }
    } header: {
      Text("People")
    } footer: {
      Text("People here can push timers to each other and see the ones that aren’t private.")
    }
  }

  @ViewBuilder private var timers: some View {
    Section("Timers") {
      NavigationLink { PresetsView() } label: { LabeledContent("Presets", value: "\(store.settings.presets.count)") }
      if !store.others.isEmpty {
        Toggle("Show new timers to the household", isOn: Binding { store.settings.sharedByDefault } set: { on in
          var settings = store.settings
          settings.sharedByDefault = on
          store.save(settings)
        })
        .tint(.flame)
      }
    }
    if account.me != nil {
      Section {
        Toggle("Ask me before pushed timers ring", isOn: Binding { store.settings.askFirst } set: { on in
          var settings = store.settings
          settings.askFirst = on
          store.save(settings)
        })
        .tint(.flame)
      } footer: {
        Text(store.settings.askFirst ? "When someone pushes you a timer, you can accept it or say no." : "When someone pushes you a timer, it rings for you.")
      }
    }
    // iPads don't vibrate.
    if UIDevice.current.userInterfaceIdiom == .phone {
      Section {
        Toggle("Vibrate only", isOn: Binding { store.vibrateOnly } set: { store.setVibrateOnly($0) }).tint(.flame)
      } footer: {
        Text("This phone vibrates without a sound.")
      }
    }
  }

  @ViewBuilder private func rest(_ me: Me) -> some View {
    Section("Have an invite?") {
      HStack {
        TextField("Code", text: $code).textInputAutocapitalization(.characters).autocorrectionDisabled().monospaced()
        Button("Join") { account.invite = Account.clean(code) }.disabled(Account.clean(code) == nil)
      }
    }
    Section("Rings on") {
      ForEach(me.devices) { device in
        LabeledContent(device.id == account.deviceID ? "This \(device.name)" : device.name) {
          if !device.canPush { Text("No push yet") }
        }
      }
    }
    Section {
      if me.household.members.count > 1 { Button("Leave household", role: .destructive) { confirmLeave = true } }
      Button("Sign out", role: .destructive) { run { await account.signOut() } }
    } footer: {
      Text("Signed out, your timers still ring on this \(UIDevice.current.model).")
    }
    Section { Button("Delete account", role: .destructive) { confirmDelete = true } }
  }

  private func reload() async {
    guard account.me != nil else { return problem = nil }
    do {
      try await account.refresh()
      problem = nil
    } catch is CancellationError {} catch let e as URLError where e.code == .cancelled {} catch {
      problem = error.localizedDescription
    }
  }

  private func run(_ work: @escaping () async throws -> Void) {
    busy = true
    problem = nil
    Task {
      do { try await work() } catch { problem = error.localizedDescription }
      busy = false
    }
  }
}

extension String: @retroactive Identifiable { public var id: String { self } }

/// Says whose household it is, and what you'd leave, before anything changes.
struct JoinView: View {
  @Environment(Account.self) private var account
  @Environment(\.dismiss) private var dismiss
  var code: String
  @State private var preview: InvitePreview?
  @State private var problem: String?
  @State private var busy = false

  var body: some View {
    VStack(spacing: 16) {
      Mark(size: 72)
      if let preview {
        if preview.alreadyMember {
          Text("You’re already in this household.").font(.title2.bold())
        } else {
          Text("Join \(preview.invitedBy)’s household?").font(.title2.bold())
          if !preview.leaving.isEmpty {
            Text("You’ll leave your household with \(preview.leaving.formatted(.list(type: .and))).").foregroundStyle(.secondary)
          }
          Button { join() } label: { Text("Join").frame(maxWidth: .infinity) }
            .buttonStyle(WideButton.main).disabled(busy)
        }
      } else if problem == nil {
        ProgressView()
      }
      if let problem { Text(problem).foregroundStyle(.red) }
      Button(preview?.alreadyMember == false ? "Not now" : "Close") { dismiss() }
    }
    .multilineTextAlignment(.center).padding(28).frame(maxWidth: 420)
    .presentationDetents([.medium, .large])
    .task {
      do { preview = try await account.preview(code) } catch { problem = error.localizedDescription }
    }
  }

  private func join() {
    busy = true
    Task {
      do {
        try await account.accept(code)
        dismiss()
      } catch { problem = error.localizedDescription }
      busy = false
    }
  }
}
