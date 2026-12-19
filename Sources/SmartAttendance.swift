import CoreLocation
import LabUI
import MapKit
import Rules
import SwiftUI
import UIKit

@main struct SmartAttendanceApp: App {
  @UIApplicationDelegateAdaptor(LocationService.self) private var location
  @Environment(\.scenePhase) private var phase
  var body: some Scene {
    WindowGroup {
      Home().environmentObject(location)
        .onChange(of: phase) { _, p in
          if p == .active {
            location.refresh()
          } else if p == .background {
            location.invalidateSample()
          }
        }
    }
  }
}

private func clock(_ minute: Int) -> String {
  String(format: "%02d:%02d", minute / 60, minute % 60)
}

struct Home: View {
  @EnvironmentObject var location: LocationService
  @Environment(\.openURL) private var openURL
  @State private var confirm = false
  @State private var message = ""
  var body: some View {
    Group {
      if location.data.testActive {
        Lab(
          observation: location.observation, statusText: location.status,
          measure: { location.request() }, leave: { location.switchMode(testing: false) })
      } else {
        attendance
      }
    }
    .alert(
      "存储或服务异常",
      isPresented: Binding(
        get: { !location.error.isEmpty }, set: { if !$0 { location.error = "" } })
    ) {
      Button("关闭", role: .cancel) {}
    } message: {
      Text(location.error)
    }
  }
  private var attendance: some View {
    TabView {
      NavigationStack {
        List {
          Section {
            if !location.data.attendanceActive {
              Label("考勤已暂停，需获取新的真实位置才能恢复", systemImage: "lock.fill").foregroundStyle(.orange)
            }
            let rule = location.data.policy
            if let plan = rule.plan, plan.automation {
              Label("已启用工作日条件检查 · 需配置系统自动化", systemImage: "calendar.badge.clock")
                .font(.footnote)
            }
            VStack(alignment: .leading, spacing: 14) {
              Label(
                "班次 · "
                  + rule.days.sorted().map { ["日", "一", "二", "三", "四", "五", "六"][$0 - 1] }.joined(
                    separator: " "), systemImage: "calendar"
              )
              .font(.subheadline)
              Text(
                clock(rule.start) + " – " + clock(rule.end) + (rule.end < rule.start ? " 次日" : "")
              )
              .font(.title.bold()).monospacedDigit().minimumScaleFactor(0.65)
              Label(location.status, systemImage: "location.shield.fill")
              if let p = location.sample {
                TimelineView(.periodic(from: .now, by: 5)) { tick in
                  Text(
                    "采样 " + p.timestamp.formatted(date: .omitted, time: .standard)
                      + " · ±\(Int(p.horizontalAccuracy)) 米"
                      + (tick.date.timeIntervalSince(p.timestamp) > 30 ? " · 已过期" : "")
                  )
                  .font(.caption)
                }
              }
            }.padding(.vertical, 10).foregroundStyle(.white)
              .listRowBackground(
                LinearGradient(
                  colors: [
                    Color(red: 0.03, green: 0.19, blue: 0.31),
                    Color(red: 0.02, green: 0.42, blue: 0.42),
                  ], startPoint: .topLeading, endPoint: .bottomTrailing))
            Button {
              location.request()
            } label: {
              Label("获取真实位置", systemImage: "location.fill")
            }
            .disabled(!location.ready)
          }
          Section {
            DisclosureGroup("如何启用官方自动打卡？") {
              Text("请在钉钉的考勤打卡设置中查找「极速打卡」，按企业允许的上下班时段开启。可用范围和触发条件由钉钉决定。本应用只能自动识别进出并提醒，无法读取该开关或代提交。")
            }
            Button {
              launch(shortcut: false)
            } label: {
              Label("打开钉钉", systemImage: "arrow.up.forward.app")
            }
            Button {
              launch(shortcut: true)
            } label: {
              Label("运行「考勤打卡」快捷指令", systemImage: "square.stack.3d.up")
            }
            if !message.isEmpty { Text(message).font(.footnote) }
            NavigationLink("查询今日钉钉流水") { Records() }
            Button("本人已在钉钉核对，添加记录") { confirm = true }.disabled(!location.ready)
          } header: {
            Text("正常模式 · 钉钉考勤")
          } footer: {
            Text("请在快捷指令中自行添加钉钉提供的动作并命名为“考勤打卡”。跳转不传位置，也不代表打卡成功。查询流水需另行配置企业授权服务。")
          }
          .disabled(!location.data.attendanceActive || !location.ready)
          Section("本人确认记录") {
            if location.data.entries.isEmpty { Text("暂无记录").foregroundStyle(.secondary) }
            ForEach(location.data.entries) { e in
              VStack(alignment: .leading) {
                Text(e.note)
                Text(e.date.formatted()).font(.caption).foregroundStyle(.secondary)
              }
            }
          }
        }.navigationTitle("考勤助手")
      }.tabItem { Label("正常模式", systemImage: "clock") }
      VStack(spacing: 20) {
        Image(systemName: "map.fill").font(.largeTitle).foregroundStyle(.teal)
        Text("模拟模式 · 自动打卡演练").font(.title.bold())
        Text("设置测试围栏，模拟进出时自动记上班和下班，仅保存到本机。测试期间暂停考勤围栏、提醒和钉钉入口，退出后重新核验位置。").multilineTextAlignment(
          .center)
        Button("进入测试模式") { location.switchMode(testing: true) }
          .buttonStyle(.borderedProminent).disabled(!location.ready)
      }.padding().tabItem { Label("模拟模式", systemImage: "map") }
      NavigationStack { Settings() }.tabItem { Label("设置", systemImage: "gear") }
    }
    .tint(.teal)
    .confirmationDialog("仅添加本地记录", isPresented: $confirm) {
      Button("确认上班") { location.confirm("上班") }
      Button("确认下班") { location.confirm("下班") }
    }
  }
  private func launch(shortcut: Bool) {
    guard location.canLaunch else {
      location.request()
      message = "已请求定位，请查看上方核验结果，核验通过后再次点击打开。"
      return
    }
    var u = URLComponents()
    u.scheme = "shortcuts"
    u.host = "run-shortcut"
    u.queryItems = [.init(name: "name", value: "考勤打卡")]
    guard let url = shortcut ? u.url : URL(string: "dingtalk://") else { return }
    message = ""
    openURL(url) { accepted in
      message = accepted ? "请以钉钉显示的结果为准。" : "无法打开，请检查是否安装对应应用。"
    }
  }
}

