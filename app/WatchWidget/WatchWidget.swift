import SwiftUI
import WidgetKit

@main
struct WatchWidgets: WidgetBundle {
  var body: some Widget { NextTimer() }
}

struct NextTimer: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "next", provider: Provider()) { entry in
      Face(entry: entry).containerBackground(.clear, for: .widget)
    }
    .configurationDisplayName("Next timer")
    .description("The timer that rings next.")
    .pushHandler(FacePush.self)
    .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryRectangular, .accessoryInline])
  }
}

/// The server pushes to the complication when a timer changes, so it is right even if the phone's app never woke.
struct FacePush: WidgetPushHandler {
  func pushTokenDidChange(_ info: WidgetPushInfo, widgets: [WidgetInfo]) {
    Task { await WatchServer.register(info.token) }
  }
}

struct Entry: TimelineEntry {
  var date: Date
  var item: WatchBoard.Item?
}

struct Provider: TimelineProvider {
  func placeholder(in context: Context) -> Entry { sample }
  func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
    completion(context.isPreview ? sample : entries()[0])
  }
  func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
    nonisolated(unsafe) let completion = completion
    let family = context.family
    Task {
      // If the app just saved the timers, that is why this runs. Otherwise it is most likely a push.
      if WatchBoard.savedAt.timeIntervalSinceNow < -3, let fresh = await WatchServer.items() {
        var board = WatchBoard.saved
        board.items = fresh.map { item in
          var item = item
          item.others = board.items.first { $0.id == item.id }?.others ?? []
          return item
        }
        WatchBoard.saved = board
      }
      // Only the round face needs its minutes spelled out.
      let ticks = family == .accessoryCircular ? minutes() : []
      completion(Timeline(entries: entries(ticks), policy: .after(.now + Self.recheck)))
    }
  }

  private var sample: Entry {
    .init(date: .now, item: .init(id: "", title: "Rice", total: 1080, end: .now.addingTimeInterval(252), left: 0, others: []))
  }

  /// How far ahead the minutes are laid out. A longer timer gets the rest when the timeline reloads.
  private static let reach: TimeInterval = 4 * 3600

  /// watchOS may hold back or drop a push, so ask again now and then anyway.
  private static let recheck: TimeInterval = 30 * 60

  /// When the hours and minutes on the round face change, until the last hour, which counts down by itself.
  private func minutes() -> [Date] {
    let now = Date.now, limit = now + Self.reach
    var dates: [Date] = [], from = now
    for end in WatchBoard.saved.items.compactMap(\.end).filter({ $0 > now }).sorted() {
      // 1:23 lasts from 1:23:59 left to 1:23:00 left, and 59:59 is where the seconds take over.
      var at = end - 3599
      while at > from {
        if at <= limit { dates.append(at) }
        at -= 60
      }
      from = end
    }
    return dates
  }

  /// One for now, one for each time a timer ends and the next takes its place, and any extra. The rest counts down by itself.
  private func entries(_ extra: [Date] = []) -> [Entry] {
    let items = WatchBoard.saved.items
    let moments = [Date.now] + (items.compactMap(\.end).filter { $0 > .now } + extra).sorted()
    return moments.map { at in
      Entry(date: at, item: items.filter { ($0.end ?? .distantPast) > at }.min { $0.end! < $1.end! } ?? items.first { $0.end == nil })
    }
  }
}

struct Face: View {
  @Environment(\.widgetFamily) private var family
  var entry: Entry

  var body: some View {
    switch family {
    case .accessoryInline:
      if let item = entry.item { Label { remaining(item) } icon: { Image(.mark) } } else { Label("Timers", image: .mark) }
    case .accessoryRectangular:
      if let item = entry.item {
        VStack(alignment: .leading, spacing: 0) {
          Text(item.title).font(.headline).widgetAccentable().lineLimit(1)
          remaining(item).font(.system(size: 28, weight: .light))
          bar(item)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      } else { HStack(spacing: 6) {
          mark(22)
          Text("No timers").font(.headline)
        } }
    case .accessoryCorner:
      mark(26)
        .widgetLabel { if let item = entry.item { remaining(item) } else { Text("Timers") } }
    default:
      if let item = entry.item {
        ZStack {
          bar(item).progressViewStyle(.circular).tint(orange)
          Group {
            // With the seconds too it doesn't fit in the ring.
            if let long = WatchTime.hours(item.remaining(at: entry.date)) { Text(long).monospacedDigit() } else { remaining(item) }
          }
          .font(.system(size: 13, weight: .medium)).lineLimit(1).minimumScaleFactor(0.6).padding(6)
        }
      } else {
        ZStack {
          AccessoryWidgetBackground()
          mark(28)
        }
      }
    }
  }

  /// The app's logo, in whatever color the watch face gives it.
  private func mark(_ size: CGFloat) -> some View {
    Image(.mark).resizable().scaledToFit().frame(width: size, height: size).foregroundStyle(orange).widgetAccentable().accessibilityHidden(true)
  }

  private let orange = Color(red: 1, green: 0.624, blue: 0.04)

  @ViewBuilder private func remaining(_ item: WatchBoard.Item) -> some View {
    if let end = item.end, end > entry.date {
      Text(timerInterval: entry.date...end, countsDown: true).monospacedDigit().multilineTextAlignment(family == .accessoryCircular ? .center : .leading)
    } else { Text(WatchTime.clock(item.left)).monospacedDigit() }
  }

  @ViewBuilder private func bar(_ item: WatchBoard.Item) -> some View {
    if let end = item.end, end > entry.date {
      ProgressView(timerInterval: end.addingTimeInterval(-max(item.total, 1))...end, countsDown: true) {} currentValueLabel: {}.tint(orange)
    } else { ProgressView(value: item.fraction(at: entry.date)).tint(orange) }
  }
}
