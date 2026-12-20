# iPhone Control for macOS

macOS 14 及以上。SwiftUI 负责设备列表、预览、窗口工具栏和设置。镜像时用 WKWebView 加载包内 Rust Viewer，沿用项目的画面解码、手势、应用管理、界面元素和任务控制。设备范围跟随当前 iphone-control 实例，不扫描模拟器。

## 构建

在仓库根目录使用 Xcode 和 Rust 工具链运行 `apps/macos/build.sh`。也可指定同版本、同架构的现成二进制。

```sh
ICTL_BIN="$(command -v iphone-control)" apps/macos/build.sh
```

得到 `target/macos/iPhone Control.app`，可复制到「应用程序」。本地 ad hoc 签名，未公证。修改 Rust 或 Viewer 源码后应使用默认源码构建。若升级 Viewer，请检查 Desktop.js 使用的面板 ID、启动输出和 /api/daemon 的字段。

## 使用

- 打开 App，连接已信任的设备，点击「查看屏幕」。应用、界面元素和 AI 助手按钮也会开始镜像。点停止按钮返回预览。勾选自动镜像后，下次连接时生效。
- 设置里可复制 stdio MCP 配置。App 使用已有守护进程，若未运行则启动包内守护进程并在退出时关闭。后一种情况下请保持 App 打开。已有后台服务和其他控制台不受影响。
- 独立 Viewer 只监听本机随机端口，关闭 HTTP MCP。使用已有 owner 令牌在内存会话中登录。设备配对、签名、开发者模式等前置条件同主项目。需要交互式设置时可在终端运行包内的 `Contents/Helpers/iphone-control setup`。AI 任务需要另装并登录 Claude Code 或 Codex。
