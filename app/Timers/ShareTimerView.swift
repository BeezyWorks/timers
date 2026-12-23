import CoreImage.CIFilterBuiltins
import SwiftUI
import UIKit

/// One timer, for someone outside the household: a code to scan, or a link to send.
struct ShareTimerView: View {
  @Environment(TimerStore.self) private var store
  @Environment(Account.self) private var account
  @Environment(\.dismiss) private var dismiss
  var id: String
  @State private var link: URL?
  @State private var problem: String?

  var body: some View {
    NavigationStack {
      Group {
        if account.me == nil {
          List {
            Section { SignInView() } footer: { Text("A link needs an account to come from. Whoever opens it doesn’t need one.") }
          }
        } else { content }
      }
      .navigationTitle("Share timer").navigationBarTitleDisplayMode(.inline)
      .toolbar { CloseButton { dismiss() } }
    }
    .task(id: account.me?.user.id) { await load() }
  }

  private var content: some View {
    ScrollView {
      VStack(spacing: 22) {
        if let timer = store.timer(id) { Text(timer.title).font(.title2.bold()) }
        if let link {
          if let code = Self.code(link) {
            Image(uiImage: code).interpolation(.none).resizable().scaledToFit().padding(18)
              .background(.white, in: .rect(cornerRadius: 28, style: .continuous)).frame(maxWidth: 260)
              .accessibilityLabel("QR code for this timer’s link")
          }
          ShareLink(item: link) { Label("Send link", systemImage: "square.and.arrow.up") }.buttonStyle(WideButton.main)
          Text("It rings for whoever opens the link, until the timer is over. They get your changes, but can’t change it.")
            .foregroundStyle(.secondary)
        } else if let problem {
          Text(problem).foregroundStyle(.red)
          Button("Try again") { Task { await load() } }.buttonStyle(WideButton.quiet)
        } else {
          ProgressView().frame(height: 260)
        }
      }
      .multilineTextAlignment(.center).padding(24).frame(maxWidth: 420).frame(maxWidth: .infinity)
    }
  }

  private func load() async {
    guard account.me != nil, link == nil else { return }
    problem = nil
    do { link = try await store.link(for: id) } catch is CancellationError {} catch { problem = error.localizedDescription }
  }

  private static func code(_ url: URL) -> UIImage? {
    let filter = CIFilter.qrCodeGenerator()
    // Capitals alone make a simpler code, but a path's capitals matter, so the link goes in as it is.
    filter.message = Data(url.absoluteString.utf8)
    guard let image = filter.outputImage, let drawn = CIContext().createCGImage(image, from: image.extent) else { return nil }
    return UIImage(cgImage: drawn)
  }
}

/// Someone's link was opened: says whose timer it is before it rings here.
struct OpenedLinkView: View {
  @Environment(TimerStore.self) private var store
  @Environment(\.dismiss) private var dismiss
  var code: String
  @State private var shared: SharedTimer?
  @State private var problem: String?
  @State private var busy = false

  var body: some View {
    VStack(spacing: 16) {
      if let shared {
        let timer = HouseTimer(shared)
        Text("\(shared.from) shared a timer").foregroundStyle(.secondary)
        BigRing(timer: timer).frame(maxWidth: 230)
        if store.timer(timer.id)?.rings == true {
          Text("It’s already set to ring here.")
        } else if !timer.isOver() {
          Button { join() } label: { Text("Ring on this \(UIDevice.current.model)").frame(maxWidth: .infinity) }
            .buttonStyle(WideButton.main).disabled(busy)
        }
      } else if problem == nil { ProgressView() }
      if let problem { Text(problem).foregroundStyle(.red) }
      Button(shared == nil ? "Close" : "Not now") { dismiss() }.frame(minHeight: 44)
    }
    .multilineTextAlignment(.center).padding(28).frame(maxWidth: 420)
    .presentationDetents([.medium, .large])
    .task { do { shared = try await GuestLink.look(code) } catch { problem = error.localizedDescription } }
  }

  private func join() {
    busy = true
    problem = nil
    Task {
      do {
        try await store.join(code)
        dismiss()
      } catch { problem = error.localizedDescription }
      busy = false
    }
  }
}
