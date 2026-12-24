import Charts
import SwiftUI

struct Burndown: View {
  let account: Account
  let limit: WindowLimit
  let demo: Bool
  let now: Date
  let options: DisplayOptions
  @State var days = 0
  @Environment(\.colorScheme) private var scheme
  @State private var history: [Sample] = []
  @State private var loadFailed = false
  @State private var loaded = false
  @State private var cursor: Date?
  @State private var explain = false

  private var cycle: ClosedRange<Date>? {
    guard days == 0, account.fresh(now, options) else { return nil }
    return limit.cycle(at: now)
  }
  private var range: ClosedRange<Date> {
    cycle ?? now.addingTimeInterval(-Double(days == 0 ? 7 : days) * 86400)...now
  }
  private var samples: [Sample] {
    guard demo else { return history }
    let end = account.fetched ?? now
    let step = end.timeIntervalSince(range.lowerBound) / 48
    return (0...48).map { n in
      let used = limit.used * (Double(n) / 48 + sin(Double(n) * 0.4) * 0.018)
      return Sample(
        date: range.lowerBound.addingTimeInterval(Double(n) * step),
        used: n == 48 ? limit.used : max(0, used), reset: limit.reset)
    }
  }

  private func value(_ used: Double) -> Double { options.remaining ? max(0, 100 - used) : used }

  var body: some View {
    let rows = samples
    let events = zip(rows, rows.dropFirst()).compactMap { $1.early(after: $0) ? $1 : nil }
    let risk = cycle == nil ? nil : limit.risk(at: now, options: options)
    VStack(alignment: .leading, spacing: 7) {
      Divider()
      HStack {
        Text(limit.displayName).font(.callout.weight(.semibold)).lineLimit(2)
        Spacer()
        Segments(
          name: "Range",
          options: (account.fresh(now, options) && limit.cycle(at: now) != nil
            ? [(0, "Cycle", 42)] : []) + [1, 7, 30, 90].map { ($0, "\($0)d", 34) },
          selection: Binding(get: { days == 0 && cycle == nil ? 7 : days }, set: { days = $0 }))
      }
      if let cycle {
        HStack(alignment: .firstTextBaseline) {
          Text(options.remaining ? limit.remainingPercent : limit.percent).font(
            .title.weight(.semibold))
          Text(options.remaining ? "left" : "used")
          Spacer()
          Text("Resets " + cycle.upperBound.formatted(.dateTime.weekday().hour().minute()))
        }
      }
      if rows.count < 2 {
        Text(
          loadFailed
            ? "History unavailable" : loaded || demo ? "Waiting for a second measurement" : " "
        ).foregroundStyle(.secondary)
      } else {
        plot(rows, events, risk)
        HStack(spacing: 10) {
          if cycle != nil {
            legend("Measured", Account.dialColor(account.provider, dark: scheme == .dark))
            legend("Even pace", .secondary, StrokeStyle(lineWidth: 1, dash: [2, 4]))
            if risk != nil {
              legend("Estimate", .warning, StrokeStyle(lineWidth: 2, dash: [5, 4]))
            }
          } else {
            Text(options.remaining ? "Remaining" : "Used").bold()
          }
          Spacer()
        }
        if let cursor,
          let point = rows.min(by: {
            abs($0.date.timeIntervalSince(cursor)) < abs($1.date.timeIntervalSince(cursor))
          })
        {
          Text(
            point.date.formatted(date: .abbreviated, time: .shortened) + " · "
              + value(point.used).formatted(.number.precision(.fractionLength(0...1))) + "%"
          ).monospacedDigit()
        }
        if let event = events.last {
          Text(
            "\(events.count) possible early reset\(events.count == 1 ? "" : "s") · latest \(event.date.formatted(date:.abbreviated,time:.shortened))"
          ).foregroundStyle(.warning)
        }
      }
      if let risk, let reset = limit.reset {
        Divider()
        Text("May run out around " + risk.rounded.formatted(.dateTime.weekday().hour().minute()))
          .font(.callout.bold())
        let unit: Double = reset.timeIntervalSince(now) >= 86400 ? 86400 : 3600
        let budget = (100 - limit.used) * unit / reset.timeIntervalSince(now)
        Text(
          "To last until reset, average "
            + budget.formatted(.number.precision(.fractionLength(0...2)))
            + " percentage points per " + (unit == 86400 ? "day" : "hour") + " or less."
        ).fixedSize(horizontal: false, vertical: true)
        DisclosureGroup("How this was estimated", isExpanded: $explain) {
          Text(
            "Usage rose " + risk.consumed.formatted(.number.precision(.fractionLength(0...1)))
              + " points in "
              + Duration.seconds(risk.observed).formatted(
                .units(allowed: [.hours, .minutes], width: .narrow))
              + ". The estimate uses the slower of that pace and the recent half of the period."
          ).fixedSize(horizontal: false, vertical: true)
        }
      } else if options.estimates && !account.fresh(now, options) {
        Text("Estimate paused until the next fresh reading.").foregroundStyle(.secondary)
      }
    }.font(.caption).padding(.vertical, 6)
      .onChange(of: account.fresh(now, options) && limit.cycle(at: now) != nil, initial: true) {
        _, available in
        if !available && days == 0 { days = 7 }
      }
      .task(
        id: "\(account.id)-\(limit.label)-\(days)-\(account.fetched?.timeIntervalSince1970 ?? 0)"
      ) {
        cursor = nil
        guard !demo else { return }
        do {
          let rows = try await History.shared.samples(
            account.id, limit.label, since: range.lowerBound)
          guard !Task.isCancelled else { return }
          history = rows
          loaded = true
          loadFailed = false
        } catch {
          if !Task.isCancelled {
            loadFailed = true
            history = []
          }
        }
      }
  }

