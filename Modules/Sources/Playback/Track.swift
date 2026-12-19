import Foundation

public struct Point: Codable, Equatable, Identifiable {
  public let id: UUID
  public var name: String?
  public let lat, lon: Double
  public init(_ lat: Double, _ lon: Double) {
    id = UUID()
    self.lat = lat
    self.lon = lon
  }
  public var valid: Bool { (-90...90).contains(lat) && (-180...180).contains(lon) }
  public var label: String { String(format: "%.5f, %.5f", lat, lon) }
}

public struct Track: Codable, Equatable {
  public struct Practice: Codable, Equatable {
    public struct Punch: Codable, Equatable, Identifiable {
      public let id: UUID
      public let arrival: Bool
      public let date: Date
    }
    public let center: Point
    public let radius: Int
    public private(set) var inside = false
    public private(set) var log: [Punch] = []
    public init(center: Point, radius: Int) {
      self.center = center
      self.radius = radius
    }
    fileprivate mutating func observe(_ point: Point, at now: Date) {
      let r = Double.pi / 180
      let a =
        pow(sin((point.lat - center.lat) * r / 2), 2) + cos(point.lat * r) * cos(center.lat * r)
        * pow(sin((point.lon - center.lon) * r / 2), 2)
      let distance = 12_742_000 * asin(sqrt(min(1, max(0, a))))
      let newState = distance <= Double(radius)
      guard newState != inside else { return }
      inside = newState
      log.insert(Punch(id: UUID(), arrival: inside, date: now), at: 0)
      if log.count > 50 { log.removeLast() }
    }
  }
  public var practice: Practice?
  public mutating func evaluatePractice(at now: Date) {
    guard practice != nil, let p = position(now), p.valid else { return }
    practice?.observe(p, at: now)
  }
  public var cursor = Point(26.647, 106.63)
  public var favorites: [Point] = []
  public var route: [Point] = []
  public var seconds = 30
  public var loop = false
  public private(set) var fixed: Point?
  public private(set) var anchor: Date?
  public private(set) var offset = 0.0
  public init() {}
  public private(set) var expiry: Date?
  public static let keys = ["testLat", "testLon", "testUntil", "testPlaces"]
  public static func migrate(_ defaults: UserDefaults) throws -> Self {
    struct Place: Decodable {
      let name: String
      let latitude, longitude: Double
    }
    var t = Self()
    t.cursor = Point(
      defaults.object(forKey: "testLat") as? Double ?? 26.647,
      defaults.object(forKey: "testLon") as? Double ?? 106.63)
    if let data = defaults.data(forKey: "testPlaces"), !data.isEmpty {
      t.favorites = try JSONDecoder().decode([Place].self, from: data).map {
        var p = Point($0.latitude, $0.longitude)
        p.name = $0.name
        return p
      }
    }
    let until = Date(timeIntervalSince1970: defaults.double(forKey: "testUntil"))
    if until > Date() { t.hold(until: until) }
    guard t.valid else { throw CocoaError(.fileReadCorruptFile) }
    return t
  }
  public var duration: Double { Double(max(0, route.count - 1)) * Double(seconds) }
  public var valid: Bool {
    if let practice {
      guard practice.center.valid, (50...2000).contains(practice.radius), practice.log.count <= 50
      else { return false }
    }
    return (5...600).contains(seconds) && cursor.valid && fixed?.valid != false
      && offset >= 0 && offset <= duration && (anchor == nil || (duration > 0 && fixed == nil))
      && [favorites, route].allSatisfy { points in
        points.count <= 500 && points.allSatisfy(\.valid)
          && Set(points.map(\.id)).count == points.count
      }
  }
  public mutating func stop() {
    expiry = nil
    anchor = nil
    fixed = nil
    offset = 0
  }
  public mutating func hold(until: Date? = nil) {
    stop()
    expiry = until
    fixed = cursor
  }
  public mutating func play(_ now: Date) {
    guard duration > 0 else { return }
    expiry = nil
    fixed = nil
    if offset >= duration { offset = 0 }
    anchor = now
  }
  public func elapsed(_ now: Date) -> Double {
    let value = offset + (anchor.map { max(0, now.timeIntervalSince($0)) } ?? 0)
    return loop && duration > 0
      ? value.truncatingRemainder(dividingBy: duration) : min(duration, value)
  }
  public mutating func pause(_ now: Date) {
    offset = elapsed(now)
    anchor = nil
  }
  public func position(_ now: Date) -> Point? {
    if let fixed { return expiry.map { $0 <= now } == true ? nil : fixed }
    guard duration > 0, anchor != nil || offset > 0 else { return nil }
    let progress = elapsed(now) / Double(seconds)
    let i = min(Int(progress), route.count - 2)
    let f = progress - Double(i)
    let a = route[i]
    let b = route[i + 1]
    var dx = b.lon - a.lon
    if abs(dx) > 180 { dx += dx > 0 ? -360 : 360 }
    var lon = a.lon + dx * f
    if abs(lon) > 180 { lon += lon > 0 ? -360 : 360 }
    return Point(a.lat + (b.lat - a.lat) * f, lon)
  }
}
