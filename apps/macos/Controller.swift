import SwiftUI
import WebKit

struct Device: Decodable, Identifiable {
  let udid: String
  let name, model, model_name, ios, family: String?
  let links: [String]?
  let elsewhere: [String: String]?
  var id: String { udid }
  var tablet: Bool { family == "ipad" }
  var title: String { name ?? model_name ?? model ?? udid }
  var link: String {
    links?.contains("usb") == true ? "USB" : links?.contains("wifi") == true ? "Wi-Fi" : ""
  }
  var os: String { (tablet ? "iPadOS " : "iOS ") + (ios ?? "") }
}
struct Snapshot: Decodable {
  let devices: [Device]
  let device: Device?
  let state_text: String?
  let fixed, no_switch: Bool
}

enum Panel: String, CaseIterable {
  case status, apps, elements, agent
  var icon: String {
    switch self {
    case .status: "info.circle"
    case .apps: "square.grid.2x2"
    case .elements: "square.3.layers.3d"
    case .agent: "sparkles"
    }
  }
  var label: String {
    switch self {
    case .status: "设备信息"
    case .apps: "应用"
    case .elements: "界面元素"
    case .agent: "AI 助手"
    }
  }
}

@MainActor
final class Controller: NSObject, ObservableObject, WKNavigationDelegate {
  static let executable = Bundle.main.bundleURL.appendingPathComponent(
    "Contents/Helpers/iphone-control")
  @Published var snapshot: Snapshot?
  @Published var failure: String?
  @Published var switching = false
  @Published var mirroring = false
  @Published var panel: Panel = .status
  @Published var inspecting = false
  @Published var ready = false
  @AppStorage("autoMirror") var automatic = false
  var current: Device? {
    guard let d = snapshot?.device else { return nil }
    return snapshot?.devices.first { $0.id == d.id } ?? d
  }
  private var viewer: Process?
  private var daemon: Process?
  private var monitor: Task<Void, Never>?
  private var base: URL?
  private var session = URLSession(configuration: .ephemeral)
  private var startup: Task<Void, Never>?
  private(set) var web: WKWebView?

  private func command(_ args: [String]) -> Process {
    let p = Process()
    p.executableURL = Self.executable
    p.arguments = args
    var env = ProcessInfo.processInfo.environment
    for key in env.keys where key.hasPrefix("IPHONE_CONTROL_VIEWER_") {
      env.removeValue(forKey: key)
    }
    env["IPHONE_CONTROL_VIEWER_LAN"] = "false"
    let home = NSHomeDirectory()
    let nvm = home + "/.nvm/versions/node"
    let node = (try? FileManager.default.contentsOfDirectory(atPath: nvm))?.sorted {
      $0.compare($1, options: .numeric) == .orderedDescending
    }.first
    let paths = [
      env["PATH"], "/opt/homebrew/bin", "/usr/local/bin", home + "/.local/bin",
      node.map { nvm + "/" + $0 + "/bin" },
    ]
    env["PATH"] = paths.compactMap { $0 }.joined(separator: ":")
    p.environment = env
    p.standardInput = FileHandle.nullDevice
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    return p
  }

  private func run(_ args: [String]) async throws -> String {
    let process = command(args)
    let pipe = Pipe()
    process.standardOutput = pipe
    try process.run()
    var result = ""
    for try await line in pipe.fileHandleForReading.bytes.lines { result += line + "\n" }
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { throw URLError(.cannotConnectToHost) }
    return result
  }

  func stop() {
    startup?.cancel()
    monitor?.cancel()
    endMirror()
    session.invalidateAndCancel()
    for p in [viewer, daemon].compactMap({ $0 }) where p.isRunning { p.interrupt() }
    viewer = nil
    daemon = nil
    base = nil
    snapshot = nil
  }

