import SwiftUI
import WebKit

@main
struct DesktopApp: App {
  @StateObject private var controller = Controller()
  var body: some Scene {
    Window("iPhone Control", id: "main") {
      Workspace(c: controller)
        .frame(minWidth: 870, minHeight: 600)
        .preferredColorScheme(.dark)
        .onAppear { controller.start() }
        .onDisappear { controller.stop() }
        .onReceive(
          NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)
        ) { _ in controller.stop() }
    }
    .defaultSize(width: 1260, height: 820)
    .windowToolbarStyle(.unified)
  }
}

struct Viewer: NSViewRepresentable {
  let view: WKWebView
  func makeNSView(context: Context) -> WKWebView { view }
  func updateNSView(_ nsView: WKWebView, context: Context) {}
}

struct Workspace: View {
  @ObservedObject var c: Controller
  @State private var filter = ""
  @State private var settings = false
  @State private var copied = false
  @FocusState private var searching: Bool
  var matches: [Device] {
    (c.snapshot?.devices ?? []).filter {
      filter.isEmpty
        || [$0.title, $0.model_name ?? "", $0.id, $0.os].joined(separator: " ")
          .localizedCaseInsensitiveContains(filter)
    }
  }
  var body: some View {
    NavigationSplitView {
      VStack(spacing: 0) {
        ScrollView {
          VStack(alignment: .leading, spacing: 2) {
            Text("设备").font(.caption.bold()).foregroundStyle(.secondary).padding(.leading, 6)
            ForEach(matches) { device in
              let active = device.id == c.current?.id
              Button {
                c.select(device)
              } label: {
                HStack(spacing: 9) {
                  Image(systemName: device.tablet ? "ipad" : "iphone").font(.title2)
                    .frame(width: 32, height: 32).background(
                      .white.opacity(0.09), in: RoundedRectangle(cornerRadius: 8)
                    )
                    .overlay(alignment: .bottomTrailing) {
                      Circle().fill(active && c.mirroring ? .green : .gray).frame(
                        width: 9, height: 9)
                    }
                  VStack(alignment: .leading, spacing: 3) {
                    Text(device.title).fontWeight(.semibold)
                    Text(device.elsewhere?["label"] ?? device.model_name ?? device.model ?? "")
                      .font(.caption).opacity(0.72)
                  }.lineLimit(1)
                  Spacer(minLength: 0)
                  VStack(alignment: .trailing, spacing: 4) {
                    Text(device.ios ?? "")
                    if !device.link.isEmpty {
                      Image(systemName: device.link == "USB" ? "cable.connector" : "wifi")
                    }
                  }.font(.caption).opacity(0.8)
                }.padding(7).background(
                  active ? Color.blue : .clear, in: RoundedRectangle(cornerRadius: 9))
              }.buttonStyle(.plain).disabled(
                c.switching || device.elsewhere != nil
                  || (!active && (c.snapshot?.fixed == true || c.snapshot?.no_switch == true)))
            }
            if matches.isEmpty {
              Text(filter.isEmpty ? "正在查找设备…" : "无匹配设备").foregroundStyle(.secondary).padding(8)
            }
          }.padding(10)
        }
        Divider()
        HStack {
          Image(systemName: "line.3.horizontal.decrease")
          TextField("过滤（⌘F）", text: $filter).textFieldStyle(.plain).focused($searching)
          if !filter.isEmpty {
            Button {
              filter = ""
            } label: {
              Image(systemName: "xmark.circle.fill")
            }.buttonStyle(.plain)
          }
        }.padding(8).background(.quaternary, in: Capsule()).padding(10)
      }
      .navigationSplitViewColumnWidth(min: 210, ideal: 250, max: 360)
    } detail: {
      Group {
        if let error = c.failure {
          VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle").font(.largeTitle).foregroundStyle(.yellow)
            Text(error).multilineTextAlignment(.center)
            Button("重新连接") { c.start() }
          }
        } else if c.switching || c.snapshot == nil {
          ProgressView("正在连接…")
        } else if let d = c.current {
          if let web = c.web, c.mirroring {
            ZStack {
              Viewer(view: web).id(ObjectIdentifier(web)).opacity(c.ready ? 1 : 0)
              if !c.ready { ProgressView("正在打开镜像…") }
            }
          } else {
            HStack(spacing: 0) {
              Preview(device: d, c: c).frame(maxWidth: .infinity, maxHeight: .infinity)
              if c.inspecting {
                Divider()
                Form {
                  Section("设备信息") {
                    LabeledContent("名称", value: d.title)
                    LabeledContent("机型", value: d.model_name ?? d.model ?? "")
                    LabeledContent("系统", value: d.os)
                    LabeledContent("连接", value: d.link)
                    LabeledContent("状态", value: c.snapshot?.state_text ?? "")
                  }
                  Section("设备标识") { Text(d.id).font(.caption.monospaced()).textSelection(.enabled) }
                }.formStyle(.grouped).frame(width: 290)
              }
            }
          }
        } else {
          VStack(spacing: 16) {
            Image(systemName: "cable.connector").font(.system(size: 58)).foregroundStyle(.secondary)
            Text(c.snapshot?.state_text ?? "未连接设备").font(.title2.bold())
            Text("请用 USB 连接 iPhone 或 iPad，解锁并信任这台 Mac。").foregroundStyle(.secondary)
            Button("重新检测") { c.start() }
          }
        }
      }.frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(red: 0.133, green: 0.129, blue: 0.145))
        .navigationTitle(c.current?.title ?? "iPhone Control")
        .navigationSubtitle(
          [c.current?.os, c.current?.link].compactMap { $0 }.filter { !$0.isEmpty }.joined(
            separator: " · ")
        )
        .toolbar {
          ToolbarItem {
            if c.mirroring {
              Button {
                c.endMirror()
                c.inspecting = false
              } label: {
                Label("停止镜像", systemImage: "stop.circle")
              }.help("停止镜像")
            }
          }
          ToolbarItem {
            Button {
              if !c.mirroring { c.panel = .status }
              c.inspecting.toggle()
              c.updatePanel()
            } label: {
              Label("检查器", systemImage: "sidebar.right")
            }.help("显示或隐藏检查器").keyboardShortcut("0", modifiers: [.option, .command])
          }
          ToolbarItemGroup {
            Button {
              settings.toggle()
              copied = false
            } label: {
              Label("设置", systemImage: "slider.horizontal.3")
            }.help("设置与 MCP 接入")
              .popover(isPresented: $settings) {
                VStack(alignment: .leading, spacing: 16) {
                  Text("iPhone Control").font(.headline)
                  Toggle("连接后自动镜像", isOn: $c.automatic)
                  Divider()
                  Text("本机 MCP").font(.headline)
                  Text("将配置粘贴到支持 stdio 的客户端。移动 App 后请重新复制。").foregroundStyle(.secondary)
                  Button(copied ? "已复制" : "复制 MCP 配置") {
                    let json = [
                      "mcpServers": [
                        "iphone": ["command": Controller.executable.path, "args": ["mcp"]]
                          as [String: Any]
                      ]
                    ]
                    if let data = try? JSONSerialization.data(
                      withJSONObject: json, options: [.prettyPrinted, .withoutEscapingSlashes])
                    {
                      NSPasteboard.general.clearContents()
                      NSPasteboard.general.setString(
                        String(decoding: data, as: UTF8.self), forType: .string)
                      copied = true
                    }
                  }
                  Divider()
                  Button("重新连接服务") {
                    settings = false
                    c.start()
                  }
                }.padding(20).frame(width: 288)
              }
            ForEach(Panel.allCases, id: \.self) { p in
              Button {
                c.inspecting = c.panel == p ? !c.inspecting : true
                c.panel = p
                if p != .status { c.mirror() }
                c.updatePanel()
              } label: {
                Label(p.label, systemImage: p.icon)
              }
              .help(p == .status || c.mirroring ? p.label : "开始镜像并打开" + p.label)
              .disabled(c.current == nil)
              .foregroundStyle(c.inspecting && c.panel == p ? Color.blue : Color.primary)
            }
          }
        }
    }
    .background(Button("过滤") { searching = true }.keyboardShortcut("f").hidden())
  }
}

