import AppIntents
import CoreLocation
import Rules
import SwiftUI
import UIKit
import UserNotifications

extension Office {
  var center: CLLocationCoordinate2D { .init(latitude: latitude, longitude: longitude) }
}

@MainActor
final class LocationService: NSObject, UIApplicationDelegate, ObservableObject,
  CLLocationManagerDelegate, UNUserNotificationCenterDelegate
{
  private let manager = CLLocationManager()
  private let center = UNUserNotificationCenter.current()
  private let file = URL.applicationSupportDirectory.appending(path: "attendance-v1.json")
  private var taskID = UIBackgroundTaskIdentifier.invalid
  private var timeout: Task<Void, Never>?
  private var scheduling: Task<Void, Never>?
  private var requesting = false
  private var exiting = false
  private var waitingPermission = false
  @Published private(set) var data = StateFile()
  @Published private(set) var status = "尚未核验"
  @Published private(set) var regionStatus = ""
  @Published private(set) var notificationStatus = ""
  @Published private(set) var sample: CLLocation?
  @Published private(set) var ready = false
  @Published var error = ""
  @Published private(set) var observation: CLLocation?
  var canLaunch: Bool {
    guard ready, data.attendanceActive, let sample else { return false }
    let check = verdict(sample)
    return check == .inside || check == .outside
  }
  func switchMode(testing: Bool) {
    guard ready, data.testActive != testing else { return }
    var next = data
    if testing { next.enterTest() } else { next.leaveTest(at: Date()) }
    guard persist(next) else { return }
    finish()
    waitingPermission = false
    sample = nil
    observation = nil
    status = testing ? "测试中 · 考勤已暂停" : "请重新获取真实位置以恢复考勤"
    refresh()
    if !testing { request() }
  }
  func invalidateSample() {
    sample = nil
    observation = nil
    if !data.testActive { status = "请重新获取真实位置" }
  }

  func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil
  ) -> Bool {
    restore()
    center.delegate = self
    manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
    manager.delegate = self
    reconcile()
    if ready { updateAlarms() }
    return true
  }
  func applicationProtectedDataDidBecomeAvailable(_ application: UIApplication) { refresh() }
  func refresh() {
    if !ready { restore() }
    reconcile()
    if ready { updateAlarms() }
  }
  private func restore() {
    do {
      let value: StateFile
      if FileManager.default.fileExists(atPath: file.path) {
        value = try JSONDecoder().decode(StateFile.self, from: Data(contentsOf: file))
      } else {
        value = try StateFile.migrate(.standard)
      }
      if persist(value) {
        StateFile.keys.forEach { UserDefaults.standard.removeObject(forKey: $0) }
      }
    } catch { self.error = "配置读取失败，已停止核验并保留原文件。解锁后重试或重置。" }
  }
  @discardableResult private func persist(_ value: StateFile) -> Bool {
    guard value.valid else {
      error = "班次或地点无效"
      return false
    }
    do {
      try FileManager.default.createDirectory(
        at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
      try JSONEncoder().encode(value).write(
        to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
      data = value
      ready = true
      error = ""
      return true
    } catch {
      self.error = "保存失败，请检查可用空间及设备解锁状态"
      return false
    }
  }
  func reset() {
    guard persist(StateFile()) else { return }
    StateFile.keys.forEach { UserDefaults.standard.removeObject(forKey: $0) }
    finish()
    sample = nil
    status = "尚未核验"
    center.removeAllDeliveredNotifications()
    refresh()
  }
  func confirm(_ kind: String) {
    guard ready, data.attendanceActive else { return }
    var value = data
    value.entries.insert(Entry(note: kind + " · 本人确认，非官方回执"), at: 0)
    persist(value)
  }
  func save(_ policy: Policy, monitor: Bool, reminders: Bool) {
    guard ready else { return }
    var value = data
    value.policy = policy
    value.monitoring = monitor
    value.reminders = reminders
    value.lastAlerts = [:]
    guard persist(value) else { return }
    status = "规则已更新，请重新核验"
    reconcile()
    Task {
      do {
        if monitor || reminders || policy.plan?.automation == true {
          _ = try await center.requestAuthorization(options: [.alert, .sound])
        }
        updateAlarms()
      } catch { self.error = error.localizedDescription }
    }
  }
  func setOffice() {
    guard ready, data.attendanceActive, let fix = sample, verdict(fix) != .rejected else {
      error = "请先获取 30 秒内的有效真实位置"
      return
    }
    var value = data
    value.office = Office(fix.coordinate.latitude, fix.coordinate.longitude)
    value.lastAlerts = [:]
    if persist(value) {
      status = "已更新工作地点"
      reconcile()
    }
  }
  func always() {
    if manager.authorizationStatus == .authorizedWhenInUse {
      manager.requestAlwaysAuthorization()
    } else if manager.authorizationStatus == .notDetermined {
      request()
    } else {
      reconcile()
    }
  }
  func request() {
    if manager.authorizationStatus == .notDetermined {
      waitingPermission = true
      manager.requestWhenInUseAuthorization()
    } else {
      locate(exit: false)
    }
  }
  func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    reconcile()
    if manager.authorizationStatus != .notDetermined && waitingPermission {
      waitingPermission = false
      request()
    }
  }
  private var regionID: String {
    guard let p = data.office else { return "" }
    return "work-\(p.latitude.bitPattern)-\(p.longitude.bitPattern)-\(data.policy.radius)"
  }
  private func reconcile() {
    guard ready else { return }
    let allowed =
      manager.authorizationStatus == .authorizedAlways
      && manager.accuracyAuthorization == .fullAccuracy
    let active = data.attendanceActive && data.monitoring && allowed
    for r in manager.monitoredRegions where !active || r.identifier != regionID {
      manager.stopMonitoring(for: r)
    }
    if manager.accuracyAuthorization != .fullAccuracy
      || (!allowed && manager.authorizationStatus != .authorizedWhenInUse)
    {
      sample = nil
      status = "请允许精确定位并重新获取位置"
    }
    guard data.attendanceActive else {
      regionStatus = data.testActive ? "测试中，围栏已暂停" : "等待新位置，围栏已暂停"
      return
    }
    guard data.monitoring, let office = data.office else {
      regionStatus = "后台围栏已关闭"
      return
    }
    guard allowed else {
      regionStatus = "需要始终定位与精确位置权限"
      return
    }
    guard CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self),
      manager.maximumRegionMonitoringDistance >= Double(data.policy.radius)
    else {
      regionStatus = "设备不支持当前围栏或半径"
      return
    }
    if manager.monitoredRegions.contains(where: { $0.identifier == regionID }) {
      regionStatus = "系统已登记围栏"
      return
    }
    let region = CLCircularRegion(
      center: office.center, radius: Double(data.policy.radius), identifier: regionID)
    region.notifyOnEntry = true
    region.notifyOnExit = true
    regionStatus = "正在登记围栏"
    manager.startMonitoring(for: region)
  }
  func locationManager(_ manager: CLLocationManager, didStartMonitoringFor region: CLRegion) {
    if data.attendanceActive && data.monitoring && region.identifier == regionID {
      regionStatus = "系统已登记围栏"
    } else {
      manager.stopMonitoring(for: region)
    }
  }
  func locationManager(
    _ manager: CLLocationManager, monitoringDidFailFor region: CLRegion?, withError error: Error
  ) {
    regionStatus = "围栏登记失败：" + error.localizedDescription
    if data.monitoring { notify("围栏不可用，请检查定位设置") }
  }
  func locationManager(_ manager: CLLocationManager, didEnterRegion region: CLRegion) {
    if data.attendanceActive && data.monitoring && region.identifier == regionID {
      locate(exit: false)
    }
  }
  func locationManager(_ manager: CLLocationManager, didExitRegion region: CLRegion) {
    if data.attendanceActive && data.monitoring && region.identifier == regionID {
      locate(exit: true)
    }
  }
  private func locate(exit: Bool) {
    guard ready else { return }
    guard [.authorizedAlways, .authorizedWhenInUse].contains(manager.authorizationStatus),
      manager.accuracyAuthorization == .fullAccuracy
    else {
      sample = nil
      status = "需要在系统设置中允许精确定位"
      return
    }
    if requesting {
      exiting = exit
      return
    }
    observation = nil
    requesting = true
    exiting = exit
    sample = nil
    status = "正在获取真实位置…"
    taskID = UIApplication.shared.beginBackgroundTask(withName: "FenceCheck") { [weak self] in
      Task { @MainActor in
        self?.status = "系统结束了后台核验，请重试"
        self?.finish()
      }
    }
    timeout = Task { [weak self] in
      try? await Task.sleep(for: .seconds(15))
      guard !Task.isCancelled, let self else { return }
      self.status = "定位超时，请重试"
      if self.data.monitoring { self.notify(self.status) }
      self.finish()
    }
    manager.requestLocation()
  }
  private func finish() {
    timeout?.cancel()
    timeout = nil
    requesting = false
    manager.stopUpdatingLocation()
    if taskID != .invalid {
      UIApplication.shared.endBackgroundTask(taskID)
      taskID = .invalid
    }
  }
  private func distance(_ fix: CLLocation) -> Double {
    guard let p = data.office else { return 0 }
    return fix.distance(from: CLLocation(latitude: p.latitude, longitude: p.longitude))
  }
  private func verdict(_ fix: CLLocation) -> Policy.Verdict {
    let source = fix.sourceInformation
    let trusted =
      source?.isSimulatedBySoftware == false && source?.isProducedByAccessory == false
      && CLLocationCoordinate2DIsValid(fix.coordinate)
      && manager.accuracyAuthorization == .fullAccuracy
      && [.authorizedAlways, .authorizedWhenInUse].contains(manager.authorizationStatus)
    return data.policy.evaluate(
      distance: distance(fix), accuracy: fix.horizontalAccuracy,
      age: -fix.timestamp.timeIntervalSinceNow, trusted: trusted)
  }
  func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    guard requesting, let fix = locations.last else { return }
    defer { finish() }
    if data.testActive {
      guard CLLocationCoordinate2DIsValid(fix.coordinate), fix.horizontalAccuracy >= 0,
        (-2...30).contains(-fix.timestamp.timeIntervalSinceNow)
      else {
        status = "系统样本无效或过期，请重新测量"
        return
      }
      observation = fix
      status = "仅用于比对，未写入考勤"
      return
    }
    let result = verdict(fix)
    guard result != .rejected else {
      status = "定位超时、精度不足或来源不可信，未采用"
      if data.monitoring { notify(status) }
      return
    }
    if !data.attendanceActive {
      var next = data
      guard next.resume(at: fix.timestamp, verdict: result) else {
        status = "退出测试后尚无可用的新位置，请稍后重新获取"
        return
      }
      guard persist(next) else { return }
      refresh()
    }
    sample = fix
    guard data.office != nil else {
      status = "已获取真实位置，可设为工作地点"
      return
    }
    guard result != .uncertain else {
      status = "接近围栏边界，精度不足以判定"
      if data.monitoring { notify(status) }
      return
    }
    let inside = result == .inside
    status = (inside ? "区域内" : "区域外") + " · 距中心 \(Int(distance(fix))) 米"
    if let event = data.policy.datedEvent(at: fix.timestamp, inside: inside, exiting: exiting) {
      status += "\n" + event.rawValue
      if data.monitoring { notify(event.rawValue) }
    }
  }
  func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
    guard requesting else { return }
    status = "定位失败：" + error.localizedDescription
    if data.monitoring { notify("真实位置核验失败，请重试") }
    finish()
  }
  private func notify(_ body: String) {
    guard ready, data.attendanceActive,
      data.policy.plan?.contains(Date()) ?? WorkPlan.allowedDate(Date())
    else { return }
    if let last = data.lastAlerts[body], (0..<900).contains(Date().timeIntervalSince(last)) {
      return
    }
    var value = data
    value.lastAlerts[body] = Date()
    persist(value)
    let c = UNMutableNotificationContent()
    c.title = "考勤助手"
    c.body = body
    c.sound = .default
    center.add(.init(identifier: UUID().uuidString, content: c, trigger: nil)) { [weak self] err in
      if let err { Task { @MainActor in self?.error = err.localizedDescription } }
    }
  }
  private func updateAlarms() {
    let previous = scheduling
    previous?.cancel()
    scheduling = Task {
      await previous?.value
      guard !Task.isCancelled else { return }
      let settings = await center.notificationSettings()
      let pending = await center.pendingNotificationRequests()
      guard !Task.isCancelled else { return }
      let ids = pending.map(\.identifier).filter {
        $0.hasPrefix("shift-") || $0.hasPrefix("dated-")
      }
      center.removePendingNotificationRequests(withIdentifiers: ids)
      guard data.attendanceActive else {
        notificationStatus = "考勤通知已暂停"
        return
      }
      guard settings.authorizationStatus == .authorized else {
        notificationStatus = "未授权完整通知，请检查设置"
        return
      }
      guard data.reminders else {
        notificationStatus = "定时提醒已关闭"
        return
      }
      do {
        let alarms = data.policy.upcoming(after: Date())
        for alarm in alarms {
          try Task.checkCancellation()
          let c = UNMutableNotificationContent()
          c.title = alarm.arrival ? "上班考勤提醒" : "下班考勤提醒"
          c.body = "请按真实出勤情况在钉钉核对考勤。"
          c.sound = .default
          var date = WorkPlan.calendar.dateComponents(
            [.year, .month, .day, .hour, .minute], from: alarm.time)
          date.timeZone = WorkPlan.calendar.timeZone
          let trigger = UNCalendarNotificationTrigger(dateMatching: date, repeats: false)
          let id = alarm.id
          try await center.add(.init(identifier: id, content: c, trigger: trigger))
        }
        notificationStatus = "已安排 \(alarms.count) 条提醒，最多 60 条，打开应用自动续排"
      } catch { notificationStatus = "提醒更新不完整，请重试：" + error.localizedDescription }
    }
  }
  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification
  ) async -> UNNotificationPresentationOptions {
    [.banner, .sound]
  }
}