  func start() {
    stop()
    failure = nil
    let config = URLSessionConfiguration.ephemeral
    config.timeoutIntervalForRequest = 5
    config.connectionProxyDictionary = [:]
    session = URLSession(configuration: config)
    startup = Task {
      do {
        if (try? await run(["status"])) == nil {
          try Task.checkCancellation()
          let p = command(["daemon"])
          try p.run()
          daemon = p
        }
        try Task.checkCancellation()
        // Use the port actually bound by this child, never an existing listener.
        let p = command(["viewer", "--port", "0", "--mcp", "false", "--tls", "off"])
        let pipe = Pipe()
        p.standardOutput = pipe
        viewer = p
        try p.run()
        for try await line in pipe.fileHandleForReading.bytes.lines {
          try Task.checkCancellation()
          guard base == nil, let range = line.range(of: "http://127.0.0.1:"),
            let port = UInt16(line[range.upperBound...].prefix(while: { $0.isNumber })),
            let url = URL(string: "http://127.0.0.1:\(port)/")
          else { continue }
          let output = try await run(["viewer", "token"])
          try Task.checkCancellation()
          guard p.isRunning, let token = output.split(separator: "\n").dropFirst().first else {
            throw URLError(.userAuthenticationRequired)
          }
          var login = URLRequest(url: url.appendingPathComponent("login"))
          login.httpMethod = "POST"
          login.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
          login.httpBody = Data(("token=" + token.trimmingCharacters(in: .whitespaces)).utf8)
          _ = try await session.data(for: login)
          try Task.checkCancellation()
          guard session.configuration.httpCookieStorage?.cookies(for: url)?.isEmpty == false else {
            throw URLError(.userAuthenticationRequired)
          }
          base = url
          monitor = Task { await poll(url) }
        }
        throw URLError(.networkConnectionLost)
      } catch {
        if !Task.isCancelled {
          stop()
          failure = "本地控制台启动失败，请重试。\n" + error.localizedDescription
        }
      }
    }
  }

  private func poll(_ url: URL) async {
    var failures = 0
    while !Task.isCancelled {
      do {
        var req = URLRequest(url: url.appendingPathComponent("api/daemon"))
        req.setValue("zh", forHTTPHeaderField: "X-Ictl-Lang")
        let (data, response) = try await session.data(for: req)
        try Task.checkCancellation()
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
          throw URLError(.badServerResponse)
        }
        let next = try JSONDecoder().decode(Snapshot.self, from: data)
        if next.device?.id != current?.id {
          endMirror()
          snapshot = next
          if automatic && current != nil { mirror() }
        } else {
          snapshot = next
        }
        failures = 0
      } catch {
        if Task.isCancelled { return }
        failures += 1
        if failures >= 4 {
          endMirror()
          failure = "无法读取设备列表，请检查后台服务。\n" + error.localizedDescription
          return
        }
      }
      try? await Task.sleep(for: .seconds(2))
    }
  }

  func select(_ device: Device) {
    guard !switching, device.id != current?.id else { return }
    switching = true
    endMirror()
    Task {
      defer { switching = false }
      do { _ = try await run(["select", device.id]) } catch { failure = "无法切换设备，请检查设备连接和当前任务。" }
    }
  }

  func mirror() {
    guard let url = base, current != nil, !mirroring else { return }
    let config = WKWebViewConfiguration()
    config.websiteDataStore = .nonPersistent()
    let view = WKWebView(frame: .zero, configuration: config)
    view.navigationDelegate = self
    view.appearance = NSAppearance(named: .darkAqua)
    view.underPageBackgroundColor = .windowBackgroundColor
    web = view
    mirroring = true
    Task {
      for cookie in session.configuration.httpCookieStorage?.cookies(for: url) ?? [] {
        await config.websiteDataStore.httpCookieStore.setCookie(cookie)
      }
      if view === web { view.load(URLRequest(url: url)) }
    }
  }

  func endMirror() {
    web?.navigationDelegate = nil
    web?.stopLoading()
    web = nil
    inspecting = false
    panel = .status
    mirroring = false
    ready = false
  }

  func updatePanel() {
    let mode = inspecting ? panel.rawValue : "screen"
    web?.evaluateJavaScript("window.desktopPanel?.('\(mode)')")
  }
  func webView(
    _ view: WKWebView, decidePolicyFor action: WKNavigationAction,
    decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
  ) {
    let url = action.request.url
    decisionHandler(url == base && action.targetFrame?.isMainFrame == true ? .allow : .cancel)
  }
  func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) {
    guard let script = Bundle.main.url(forResource: "Desktop", withExtension: "js"),
      let source = try? String(contentsOf: script, encoding: .utf8)
    else {
      failure = "找不到桌面界面资源"
      return
    }
    view.evaluateJavaScript(source) { [weak self] _, error in
      guard let self, view === self.web else { return }
      if let error {
        self.failure = error.localizedDescription
        self.endMirror()
        return
      }
      self.updatePanel()
      self.ready = true
    }
  }
  func webView(
    _ view: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
    withError error: Error
  ) {
    failure = error.localizedDescription
    endMirror()
  }
  func webView(_ view: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
    failure = error.localizedDescription
    endMirror()
  }
  func webViewWebContentProcessDidTerminate(_ view: WKWebView) { endMirror() }
}
