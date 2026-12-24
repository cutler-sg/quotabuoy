import AppIntents
import SwiftUI
import WidgetKit

struct WindowChoice: AppEntity {
  static var typeDisplayRepresentation: TypeDisplayRepresentation { "Quota window" }
  static var defaultQuery: WindowQuery { WindowQuery() }
  let id: String
  let name: String
  var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct WindowQuery: EntityQuery {
  func suggestedEntities() async throws -> [WindowChoice] {
    let snapshot = Storage.read(), options = Storage.options
    return snapshot.readings.map {
      WindowChoice(
        id: $0.id, name: "\(snapshot.title($0.account, options)) · \($0.limit.displayName)")
    }.sorted { $0.name < $1.name }
  }
  func entities(for identifiers: [String]) async throws -> [WindowChoice] {
    let choices = try await suggestedEntities()
    return identifiers.map { id in
      choices.first { $0.id == id } ?? WindowChoice(id: id, name: "Unavailable")
    }
  }
}

struct QuotaIntent: WidgetConfigurationIntent {
  static var title: LocalizedStringResource { "Quota windows" }
  static var description: IntentDescription {
    "Leave a position empty to show the highest usage automatically."
  }
  @Parameter(title: "First window") var first: WindowChoice?
  @Parameter(title: "Second window (medium)") var second: WindowChoice?
}

struct Entry: TimelineEntry {
  let date: Date
  let snapshot: Snapshot
  var options = DisplayOptions()
  var pins: [String?] = [nil, nil]
}

struct Provider: AppIntentTimelineProvider {
  func placeholder(in context: Context) -> Entry {
    Entry(date: .now, snapshot: .example(at: .now))
  }
  func snapshot(for configuration: QuotaIntent, in context: Context) async -> Entry {
    if context.isPreview { return placeholder(in: context) }
    return Entry(
      date: .now, snapshot: Storage.read(), options: Storage.options,
      pins: [configuration.first?.id, configuration.second?.id])
  }
  func timeline(for configuration: QuotaIntent, in context: Context) async -> Timeline<Entry> {
    let base = await snapshot(for: configuration, in: context)
    let now = base.date
    let next = now.addingTimeInterval(1800)
    let dates =
      base.snapshot.events(at: now).flatMap { event in
        event.grant == nil
          ? [event.date] : [event.date, event.date.addingTimeInterval(-base.options.lead)]
      }
      + base.snapshot.accounts.compactMap(\.fetched).flatMap {
        [$0.addingTimeInterval(base.options.freshness + 1), $0.addingTimeInterval(86400)]
      }
    let entries =
      ([now] + Set(dates.filter { $0 > now && $0 <= now.addingTimeInterval(86400) }).sorted()).map {
        Entry(
          date: $0, snapshot: base.snapshot.valid(at: $0), options: base.options, pins: base.pins)
      }
    return Timeline(entries: entries, policy: .after(next))
  }
}

struct QuotaView: View {
  @Environment(\.widgetFamily) var family
  @Environment(\.colorScheme) var scheme
  let entry: Entry
  var body: some View {
    let slots = entry.snapshot.slots(Array(entry.pins.prefix(family == .systemSmall ? 1 : 2)))
    let options = entry.options
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Text(options.remaining ? "QuotaBuoy · Remaining" : "QuotaBuoy · Used").bold()
        Spacer(minLength: 2)
        if entry.snapshot.accounts.flatMap({ $0.usage?.grants ?? [] }).contains(where: {
          $0.urgent(entry.date, lead: options.lead)
        }) {
          Image(systemName: "bell.badge.fill").foregroundStyle(.warning).accessibilityLabel(
            "Manual reset expiring")
        }
        if entry.snapshot.issue != nil
          || entry.snapshot.accounts.contains(where: { $0.issue != nil })
        {
          Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.warning)
            .accessibilityLabel("Check accounts in QuotaBuoy")
        }
      }.font(.caption)
      HStack(spacing: 16) {
        ForEach(slots.indices, id: \.self) { i in
          if let reading = slots[i] {
            Link(destination: reading.detailURL) { tile(reading) }.buttonStyle(.plain)
          } else if entry.pins[i] != nil {
            Text("Window unavailable").font(.caption).frame(maxWidth: .infinity)
          } else if i == 0 && slots.allSatisfy({ $0 == nil }) {
            Text("Open QuotaBuoy to refresh usage").font(.caption)
          }
        }
      }
    }.lineLimit(1).minimumScaleFactor(0.72).containerBackground(.background, for: .widget)
  }

  private func tile(_ reading: Reading) -> some View {
    let account = reading.account
    let limit = reading.limit
    let options = entry.options
    let fresh = account.fresh(entry.date, options)
    let color = Account.dialColor(account.provider, dark: scheme == .dark)
    return VStack(alignment: .leading, spacing: 5) {
      HStack(spacing: 4) {
        ProviderMark(provider: account.provider).frame(width: 15, height: 15)
        Text(account.title)
        if entry.snapshot.accounts.filter({ $0.provider == account.provider }).count > 1 {
          Text(entry.snapshot.nickname(account, options)).foregroundStyle(.secondary)
        }
      }.font(.caption.bold())
      HStack(alignment: .firstTextBaseline, spacing: 4) {
        Text(options.remaining ? limit.remainingPercent : limit.percent).font(
          .title.bold().monospacedDigit()
        ).foregroundStyle(limit.critical(entry.date) ? Color.critical : Color.primary)
        Spacer(minLength: 0)
        if fresh, limit.risk(at: entry.date, options: options) != nil {
          Image(systemName: "chart.line.uptrend.xyaxis").foregroundStyle(.warning)
            .accessibilityLabel("May run out before reset")
        }
      }
      Meter(
        limit: limit, remaining: options.remaining, tint: color,
        marker: fresh ? limit.marker(at: entry.date, options: options) : nil)
      Text(limit.displayName).font(.caption)
      HStack(spacing: 3) {
        if let reset = limit.reset {
          Image(systemName: "clock")
          if reset > entry.date { Text(reset, style: .relative) } else { Text("Reset due") }
        }
        Spacer(minLength: 1)
        if let date = account.fetched {
          if !fresh { Text("Cached").foregroundStyle(.warning) }
          Text(date, style: .time)
        }
      }.font(.caption2).foregroundStyle(.secondary)
    }.frame(maxWidth: .infinity, alignment: .leading)
  }
}

@main struct QuotaWidget: Widget {
  var body: some WidgetConfiguration {
    AppIntentConfiguration(kind: "QuotaBuoy", intent: QuotaIntent.self, provider: Provider()) {
      QuotaView(entry: $0)
    }
    .configurationDisplayName("Quota windows")
    .description("Pin specific windows or track the accounts closest to a limit.")
    .supportedFamilies([.systemSmall, .systemMedium])
  }
}
