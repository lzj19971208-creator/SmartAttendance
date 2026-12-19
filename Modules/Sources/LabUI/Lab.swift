#if os(iOS)
  import SwiftUI
  import MapKit
  import Playback

  extension Point {
    fileprivate var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lon) }
  }

  public struct Lab: View {
    @State private var name = ""
    @State private var lat = ""
    @State private var lon = ""
    @State private var hours = 24
    @State private var track = Track()
    @State private var camera: MapCameraPosition = .automatic
    @State private var loaded = false
    @State private var failed = false
    @State private var confirm = false
    @State private var message = ""
    @Environment(\.scenePhase) private var phase
    private let file = URL.applicationSupportDirectory.appending(path: "lab-v1.json")
    public init() {}

    public var body: some View {
      VStack(spacing: 0) {
        TimelineView(.periodic(from: .now, by: refreshInterval)) { tick in
          let point = track.position(tick.date)
          ZStack(alignment: .topLeading) {
            MapReader { reader in
              Map(position: $camera) {
                Marker("选点", coordinate: track.cursor.coordinate).tint(.indigo)
                if track.route.count > 1 {
                  MapPolyline(coordinates: track.route.map(\.coordinate))
                    .stroke(.indigo, lineWidth: 4)
                }
                if let point {
                  Annotation("测试", coordinate: point.coordinate) {
                    Circle().fill(.orange).frame(width: 18, height: 18)
                      .overlay(Circle().stroke(.white, lineWidth: 3)).shadow(radius: 4)
                  }
                }
              }
              .onTapGesture { position in
                if let c = reader.convert(position, from: .local) {
                  track.cursor = Point(c.latitude, c.longitude)
                }
              }
            }
            Text("测试沙盒 · 仅应用内").font(.caption.bold()).padding(9)
              .background(.regularMaterial, in: Capsule()).padding().allowsHitTesting(false)
          }
          if track.duration > 0 && track.fixed == nil {
            ProgressView(value: track.elapsed(tick.date), total: track.duration)
              .onChange(of: track.elapsed(tick.date), initial: true) { _, value in
                if value >= track.duration && track.anchor != nil && !track.loop {
                  track.pause(tick.date)
                }
              }
          }
          HStack {
            Text(status(tick.date)).bold()
            Spacer()
            if let point {
              Button(point.label) { focus(point) }.monospacedDigit()
            }
          }.font(.footnote).padding(12)
        }.frame(maxHeight: .infinity)
        List {
          if !message.isEmpty { Text(message).foregroundStyle(.red) }
          Section("轻点地图选点   ·   " + track.cursor.label) {
            HStack {
              Button("收藏") {
                var p = Point(track.cursor.lat, track.cursor.lon)
                p.name = name.isEmpty ? nil : name
                track.favorites.append(p)
                name = ""
              }
              .disabled(
                track.favorites.count >= 500
                  || track.favorites.contains {
                    $0.lat == track.cursor.lat && $0.lon == track.cursor.lon
                  })
              Spacer()
              Button("加入轨迹") {
                track.stop()
                track.route.append(Point(track.cursor.lat, track.cursor.lon))
              }.disabled(track.route.count >= 500)
              Spacer()
              Button("长期定点") { track.hold() }
              Spacer()
              Button("停止", role: .destructive) { track.stop() }
            }.buttonStyle(.borderless)
            TextField("收藏名称（可选）", text: $name)
            DisclosureGroup("输入坐标与限时模拟") {
              TextField("纬度", text: $lat).keyboardType(.numbersAndPunctuation)
              TextField("经度", text: $lon).keyboardType(.numbersAndPunctuation)
              Button("定位到输入坐标") {
                guard let a = Double(lat), let b = Double(lon), Point(a, b).valid else {
                  message = "坐标超出范围或格式错误"
                  return
                }
                track.cursor = Point(a, b)
                focus(track.cursor)
              }
              Stepper("定点 \(hours) 小时", value: $hours, in: 1...720)
              Button("开始限时定点") { track.hold(until: Date() + Double(hours) * 3600) }
              if let end = track.expiry { Text("截止 " + end.formatted()) }
            }
            DisclosureGroup("收藏（\(track.favorites.count)）") {
              ForEach(track.favorites) { p in
                Button((p.name ?? "") + "  " + p.label) {
                  track.cursor = p
                  focus(p)
                }
              }.onDelete { track.favorites.remove(atOffsets: $0) }
            }
          }
          Section("轨迹回放 · \(track.route.count) 个点") {
            HStack {
              Button(track.anchor == nil ? "播放 / 继续" : "暂停") {
                if track.anchor == nil { track.play(Date()) } else { track.pause(Date()) }
              }.disabled(track.route.count < 2)
              Spacer()
              Button("从头播放") {
                track.stop()
                track.play(Date())
              }
              .disabled(track.route.count < 2)
              Spacer()
              Button("撤销末点") {
                track.stop()
                track.route.removeLast()
              }
              .disabled(track.route.isEmpty)
            }.buttonStyle(.borderless)
            Stepper("每段 \(track.seconds) 秒", value: $track.seconds, in: 5...600, step: 5)
              .onChange(of: track.seconds) { _, _ in track.stop() }
            Toggle("循环", isOn: $track.loop)
            Button("清空轨迹") {
              track.stop()
              track.route.removeAll()
            }
          }
          Button("清除全部测试数据", role: .destructive) { confirm = true }
        }.frame(maxHeight: 330)
      }
      .confirmationDialog("删除收藏、轨迹和测试状态？", isPresented: $confirm) {
        Button("全部删除", role: .destructive) {
          failed = false
          track = Track()
          name = ""
          lat = ""
          lon = ""
          hours = 24
          focus(track.cursor)
          save()
        }
      }
      .onAppear { if !loaded { restore() } }
      .onChange(of: phase) { _, p in if p == .active && failed { restore() } }
      .onChange(of: track) { _, _ in save() }
    }
    private var refreshInterval: TimeInterval {
      guard phase == .active else { return 3600 }
      if track.anchor != nil { return ProcessInfo.processInfo.isLowPowerModeEnabled ? 2 : 1 }
      if let expiry = track.expiry, expiry > Date() { return 1 }
      return 3600
    }
    private func status(_ date: Date) -> String {
      if track.fixed != nil { return track.position(date) == nil ? "已到期" : "定点中" }
      if track.duration > 0 && track.elapsed(date) >= track.duration { return "已结束" }
      if track.anchor == nil { return track.offset > 0 ? "已暂停" : "待机" }
      return "播放中 · \(Int(track.elapsed(date)))s"
    }
    private func focus(_ p: Point) {
      camera = .region(
        .init(center: p.coordinate, latitudinalMeters: 1800, longitudinalMeters: 1800))
    }
    private func restore() {
      do {
        if FileManager.default.fileExists(atPath: file.path) {
          let value = try JSONDecoder().decode(Track.self, from: Data(contentsOf: file))
          guard value.valid else { throw CocoaError(.fileReadCorruptFile) }
          track = value
        } else {
          track = try Track.migrate(.standard)
        }
        failed = false
        message = ""
      } catch {
        failed = true
        message = "读取失败，已禁止覆盖。解锁后重试或清除测试数据。"
      }
      loaded = true
      save()
      focus(track.position(Date()) ?? track.cursor)
    }
    private func save() {
      guard loaded, !failed, track.valid else { return }
      do {
        try FileManager.default.createDirectory(
          at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(track).write(
          to: file, options: [.atomic, .completeFileProtection])
        Track.keys.forEach { UserDefaults.standard.removeObject(forKey: $0) }
        message = ""
      } catch { message = "测试状态未保存，请检查可用空间或解锁。" }
    }
  }
#endif