  private func legend(
    _ name: String, _ color: Color, _ stroke: StrokeStyle = StrokeStyle(lineWidth: 2)
  ) -> some View {
    HStack(spacing: 4) {
      Path { path in
        path.move(to: CGPoint(x: 0, y: 4))
        path.addLine(to: CGPoint(x: 18, y: 4))
      }.stroke(color, style: stroke).frame(width: 18, height: 8).accessibilityHidden(true)
      Text(name).foregroundStyle(.primary.opacity(0.8))
    }
  }

  private func plot(_ rows: [Sample], _ events: [Sample], _ risk: Pace?) -> some View {
    let tint = Account.dialColor(account.provider, dark: scheme == .dark)
    var segment = 0
    let series = rows.indices.map { i in
      if i > 0
        && (!demo
          && rows[i].date.timeIntervalSince(rows[i - 1].date) > max(1800, options.interval * 2.5)
          || rows[i].used < rows[i - 1].used)
      {
        segment += 1
      }
      return segment
    }
    let isolated = rows.indices.filter { i in
      (i == 0 || series[i - 1] != series[i]) && (i == rows.count - 1 || series[i + 1] != series[i])
    }
    let point =
      cursor.flatMap { date in
        rows.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
      } ?? rows.last
    return Chart {
      if let cycle {
        ForEach([cycle.lowerBound, cycle.upperBound], id: \.self) { date in
          LineMark(
            x: .value("Time", date), y: .value("Quota", value(date == cycle.lowerBound ? 0 : 100)),
            series: .value("Line", -1)
          ).foregroundStyle(.secondary).lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 4]))
        }
      }
      ForEach(Array(rows.enumerated()), id: \.element.id) { index, sample in
        LineMark(
          x: .value("Time", sample.date), y: .value("Quota", value(sample.used)),
          series: .value("Line", series[index])
        ).foregroundStyle(tint)
      }
      ForEach(isolated, id: \.self) { i in
        PointMark(x: .value("Time", rows[i].date), y: .value("Quota", value(rows[i].used)))
          .symbolSize(10).foregroundStyle(tint)
      }
      if let risk, let last = rows.last {
        ForEach([last.date, risk.exhaustion], id: \.self) { date in
          LineMark(
            x: .value("Time", date), y: .value("Quota", value(date == last.date ? last.used : 100)),
            series: .value("Line", -2)
          ).foregroundStyle(.warning).lineStyle(StrokeStyle(lineWidth: 2, dash: [5, 4]))
        }
      }
      if let point {
        PointMark(x: .value("Time", point.date), y: .value("Quota", value(point.used)))
          .foregroundStyle(tint).symbolSize(32)
      }
      ForEach(events) { event in
        RuleMark(x: .value("Possible early reset", event.date)).foregroundStyle(.warning).lineStyle(
          StrokeStyle(dash: [3, 3]))
      }
    }.chartXScale(domain: range).chartYScale(domain: 0...100).chartYAxis {
      AxisMarks(values: [0, 50, 100]) { tick in
        AxisGridLine()
        AxisValueLabel { Text("\(tick.as(Int.self) ?? 0)%") }
      }
    }.frame(height: 130).chartXSelection(value: $cursor)
  }
}
