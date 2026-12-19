import Foundation

public struct Policy: Codable, Equatable {
  public var days: Set<Int> = [2, 3, 4, 5, 6]
  public var start = 510
  public var end = 1050
  public var lead = 0
  public var radius = 200
  public var plan: WorkPlan?
  public init() {}
  public var valid: Bool {
    (plan?.valid ?? true) && !days.isEmpty && days.isSubset(of: 1...7) && (0...60).contains(lead)
      && (0..<1440).contains(start) && (0..<1440).contains(end)
      && start != end && (50...2000).contains(radius)
      && (end - start + 1440) % 1440 > lead
  }
  public struct Alarm: Hashable {
    public let day, minute: Int
    public let arrival: Bool
  }
  public var alarms: [Alarm] {
    guard valid else { return [] }
    return days.sorted().flatMap { day in
      [
        Alarm(
          day: start < lead ? (day + 5) % 7 + 1 : day,
          minute: (start - lead + 1440) % 1440, arrival: true),
        Alarm(day: end < start ? day % 7 + 1 : day, minute: end, arrival: false),
      ]
    }
  }

  public enum Event: String {
    case arrived = "已进入工作区域，请在钉钉核对上班打卡"
    case leftEarly = "班次尚未结束，检测到离开工作区域"
    case left = "已离开工作区域，请核对下班打卡"
    case outside = "班次已开始，当前位置在工作区域外"
  }
  public func event(day: Int, minute: Int, inside: Bool, exiting: Bool) -> Event? {
    guard valid, (1...7).contains(day), (0..<1440).contains(minute) else { return nil }
    let now = (day - 1) * 1440 + minute
    for d in days.sorted() {
      let delta = (now - ((d - 1) * 1440 + start) + 10080 + lead) % 10080 - lead
      let duration = (end - start + 1440) % 1440
      if (-lead..<duration).contains(delta) {
        if inside { return .arrived }
        if delta >= 0 { return exiting ? .leftEarly : .outside }
      }
    }
    if exiting && !inside
      && alarms.contains(where: {
        !$0.arrival && (now - (($0.day - 1) * 1440 + $0.minute) + 10080) % 10080 <= 120
      })
    {
      return .left
    }
    return nil
  }

  public enum Verdict: Equatable { case inside, outside, uncertain, rejected }
  public func evaluate(distance: Double, accuracy: Double, age: Double, trusted: Bool) -> Verdict {
    guard valid, trusted, distance.isFinite, distance >= 0,
      (0.01...65).contains(accuracy), (-2...30).contains(age)
    else { return .rejected }
    if distance + accuracy <= Double(radius) { return .inside }
    if distance - accuracy > Double(radius) { return .outside }
    return .uncertain
  }
}
