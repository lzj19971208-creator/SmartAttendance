import Foundation

// State Council notices 国办发明电〔2025〕7号 and 国办发明电〔2026〕10号.
public struct WorkPlan: Codable, Equatable {
  public static var calendar: Calendar {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Asia/Shanghai")!
    return c
  }
  static let breaks = [
    20_260_101...20_260_103, 20_260_215...20_260_223, 20_260_404...20_260_406,
    20_260_501...20_260_505,
    20_260_619...20_260_621, 20_260_925...20_260_927, 20_261_001...20_261_007,
    20_270_101...20_270_103, 20_270_205...20_270_213, 20_270_403...20_270_405,
    20_270_501...20_270_505,
    20_270_609...20_270_609, 20_270_915...20_270_915, 20_271_001...20_271_007,
  ]
  static let extra: Set<Int> = [
    20_260_104, 20_260_214, 20_260_228, 20_260_509, 20_260_920, 20_261_010,
    20_270_131, 20_270_214, 20_270_508, 20_270_926, 20_271_009,
  ]
  public var first: Date
  public var last: Date
  public var includeMakeup = false
  public var automation = false
  public init(now: Date = Date()) {
    first = Self.calendar.startOfDay(for: now)
    last = Self.calendar.date(byAdding: .day, value: 29, to: first)!
  }
  public static func key(_ date: Date) -> Int {
    let c = calendar.dateComponents([.year, .month, .day], from: date)
    return (c.year ?? 0) * 10000 + (c.month ?? 0) * 100 + (c.day ?? 0)
  }
  public var valid: Bool { Self.key(first) <= Self.key(last) }
  public static func allowedDate(_ day: Date) -> Bool {
    let n = key(day)
    return (20_260_101...20_271_231).contains(n) && !breaks.contains { $0.contains(n) }
  }
  public func contains(_ day: Date) -> Bool {
    let n = Self.key(day)
    return n >= Self.key(first) && n <= Self.key(last) && Self.allowedDate(day)
  }
  public func scheduled(_ day: Date, days: Set<Int>) -> Bool {
    guard contains(day) else { return false }
    if Self.extra.contains(Self.key(day)) { return includeMakeup }
    return days.contains(Self.calendar.component(.weekday, from: day))
  }
}

extension Policy {
  public struct Slot: Equatable {
    public let time: Date
    public let arrival: Bool
    public var id: String { "dated-\(Int(time.timeIntervalSince1970))-\(arrival ? 0 : 1)" }
  }
  private func slots(on day: Date, reminders: Bool) -> [Slot] {
    let c = WorkPlan.calendar
    let startDay = c.startOfDay(for: day)
    guard valid else { return [] }
    if let plan {
      guard plan.scheduled(startDay, days: days) else { return [] }
    } else if !WorkPlan.allowedDate(day) || !days.contains(c.component(.weekday, from: day)) {
      return []
    }
    let times = [start - (reminders ? lead : 0), end + (end < start ? 1440 : 0)]
    return times.enumerated().compactMap { index, minute in
      guard let date = c.date(byAdding: .minute, value: minute, to: startDay),
        plan?.contains(date) ?? WorkPlan.allowedDate(date)
      else { return nil }
      return Slot(time: date, arrival: index == 0)
    }
  }
  public func upcoming(after now: Date, limit: Int = 60) -> [Slot] {
    guard limit > 0, valid else { return [] }
    let c = WorkPlan.calendar
    var day = c.date(byAdding: .day, value: -1, to: c.startOfDay(for: now))!
    if let plan { day = max(day, c.startOfDay(for: plan.first)) }
    var items: [Slot] = []
    for _ in 0...735 {
      if WorkPlan.key(day) > 20_271_231
        || (plan != nil && WorkPlan.key(day) > WorkPlan.key(plan!.last))
      {
        break
      }
      items += slots(on: day, reminders: true).filter { $0.time > now }
      if items.count >= limit { break }
      day = c.date(byAdding: .day, value: 1, to: day)!
    }
    return Array(items.sorted { $0.time < $1.time }.prefix(limit))
  }
  public func due(at now: Date) -> Slot? {
    guard let plan, plan.automation, plan.contains(now),
      let yesterday = WorkPlan.calendar.date(byAdding: .day, value: -1, to: now)
    else { return nil }
    return [yesterday, now].flatMap { slots(on: $0, reminders: false) }
      .filter { (0..<300).contains(now.timeIntervalSince($0.time)) }
      .max { $0.time < $1.time }
  }
  public func datedEvent(at now: Date, inside: Bool, exiting: Bool) -> Event? {
    let c = WorkPlan.calendar
    guard valid, plan?.contains(now) ?? WorkPlan.allowedDate(now) else { return nil }
    var left = false
    for offset in [0, -1, 1, -2] {
      guard let day = c.date(byAdding: .day, value: offset, to: c.startOfDay(for: now)) else {
        continue
      }
      if let plan {
        guard plan.scheduled(day, days: days) else { continue }
      } else if !WorkPlan.allowedDate(day) || !days.contains(c.component(.weekday, from: day)) {
        continue
      }
      let delta = now.timeIntervalSince(day) / 60 - Double(start)
      let duration = Double((end - start + 1440) % 1440)
      if delta >= -Double(lead) && delta < duration {
        if inside { return .arrived }
        if delta >= 0 { return exiting ? .leftEarly : .outside }
      }
      if exiting && !inside && (duration...duration + 120).contains(delta) { left = true }
    }
    return left ? .left : nil
  }
}
extension StateFile {
  public func eligibleSlot(at date: Date) -> Policy.Slot? {
    guard attendanceActive, valid, office != nil else { return nil }
    return policy.due(at: date)
  }
}
