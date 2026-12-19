import Foundation
import Security
import SwiftUI

private struct Record: Decodable {
  let userCheckTime: Int64
  let checkType, timeResult, locationResult: String?
  var title: String {
    let check = ["OnDuty": "上班", "OffDuty": "下班"]
    let time = [
      "Normal": "正常", "Late": "迟到", "Early": "早退", "Absenteeism": "旷工", "SeriousLate": "严重迟到",
      "NotSigned": "未打卡",
    ]
    let place = ["Normal": "范围内", "Outside": "范围外", "NotSigned": "未签到"]
    return [
      check[checkType ?? ""] ?? checkType ?? "未知类型",
      time[timeResult ?? ""] ?? timeResult ?? "无时间判定",
      place[locationResult ?? ""] ?? locationResult ?? "无地点判定",
    ].joined(separator: " · ")
  }
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
    completionHandler: @escaping (URLRequest?) -> Void
  ) {
    completionHandler(nil)
  }
}

private struct Access: Codable {
  let server: URL
  let token: String
  static var query: [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "SmartAttendance.read", kSecAttrAccount as String: "v1",
    ]
  }
  static func load() -> Access? {
    var q = query
    q[kSecReturnData as String] = true
    var item: CFTypeRef?
    guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let bytes = item as? Data
    else { return nil }
    return try? JSONDecoder().decode(Access.self, from: bytes)
  }
  static func remove() -> Bool {
    let result = SecItemDelete(query as CFDictionary)
    return result == errSecSuccess || result == errSecItemNotFound
  }
  func save() throws {
    let fields: [String: Any] = [
      kSecValueData as String: try JSONEncoder().encode(self),
      kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
    ]
    var result = SecItemUpdate(Self.query as CFDictionary, fields as CFDictionary)
    if result == errSecItemNotFound {
      result = SecItemAdd(Self.query.merging(fields) { _, v in v } as CFDictionary, nil)
    }
    guard result == errSecSuccess else { throw URLError(.cannotCreateFile) }
  }
  func fetch() async throws -> [Record] {
    var request = URLRequest(url: server.appending(path: "v1/today"), timeoutInterval: 22)
    request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
    let session = URLSession(configuration: .ephemeral)
    defer { session.invalidateAndCancel() }
    let (data, response) = try await session.data(for: request, delegate: NoRedirect())
    guard (response as? HTTPURLResponse)?.statusCode == 200 else {
      throw URLError(.badServerResponse)
    }
    return try JSONDecoder().decode([Record].self, from: data)
  }
}

struct Records: View {
  static func forget() -> Bool { Access.remove() }
  @State private var server = ""
  @State private var token = ""
  @State private var connected = false
  @State private var loading = false
  @State private var records: [Record] = []
  @State private var message = ""
  @Environment(\.scenePhase) private var phase

  var body: some View {
    Form {
      Section("今日打卡流水 · 北京时间") {
        Text(connected ? "已配置 " + server : "未配置企业只读服务，暂时无法查询。")
        Button("从钉钉查询") { Task { await query() } }.disabled(!connected || loading)
        if loading { ProgressView() }
        if !message.isEmpty { Text(message) }
        ForEach(Array(records.enumerated()), id: \.offset) { _, record in
          VStack(alignment: .leading) {
            Text(record.title)
            Text(
              Date(timeIntervalSince1970: Double(record.userCheckTime) / 1000)
                .formatted(date: .abbreviated, time: .standard)
            ).font(.caption)
          }
        }
      }
      Section {
        if connected {
          Button("删除连接凭据", role: .destructive) {
            if Access.remove() {
              connected = false
              server = ""
              records = []
              message = ""
            } else {
              message = "凭据删除失败"
            }
          }.disabled(loading)
        } else {
          TextField("https://企业服务域名", text: $server).keyboardType(.URL)
            .textInputAutocapitalization(.never).autocorrectionDisabled()
          SecureField("专用只读令牌", text: $token)
          Button("保存到本机钥匙串") { configure() }
        }
      } footer: {
        Text("只使用本人或受信任管理员部署的配套服务。请勿输入钉钉密码或应用密钥。流水时间以设备时区显示，最终考勤结论以钉钉为准。")
      }
    }.navigationTitle("钉钉流水")
      .onAppear {
        if let access = Access.load() {
          connected = true
          server = access.server.absoluteString
        }
      }
      .onChange(of: phase) { _, new in
        if new != .active {
          records = []
          token = ""
        }
      }
  }
  private func configure() {
    guard let url = URL(string: server), url.scheme == "https", url.host != nil,
      url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
      ["", "/"].contains(url.path), token.count >= 32
    else {
      message = "需提供 HTTPS 根地址及至少 32 位的令牌"
      return
    }
    do {
      try Access(server: url, token: token).save()
      token = ""
      connected = true
      message = ""
    } catch { message = "无法保存到钥匙串" }
  }
  @MainActor private func query() async {
    guard let access = Access.load(), !loading else {
      message = "请解锁并检查连接凭据"
      return
    }
    loading = true
    records = []
    message = ""
    defer { loading = false }
    do {
      let result = try await access.fetch()
      guard phase == .active else { return }
      records = result
      if result.isEmpty { message = "服务未返回本人的今日流水" }
    } catch { message = "无法查询，请检查网络、服务令牌及企业应用考勤权限。" }
  }
}