struct Preview: View {
  let device: Device
  @ObservedObject var c: Controller
  var body: some View {
    VStack(spacing: 0) {
      let radius: CGFloat = device.tablet ? 16 : 26
      RoundedRectangle(cornerRadius: radius, style: .continuous)
        .fill(
          LinearGradient(
            colors: [
              Color(red: 0.23, green: 0.54, blue: 0.81), Color(red: 0.36, green: 0.69, blue: 0.94),
            ], startPoint: .topLeading, endPoint: .bottomTrailing)
        )
        .overlay(alignment: .top) {
          if !device.tablet { Capsule().fill(.black).frame(width: 43, height: 13).padding(.top, 8) }
        }
        .frame(width: device.tablet ? 220 : 136, height: 294)
        .overlay(
          RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(
            .black, lineWidth: 4)
        )
        .overlay(
          RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(.gray, lineWidth: 1.6)
        )
        .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
      Text(device.title).font(.system(size: 18, weight: .bold)).padding(.top, 24)
      Text(device.os).foregroundStyle(.secondary).padding(.top, 6)
      Button {
        c.mirror()
      } label: {
        Label("查看屏幕", systemImage: "rectangle.on.rectangle").fontWeight(.semibold).padding(
          .horizontal, 7)
      }.buttonStyle(.borderedProminent).controlSize(.large).tint(.blue).padding(.top, 22)
        .keyboardShortcut(.return, modifiers: [])
      Toggle("自动镜像设备", isOn: $c.automatic).toggleStyle(.checkbox).font(.caption).foregroundStyle(
        .secondary
      ).padding(.top, 16)
    }
  }
}
