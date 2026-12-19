import Foundation
import Playback
import Rules
import XCTest

final class CoreTests: XCTestCase {
  func testWeek() {
    var p = Policy()
    p.start = 540
    p.end = 1080
    p.lead = 15
    XCTAssertEqual(p.alarms.count, 10)
    XCTAssertNil(p.event(day: 1, minute: 540, inside: true, exiting: false))
    XCTAssertNil(p.event(day: 2, minute: 524, inside: true, exiting: false))
    XCTAssertEqual(p.event(day: 2, minute: 525, inside: true, exiting: false), .arrived)
    XCTAssertEqual(p.event(day: 2, minute: 540, inside: false, exiting: false), .outside)
    XCTAssertEqual(p.event(day: 2, minute: 1079, inside: false, exiting: true), .leftEarly)
    XCTAssertEqual(p.event(day: 2, minute: 1080, inside: false, exiting: true), .left)
  }
  func testMidnight() {
    var p = Policy()
    p.lead = 15
    p.days = [7]
    p.start = 1320
    p.end = 360
    XCTAssertEqual(p.alarms.last?.day, 1)
    XCTAssertEqual(p.event(day: 1, minute: 10, inside: false, exiting: true), .leftEarly)
    p.start = 5
    p.days = [1]
    XCTAssertEqual(p.alarms.first?.day, 7)
    XCTAssertEqual(p.alarms.first?.minute, 1430)
    XCTAssertEqual(p.event(day: 7, minute: 1430, inside: true, exiting: false), .arrived)
  }
  func testInvalid() {
    var p = Policy()
    p.end = p.start
    XCTAssertTrue(p.alarms.isEmpty)
    p.end = Int.max
    XCTAssertFalse(p.valid)
    p = Policy()
    p.days = []
    XCTAssertFalse(p.valid)
  }
  func testFence() {
    var p = Policy()
    p.start = 540
    p.end = 1080
    p.lead = 15
    XCTAssertEqual(p.evaluate(distance: 190, accuracy: 10, age: 30, trusted: true), .inside)
    XCTAssertEqual(p.evaluate(distance: 210, accuracy: 10, age: 0, trusted: true), .uncertain)
    XCTAssertEqual(p.evaluate(distance: 211, accuracy: 10, age: 0, trusted: true), .outside)
    XCTAssertEqual(p.evaluate(distance: 1, accuracy: 1, age: 0, trusted: false), .rejected)
    for a in [-1, 0, 66, Double.nan] {
      XCTAssertEqual(p.evaluate(distance: 0, accuracy: a, age: 0, trusted: true), .rejected)
    }
    for age in [-3.0, 31] {
      XCTAssertEqual(p.evaluate(distance: 0, accuracy: 1, age: age, trusted: true), .rejected)
    }
  }
  func testResume() throws {
    let t = Date(timeIntervalSince1970: 100)
    var s = Track()
    s.route = [Point(0, 179), Point(10, -179), Point(20, -170)]
    s.play(t)
    XCTAssertEqual(s.position(t + 15)?.lon, 180)
    s.pause(t + 15)
    XCTAssertEqual(s.position(t + 100)?.lat, 5)
    s.play(t + 100)
    let saved = try JSONDecoder().decode(Track.self, from: JSONEncoder().encode(s))
    XCTAssertTrue(saved.valid)
    XCTAssertEqual(saved.position(t + 115)?.lat, 10)
    XCTAssertEqual(saved.position(t + 200)?.lat, 20)
    s.loop = true
    XCTAssertEqual(s.position(t + 160)?.lat, 5)
  }
  func testHold() {
    var s = Track()
    s.hold()
    let old = s.cursor
    s.cursor = Point(2, 3)
    XCTAssertEqual(s.position(Date.distantFuture), old)
    s.stop()
    XCTAssertNil(s.position(Date()))
    s.route = [Point(91, 0)]
    XCTAssertFalse(s.valid)
  }
}