// The action only returns permission for the user's next Shortcuts step.
struct WorkdayCheckIntent: AppIntent {
  static var title: LocalizedStringResource = "检查工作日打卡条件"
  static var description = IntentDescription("核对北京时间、放假安排、真实位置及工作范围。仅在符合条件时返回是，不提交考勤。")
  static var openAppWhenRun: Bool = false

  @MainActor
  func perform() async throws -> some IntentResult & ReturnsValue<Bool> {
    let result = await AutomationCheck.check()
    return .result(value: result)
  }
}

@MainActor
private final class AutomationCheck: NSObject, CLLocationManagerDelegate {
  private let manager = CLLocationManager()
  private var pending: CheckedContinuation<CLLocation?, Never>?
  private var timer: Task<Void, Never>?
  private static var busy = false
  private static func load() -> StateFile? {
    let url = URL.applicationSupportDirectory.appending(path: "attendance-v1.json")
    guard let bytes = try? Data(contentsOf: url) else { return nil }
    return try? JSONDecoder().decode(StateFile.self, from: bytes)
  }
  static func check() async -> Bool {
    let defaults = UserDefaults.standard
    let key = "last-approved-automation-slot"
    guard !busy, let before = load(), let slot = before.eligibleSlot(at: Date()),
      defaults.string(forKey: key) != slot.id
    else { return false }
    busy = true
    defer { busy = false }
    let probe = AutomationCheck()
    let measurement = await probe.measure()
    guard !Task.isCancelled, let state = load(),
      state.eligibleSlot(at: Date()) == slot, let office = state.office
    else { return false }
    guard let fix = measurement,
      probe.manager.authorizationStatus == .authorizedAlways,
      probe.manager.accuracyAuthorization == .fullAccuracy,
      CLLocationCoordinate2DIsValid(fix.coordinate),
      fix.sourceInformation?.isSimulatedBySoftware == false,
      fix.sourceInformation?.isProducedByAccessory == false
    else { return await rejected(slot) }
    let distance = fix.distance(
      from: CLLocation(latitude: office.latitude, longitude: office.longitude))
    guard
      state.policy.evaluate(
        distance: distance, accuracy: fix.horizontalAccuracy,
        age: -fix.timestamp.timeIntervalSinceNow, trusted: true) == .inside
    else { return await rejected(slot) }
    defaults.set(slot.id, forKey: key)
    return true
  }
  private static func rejected(_ slot: Policy.Slot) async -> Bool {
    let content = UNMutableNotificationContent()
    content.title = "本次自动化未通过位置检查"
    content.body = "请检查定位权限、信号和工作范围，并在钉钉核对考勤。"
    content.sound = .default
    try? await UNUserNotificationCenter.current().add(
      .init(identifier: "failed-" + slot.id, content: content, trigger: nil))
    return false
  }
  private func measure() async -> CLLocation? {
    guard manager.authorizationStatus == .authorizedAlways,
      manager.accuracyAuthorization == .fullAccuracy
    else { return nil }
    manager.delegate = self
    manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
    return await withCheckedContinuation { continuation in
      pending = continuation
      timer = Task { [weak self] in
        try? await Task.sleep(for: .seconds(10))
        if !Task.isCancelled { self?.complete(nil) }
      }
      manager.requestLocation()
    }
  }
  private func complete(_ fix: CLLocation?) {
    timer?.cancel()
    manager.stopUpdatingLocation()
    manager.delegate = nil
    let continuation = pending
    pending = nil
    continuation?.resume(returning: fix)
  }
  func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    complete(locations.last)
  }
  func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
    complete(nil)
  }
}
