import CoreLocation
import MapKit
import SwiftUI

/// Where home is, so nothing rings on Shabbos or Yom Tov. A town is enough, so the phone's own location is never asked for.
struct HomeView: View {
  private struct Town: Identifiable, Equatable, Sendable {
    var id: String { name }
    var name: String
    var latitude, longitude: Double
    var inIsrael: Bool
  }
  private enum Search: Equatable { case idle, looking, found([Town]), failed }

  @Environment(TimerStore.self) private var store
  @State private var query = ""
  @State private var search = Search.idle
  @State private var current: String?
  @State private var busy = false
  @State private var problem: String?

  var body: some View {
    List {
      if let home = store.home {
        Section {
          LabeledContent("Home", value: current ?? "Set")
          Toggle("One day of Yom Tov (Israel)", isOn: Binding { home.oneDayYomTov } set: { on in
            save(.init(latitude: home.latitude, longitude: home.longitude, oneDayYomTov: on))
          })
          .tint(.flame)
        } footer: {
          Text("A timer that would ring on Shabbos or Yom Tov won’t start.")
        }
      }
      Section {
        TextField("Town or ZIP code", text: $query).autocorrectionDisabled().submitLabel(.search)
        switch search {
        case .idle: EmptyView()
        case .looking: ProgressView().frame(maxWidth: .infinity)
        case .failed: Text("Search isn’t working. Check your signal and try again.").foregroundStyle(.secondary)
        case .found(let towns):
          if towns.isEmpty { Text("No town by that name.").foregroundStyle(.secondary) }
          ForEach(towns) { town in
            Button { save(.init(latitude: town.latitude, longitude: town.longitude, oneDayYomTov: town.inIsrael), picked: true) } label: {
              Text(town.name).foregroundStyle(Color.primary).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
            }
          }
        }
      } header: {
        Text(store.home == nil ? "Where is home?" : "Moved?")
      } footer: {
        if store.home == nil { Text("Then a timer that would ring on Shabbos or Yom Tov won’t start\(store.isSignedIn ? ", for anyone in the household" : "").") }
      }
      if let problem { Text(problem).foregroundStyle(.red) }
    }
    .disabled(busy)
    .navigationTitle("Shabbos and Yom Tov").navigationBarTitleDisplayMode(.inline)
    .task(id: query) { await look() }
    .task(id: store.home) { await nameHome() }
    .sensoryFeedback(.success, trigger: store.home)
  }

  private func save(_ home: TimerStore.Home, picked: Bool = false) {
    (busy, problem) = (true, nil)
    Task {
      do {
        try await store.setHome(home)
        if picked { (query, search) = ("", .idle) }
      } catch { problem = error.localizedDescription }
      busy = false
    }
  }

  private func look() async {
    let text = query.trimmingCharacters(in: .whitespaces)
    guard text.count > 1 else { return search = .idle }
    // Wait for a pause in typing.
    guard (try? await Task.sleep(for: .milliseconds(350))) != nil else { return }
    if search == .idle { search = .looking }
    let request = MKLocalSearch.Request()
    request.naturalLanguageQuery = text
    request.resultTypes = .address
    do {
      let items = try await MKLocalSearch(request: request).start().mapItems
      guard !Task.isCancelled else { return }
      var seen = Set<String>()
      search = .found(items.compactMap { item in
        guard let name = Self.name(item), seen.insert(name).inserted else { return nil }
        let place = item.location.coordinate
        return Town(name: name, latitude: place.latitude, longitude: place.longitude, inIsrael: item.addressRepresentations?.region?.identifier == "IL")
      })
    } catch {
      guard !Task.isCancelled else { return }
      search = (error as? MKError)?.code == .placemarkNotFound ? .found([]) : .failed
    }
  }

  private func nameHome() async {
    current = nil
    guard let home = store.home,
      let request = MKReverseGeocodingRequest(location: CLLocation(latitude: home.latitude, longitude: home.longitude))
    else { return }
    current = (try? await request.mapItems)?.first.flatMap(Self.name)
  }

  private static func name(_ item: MKMapItem) -> String? {
    item.addressRepresentations?.cityWithContext(.full) ?? item.name
  }
}
