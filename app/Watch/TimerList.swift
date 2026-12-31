import SwiftUI

struct TimerList: View {
  @Environment(WatchModel.self) private var model
  private enum Screen: Hashable { case new, custom, timer(String) }
  @State private var path: [Screen] = shows("-dial") ? [.custom] : shows("-new") ? [.new] : []

  static func shows(_ argument: String) -> Bool { ProcessInfo.processInfo.arguments.contains(argument) }

  var body: some View {
    NavigationStack(path: $path) {
      TimelineView(.periodic(from: .now, by: 1)) { time in
        let ringing = model.board.items.first { $0.isOver(at: time.date) && $0.end! > time.date.addingTimeInterval(-3600) }
        let idle = model.board.items.allSatisfy { $0.isOver(at: time.date) }
        Group {
          if let ringing { Ringing(item: ringing) } else if idle { StartPad { path.append(.custom) } } else { list(time.date) }
        }
        .toolbar {
          if ringing == nil, !idle {
            ToolbarItem(placement: .topBarLeading) {
              Button("New timer", systemImage: "plus") { path = [.new] }
                .labelStyle(.iconOnly).buttonStyle(.borderedProminent).buttonBorderShape(.circle).tint(.alarm).foregroundStyle(.black)
            }
          }
        }
      }
      .navigationDestination(for: Screen.self) { screen in
        switch screen {
        case .new: StartPad { path.append(.custom) }
        case .custom: CustomTime()
        case .timer(let id): Manage(id: id)
        }
      }
    }
    .overlay { if let start = model.starting { Starting(start: start) } }
    // Behind the cover, so it lifts to show the new timer. After a failure the chosen time is still there.
    .onChange(of: model.starting?.begun) { if model.starting?.begun == true { path = [] } }
    .alert(model.problem ?? "", isPresented: Binding { model.problem != nil } set: { if !$0 { model.problem = nil } }) {
      Button("OK") {}
    }
  }

  private func list(_ now: Date) -> some View {
    List {
      ForEach(model.board.items.filter { !$0.isOver(at: now) }) { item in
        HStack {
          Button { path = [.timer(item.id)] } label: {
            VStack(alignment: .leading, spacing: 0) {
              Text(WatchTime.clock(item.remaining(at: now)))
                .font(.system(size: 34, weight: .light)).monospacedDigit().minimumScaleFactor(0.6)
                .foregroundStyle(item.end == nil ? .secondary : .primary)
              HStack(spacing: 5) {
                Text(item.title).lineLimit(1)
                ForEach(item.others, id: \.self) { Initial(name: $0) }
              }
              .font(.footnote)
            }
            .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
          }
          .accessibilityLabel("\(item.title), \(WatchTime.short(item.remaining(at: now))) left\(item.end == nil ? ", paused" : "")")
          Button { model.ask(item.end == nil ? .resume(item.id) : .pause(item.id)) } label: {
            Gauge(fraction: item.fraction(at: now), paused: item.end == nil).frame(width: 46, height: 46)
          }
          .accessibilityLabel(item.end == nil ? "Resume \(item.title)" : "Pause \(item.title)")
        }
        .buttonStyle(.plain)
      }
    }
  }
}

struct Initial: View {
  var name: String
  var body: some View {
    Text(name.prefix(1)).font(.system(size: 10, weight: .bold)).foregroundStyle(.black)
      .frame(width: 17, height: 17).background(.alarm, in: .circle).accessibilityLabel("Also rings for \(name)")
  }
}

struct Gauge: View {
  var fraction: Double
  var paused: Bool
  var body: some View {
    ZStack {
      Circle().stroke(.white.opacity(0.15), lineWidth: 4)
      Circle().trim(from: 0, to: fraction).stroke(paused ? Color.gray : .alarm, style: .init(lineWidth: 4, lineCap: .round))
        .rotationEffect(.degrees(-90)).scaleEffect(x: -1)
      Image(systemName: paused ? "play.fill" : "pause.fill").font(.system(size: 16)).foregroundStyle(.alarm)
    }
    .padding(3).contentShape(.circle)
  }
}

extension ShapeStyle where Self == Color {
  static var alarm: Color { Color.alarm }
}

/// One timer: more or less time, or end it.
struct Manage: View {
  @Environment(WatchModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var asking = false
  var id: String

  var body: some View {
    TimelineView(.periodic(from: .now, by: 1)) { time in
      if let item = model.board.items.first(where: { $0.id == id }) {
        ScrollView {
          VStack(spacing: 8) {
            Text(WatchTime.clock(item.remaining(at: time.date))).font(.system(size: 44, weight: .light)).monospacedDigit()
            if !item.others.isEmpty {
              Text("Also rings for \(item.others.formatted(.list(type: .and)))").font(.footnote).foregroundStyle(.secondary)
            }
            HStack {
              Button("−1 min") { model.ask(.add(id, -60)) }.disabled(item.remaining(at: time.date) < 61)
              Button("+1 min") { model.ask(.add(id, 60)) }
            }
            Button(item.others.isEmpty ? "Cancel timer" : "Cancel for everyone", role: .destructive) {
              if item.others.isEmpty { end() } else { asking = true }
            }
          }
          .disabled(model.busy)
        }
        .navigationTitle(item.title)
        .confirmationDialog("End it for \(item.others.formatted(.list(type: .and))) too?", isPresented: $asking, titleVisibility: .visible) {
          Button("Cancel for everyone", role: .destructive, action: end)
        }
      } else {
        Text("That timer is over.").onAppear { dismiss() }
      }
    }
  }
  private func end() { model.ask(.cancel(id)) { dismiss() } }
}

/// Shown when the app is open. Otherwise the watch shows Apple's own alarm: `WristAlarm`'s, or one passed on from the phone.
struct Ringing: View {
  @Environment(WatchModel.self) private var model
  var item: WatchBoard.Item

  var body: some View {
    ScrollView {
      VStack(spacing: 7) {
        Text(item.title).font(.title2.bold()).lineLimit(2).minimumScaleFactor(0.7).multilineTextAlignment(.center)
        if !item.others.isEmpty { Text("Also ringing for \(item.others.formatted(.list(type: .and)))").font(.footnote) }
        Button { model.stop(item) } label: { big(item.others.isEmpty ? "Stop" : "Stop mine").foregroundStyle(.alarm).background(.black, in: .capsule) }
        if !item.others.isEmpty {
          Button { model.ask(.cancel(item.id)) } label: { big("Stop all").background(.black.opacity(0.15), in: .capsule) }
        }
        Button { model.ask(.add(item.id, 60)) } label: { Text("+1 min").font(.footnote.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 34).contentShape(.rect) }
      }
      .buttonStyle(.plain).foregroundStyle(.black).disabled(model.busy)
    }
    .containerBackground(Color.alarm, for: .navigation)
    .background(Color.alarm.ignoresSafeArea())
  }
  private func big(_ text: String) -> some View { Text(text).font(.headline).frame(maxWidth: .infinity, minHeight: 44) }
}
