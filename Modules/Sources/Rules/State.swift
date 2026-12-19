import Foundation

public struct Entry: Codable, Identifiable {
  public var id = UUID()
  public var date = Date()
  public var note: String
  public init(note: String) { self.note = note }
}

public struct Office: Codable, Equatable {
  public let latitude, longitude: Double
  public init(_ latitude: Double, _ longitude: Double) {
    self.latitude = latitude
    self.longitude = longitude
  }
  public var valid: Bool { (-90...90).contains(latitude) && (-180...180).contains(longitude) }
}

public struct StateFile: Codable {
  public private(set) var testing: Bool?
  public private(set) var resumeAfter: Date?
  public var testActive: Bool { testing == true }
  public var attendanceActive: Bool { !testActive && resumeAfter == nil }
  public mutating func enterTest() {
    testing = true
    resumeAfter = nil
  }
  public mutating func leaveTest(at now: Date) {
    testing = false
    resumeAfter = now
  }
  public mutating func resume(at timestamp: Date, verdict: Policy.Verdict) -> Bool {
    guard !testActive, let cutoff = resumeAfter, timestamp > cutoff,
      verdict == .inside || verdict == .outside
    else { return false }
    resumeAfter = nil
    return true
  }
  public var policy = Policy()
  public var office: Office?
  public var monitoring = false
  public var reminders = false
  public var entries: [Entry] = []
  public var lastAlerts: [String: Date] = [:]
  public init() {}
  public var valid: Bool {
    policy.valid && office?.valid != false && (!monitoring || office != nil)
  }
  public static let keys = [
    "start", "end", "days", "radius", "workSet", "workLat", "workLon", "entries",
  ]
  public static func migrate(_ defaults: UserDefaults) throws -> Self {
    var result = Self()
    if let data = defaults.data(forKey: "entries"), !data.isEmpty {
      result.entries = try JSONDecoder().decode([Entry].self, from: data)
    }
    if defaults.bool(forKey: "workSet") {
      result.office = Office(defaults.double(forKey: "workLat"), defaults.double(forKey: "workLon"))
    }
    var p = Policy()
    p.start = defaults.object(forKey: "start") as? Int ?? 510
    p.end = defaults.object(forKey: "end") as? Int ?? 1050
    let bits = defaults.object(forKey: "days") as? Int ?? 62
    p.days = Set((1...7).filter { bits & (1 << ($0 - 1)) != 0 })
    let radius = defaults.object(forKey: "radius") as? Double ?? 200
    guard (50...2000).contains(radius) else { throw CocoaError(.fileReadCorruptFile) }
    p.radius = Int(radius.rounded())
    p.lead = 0
    if p.valid {
      result.policy = p
    } else if bits == 0 || p.start == p.end {
      result.reminders = false
    } else {
      throw CocoaError(.fileReadCorruptFile)
    }
    return result
  }
}
