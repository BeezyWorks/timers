import SwiftUI

struct HouseholdView: View {
  @Environment(Account.self) private var account
  @State private var invite: Invite?
  @State private var code = ""
  @State private var problem: String?
  @State private var confirmLeave = false
  @State private var busy = false

  var body: some View {
    @Bindable var account = account
    NavigationStack {
      List {
        if let me = account.me {
          Section {
            ForEach(me.household.members) { member in
              Label(member.id == me.user.id ? "\(member.name) (you)" : member.name, systemImage: "person.fill")
            }
            if let invite {
              ShareLink(item: invite.url, message: Text("Join my household in Timers. This link works once, for a week.")) {
                Label("Send the invite", systemImage: "square.and.arrow.up")
              }
              LabeledContent("Or read out this code") { Text(invite.code).monospaced().textSelection(.enabled) }
            } else {
              Button("Invite someone", systemImage: "person.badge.plus") { run { invite = try await account.newInvite() } }
            }
          } header: {
            Text("Household")
          } footer: {
            Text("People here can push timers to each other and see the ones that aren’t private.")
          }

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
          }
        }
        if let problem { Text(problem).foregroundStyle(.red) }
      }
      .navigationTitle("Timers")
      .disabled(busy)
      .task { await reload() }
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
      .sheet(item: $account.invite) { code in JoinView(code: code) }
      .onChange(of: account.me?.household.id) { (invite, code) = (nil, "") }
    }
  }

  private func reload() async {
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
      Image(systemName: "house.fill").font(.largeTitle).foregroundStyle(.tint).accessibilityHidden(true)
      if let preview {
        if preview.alreadyMember {
          Text("You’re already in this household.").font(.title2.bold())
        } else {
          Text("Join \(preview.invitedBy)’s household?").font(.title2.bold())
          if !preview.leaving.isEmpty {
            Text("You’ll leave your household with \(preview.leaving.formatted(.list(type: .and))).").foregroundStyle(.secondary)
          }
          Button { join() } label: { Text("Join").frame(maxWidth: .infinity) }
            .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.large).disabled(busy)
        }
      } else if problem == nil {
        ProgressView()
      }
      if let problem { Text(problem).foregroundStyle(.red) }
      Button(preview?.alreadyMember == false ? "Not now" : "Close") { dismiss() }
    }
    .multilineTextAlignment(.center).padding(28).frame(maxWidth: 420)
    .presentationDetents([.medium])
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