struct Settings: View {
  @EnvironmentObject private var service: LocationService
  @Environment(\.openURL) private var openURL
  @State private var draft = Policy()
  @State private var reminders = false
  @State private var monitor = false
  @State private var reset = false
  @State private var replace = false
  @State private var saved = false

  var body: some View {
    Form {
      Section("系统状态") {
        Text(service.regionStatus)
        Text(service.notificationStatus)
        if UIApplication.shared.backgroundRefreshStatus != .available {
          Text("后台 App 刷新不可用，可能无法接收围栏事件").foregroundStyle(.orange)
        }
        Button("申请始终定位权限") { service.always() }
        Button("打开系统设置") {
          if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
        }
        Button("重新检查权限与任务") {
          service.refresh()
          reload()
        }
      }
      Group {
        Section("工作地点 · 即时生效") {
          if let p = service.data.office {
            Map(
              initialPosition: .region(
                .init(center: p.center, latitudinalMeters: 5000, longitudinalMeters: 5000))
            ) {
              Marker("工作地点", coordinate: p.center)
              MapCircle(center: p.center, radius: Double(draft.radius)).foregroundStyle(
                .teal.opacity(0.18))
            }.frame(height: 190).id(p.latitude.description + "/" + p.longitude.description)
          }
          Button("获取真实位置") { service.request() }
          Text(service.status).font(.footnote)
          Button("将本次真实位置设为中心") { replace = true }.disabled(service.sample == nil)
            .confirmationDialog("更新工作地点？", isPresented: $replace) {
              Button("使用本次位置") { service.setOffice() }
            }
        }
        scheduleControls
        Section("每周排班 · 按班次开始日") {
          ForEach(1...7, id: \.self) { day in
            Toggle(
              Calendar.current.weekdaySymbols[day - 1],
              isOn: Binding(
                get: {
                  draft.days.contains(day)
                },
                set: { on in
                  if on { draft.days.insert(day) } else { draft.days.remove(day) }
                }))
          }
          time("上班", $draft.start)
          time(draft.end < draft.start ? "下班（次日）" : "下班", $draft.end)
          Stepper("提前 \(draft.lead) 分钟提醒上班", value: $draft.lead, in: 0...60, step: 5)
          Toggle("工作日上下班通知", isOn: $reminders)
        }
        Section("围栏与异常提醒") {
          Stepper("半径 \(draft.radius) 米", value: $draft.radius, in: 50...2000, step: 50)
          Toggle("后台进出与异常通知", isOn: $monitor)
          if (monitor || draft.plan?.automation == true) && service.data.office == nil {
            Text("请先设置工作地点")
          }
          if !draft.valid { Text("请检查起止日期、工作日和班次时长") }
          Button("保存日期、排班和围栏") {
            service.save(draft, monitor: monitor, reminders: reminders)
            saved = service.error.isEmpty
          }.disabled(
            !draft.valid
              || ((monitor || draft.plan?.automation == true) && service.data.office == nil))
          if saved { Text("已保存，请查看系统状态").foregroundStyle(.secondary) }
        }
      }.disabled(!service.ready)
      Button("清除考勤数据并关闭提醒", role: .destructive) { reset = true }
        .confirmationDialog("将删除全部记录、工作地点、排班与连接凭据", isPresented: $reset) {
          Button("确认清除", role: .destructive) {
            service.reset()
            if !Records.forget() { service.error = "连接凭据删除失败，请解锁重试" }
            reload()
          }
        }
    }.navigationTitle("考勤设置").onAppear { reload() }
      .onChange(of: draft) { _, _ in saved = false }
      .onChange(of: monitor) { _, _ in saved = false }
      .onChange(of: reminders) { _, _ in saved = false }
  }
  private var scheduleControls: some View {
    Section {
      Toggle(
        "限定起止日期",
        isOn: Binding(
          get: { draft.plan != nil },
          set: { enabled in
            draft.plan = enabled ? WorkPlan() : nil
          }))
      if let plan = Binding($draft.plan) {
        DatePicker("开始日期", selection: plan.first, displayedComponents: .date)
        DatePicker("结束日期（含）", selection: plan.last, displayedComponents: .date)
        Toggle("包含国务院指定的周末补班", isOn: plan.includeMakeup)
        Toggle("允许快捷指令检查打卡条件", isOn: plan.automation)
        if WorkPlan.key(plan.wrappedValue.last) > 20_271_231 {
          Text("2028 年起暂无假期安排，未覆盖日期将暂停自动化。").foregroundStyle(.orange)
        }
        if plan.wrappedValue.automation {
          DisclosureGroup("首次设置 · 快捷指令") {
            Text("先设置真实工作地点，开启始终定位与精确位置，保存本页。")
            Text(
              "在系统「快捷指令」建立两条每天立即运行的定时自动化，分别在北京时间 " + clock(draft.start) + " 和 " + clock(draft.end)
                + " 触发。")
            Text("第一步选「智能考勤 → 检查工作日打卡条件」。第二步添加「如果」，仅在结果为是时运行钉钉官方「考勤打卡」，否则不执行。")
            Text("时间窗口为设定时刻起 5 分钟。同一时段仅放行一次。未通过或钉钉要求解锁时请手动核对。更改班次后同步修改两条自动化。")
          }
        }
      }
    } header: {
      Text("工作日计划 · 北京时间")
    } footer: {
      Text("自动跳过国务院公布的 2026、2027 年放假日期。未收录年份暂停。按班次开始日选星期，跨夜下班遇放假或超出结束日期也跳过。此处不能关闭钉钉自身的极速打卡。")
    }
    .environment(\.timeZone, WorkPlan.calendar.timeZone)
    .environment(\.calendar, WorkPlan.calendar)
  }
  private func reload() {
    draft = service.data.policy
    monitor = service.data.monitoring
    reminders = service.data.reminders
    saved = false
  }
  private func time(_ label: String, _ value: Binding<Int>) -> some View {
    DatePicker(
      label,
      selection: Binding(
        get: {
          WorkPlan.calendar.date(
            from: DateComponents(
              year: 2001, month: 1, day: 15, hour: value.wrappedValue / 60,
              minute: value.wrappedValue % 60)) ?? Date()
        },
        set: { d in
          value.wrappedValue =
            WorkPlan.calendar.component(.hour, from: d) * 60
            + WorkPlan.calendar.component(.minute, from: d)
        }), displayedComponents: .hourAndMinute
    ).environment(\.timeZone, WorkPlan.calendar.timeZone)
  }
}