final class UpgradeTests: XCTestCase {
  func testLegacy() throws {
    let id = UUID().uuidString
    let db = try XCTUnwrap(UserDefaults(suiteName: id))
    defer { db.removePersistentDomain(forName: id) }
    XCTAssertEqual(try StateFile.migrate(db).policy.days, [2, 3, 4, 5, 6])
    db.set(124, forKey: "days")
    db.set(560, forKey: "start")
    db.set(true, forKey: "workSet")
    db.set(30.5, forKey: "workLat")
    db.set(110.9, forKey: "workLon")
    db.set(try JSONEncoder().encode([Entry(note: "legacy")]), forKey: "entries")
    db.set(Data(#"[{"name":"A","latitude":19,"longitude":20}]"#.utf8), forKey: "testPlaces")
    db.set(Date().timeIntervalSince1970 + 60, forKey: "testUntil")
    let value = try StateFile.migrate(db)
    XCTAssertEqual(value.policy.days, [3, 4, 5, 6, 7])
    XCTAssertEqual(value.policy.start, 560)
    XCTAssertEqual(value.office, Office(30.5, 110.9))
    XCTAssertEqual(value.entries.first?.note, "legacy")
    XCTAssertTrue(try JSONDecoder().decode(StateFile.self, from: JSONEncoder().encode(value)).valid)
    let t = try Track.migrate(db)
    XCTAssertEqual(t.favorites.first?.name, "A")
    XCTAssertNotNil(t.position(Date()))
    XCTAssertNil(t.position(Date() + 61))
    XCTAssertTrue(Set(StateFile.keys).isDisjoint(with: Track.keys))
  }
  func testInvalidStorage() {
    let id = UUID().uuidString
    let db = UserDefaults(suiteName: id)!
    defer { db.removePersistentDomain(forName: id) }
    db.set(Data("invalid".utf8), forKey: "entries")
    XCTAssertThrowsError(try StateFile.migrate(db))
    XCTAssertNoThrow(try Track.migrate(db))
    db.removeObject(forKey: "entries")
    db.set(Double.infinity, forKey: "radius")
    XCTAssertThrowsError(try StateFile.migrate(db))
    db.set(Data("invalid".utf8), forKey: "testPlaces")
    XCTAssertThrowsError(try Track.migrate(db))
  }
  func testAllWeekdays() {
    for day in 1...7 {
      var p = Policy()
      p.days = [day]
      p.start = 1430
      p.end = 5
      XCTAssertEqual(p.alarms.last?.day, day % 7 + 1)
      XCTAssertEqual(p.event(day: day % 7 + 1, minute: 4, inside: false, exiting: true), .leftEarly)
      XCTAssertEqual(p.event(day: day % 7 + 1, minute: 5, inside: false, exiting: true), .left)
      XCTAssertNil(p.event(day: day % 7 + 1, minute: 126, inside: false, exiting: true))
    }
  }
}

final class IsolationTests: XCTestCase {
  func testTransition() throws {
    var s = StateFile()
    let t = Date()
    s.enterTest()
    XCTAssertFalse(s.attendanceActive)
    XCTAssertFalse(s.resume(at: t, verdict: .inside))
    s = try JSONDecoder().decode(StateFile.self, from: JSONEncoder().encode(s))
    XCTAssertTrue(s.testActive)
    s.leaveTest(at: t)
    XCTAssertFalse(s.attendanceActive)
    XCTAssertFalse(s.resume(at: t - 1, verdict: .inside))
    XCTAssertFalse(s.resume(at: t + 1, verdict: .rejected))
    XCTAssertFalse(s.resume(at: t + 1, verdict: .uncertain))
    XCTAssertTrue(s.resume(at: t + 1, verdict: .outside))
    XCTAssertTrue(s.attendanceActive)
  }
  func testOldState() throws {
    let saved = try JSONEncoder().encode(StateFile())
    let value = try JSONDecoder().decode(StateFile.self, from: saved)
    XCTAssertTrue(value.attendanceActive)
  }
}

final class PracticeTests: XCTestCase {
  func testAutoLog() throws {
    var track = Track()
    let t = Date()
    track.practice = Track.Practice(center: Point(0, 0), radius: 100)
    track.route = [Point(0, -0.002), Point(0, 0), Point(0, 0.002)]
    track.play(t)
    track.evaluatePractice(at: t)
    XCTAssertEqual(track.practice?.log.count, 0)
    track.evaluatePractice(at: t + 30)
    track.evaluatePractice(at: t + 31)
    XCTAssertEqual(track.practice?.log.count, 1)
    track = try JSONDecoder().decode(Track.self, from: JSONEncoder().encode(track))
    track.evaluatePractice(at: t + 32)
    track.evaluatePractice(at: t + 60)
    XCTAssertEqual(track.practice?.log.map(\.arrival), [false, true])
    track.stop()
    track.evaluatePractice(at: t + 120)
    XCTAssertEqual(track.practice?.log.count, 2)
  }
  func testDisabled() {
    var track = Track()
    track.hold()
    track.evaluatePractice(at: Date())
    XCTAssertNil(track.practice)
    track.practice = Track.Practice(center: track.cursor, radius: 200)
    track.evaluatePractice(at: Date())
    XCTAssertEqual(track.practice?.log.first?.arrival, true)
  }
}

final class WorkPlanTests: XCTestCase {
  func date(_ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0, _ year: Int = 2027)
    -> Date
  {
    WorkPlan.calendar.date(
      from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
  }
  func state() -> StateFile {
    var value = StateFile()
    value.office = Office(30, 110)
    var plan = WorkPlan(now: date(1, 1))
    plan.last = date(12, 31)
    plan.automation = true
    value.policy.plan = plan
    return value
  }
  func testHolidayAndWeekend() {
    var v = state()
    XCTAssertNil(v.eligibleSlot(at: date(1, 1, 8, 30)))
    XCTAssertNil(v.eligibleSlot(at: date(2, 8, 8, 30)))
    XCTAssertNil(v.eligibleSlot(at: date(1, 9, 8, 30)))
    XCTAssertNil(v.eligibleSlot(at: date(1, 31, 8, 30)))
    v.policy.plan?.includeMakeup = true
    XCTAssertNotNil(v.eligibleSlot(at: date(1, 31, 8, 30)))
    XCTAssertNil(v.eligibleSlot(at: date(1, 9, 8, 30)))
    XCTAssertNil(v.policy.datedEvent(at: date(10, 1, 9), inside: true, exiting: false))
    XCTAssertFalse(WorkPlan.allowedDate(date(10, 7, 12, 0, 2026)))
    XCTAssertFalse(WorkPlan.allowedDate(date(1, 10, 12, 0, 2028)))
  }
  func testWindowAndIsolation() {
    var v = state()
    v.policy.plan?.first = date(1, 5, 12)
    v.policy.plan?.last = date(1, 5, 12)
    XCTAssertNil(v.eligibleSlot(at: date(1, 4, 8, 30)))
    XCTAssertNil(v.eligibleSlot(at: date(1, 5, 8, 29)))
    XCTAssertEqual(v.eligibleSlot(at: date(1, 5, 8, 30))?.arrival, true)
    XCTAssertEqual(v.eligibleSlot(at: date(1, 5, 17, 34))?.arrival, false)
    XCTAssertNil(v.eligibleSlot(at: date(1, 5, 17, 35)))
    XCTAssertNil(v.eligibleSlot(at: date(1, 6, 8, 30)))
    v.enterTest()
    XCTAssertNil(v.eligibleSlot(at: date(1, 5, 8, 30)))
  }
  func testNightAndNotifications() {
    var v = state()
    v.policy.start = 1320
    v.policy.end = 360
    XCTAssertNotNil(v.eligibleSlot(at: date(1, 9, 6)))
    XCTAssertNil(v.eligibleSlot(at: date(2, 5, 6)))
    v.policy.plan?.last = date(1, 8)
    XCTAssertNil(v.eligibleSlot(at: date(1, 9, 6)))
    let alarms = v.policy.upcoming(after: date(1, 1))
    XCTAssertEqual(alarms.count, 9)
    XCTAssertEqual(alarms.first?.time, date(1, 4, 22))
    XCTAssertEqual(alarms.last?.time, date(1, 8, 22))
  }
  func testLegacyAndDisabled() {
    var v = state()
    v.policy.plan = nil
    XCTAssertNil(v.eligibleSlot(at: date(1, 4, 8, 30)))
    XCTAssertEqual(v.policy.upcoming(after: date(1, 1)).count, 60)
    XCTAssertEqual(v.policy.upcoming(after: date(1, 1)).first?.time, date(1, 4, 8, 30))
  }
}
