# SingBox（macOS 菜单栏控制台）

一个用 Swift + SwiftUI 写的 macOS 菜单栏 App，用来管理 `~/sing-box` 里的 sing-box：

- 菜单栏常驻图标：一眼看出是否在运行（绿色实心盾牌 = 运行中，灰色带斜线 = 已停止，橙色 = 外部启动的进程）
- 完整的主菜单：编辑菜单提供 ⌘C / ⌘V / ⌘X / ⌘A / ⌘Z（⇧⌘Z）/ 删除，窗口菜单提供 ⌘W / ⌘M，App 菜单提供 ⌘Q、⌘H；配置界面里的输入框、JSON 编辑器、列表编辑器都可以正常复制粘贴与撤销
- 点击图标弹出 `NSPopover` 面板：吸附在图标正下方（带箭头，不会飘到屏幕中间）；**点面板外部（其它 App、桌面、自己的其它窗口）、再点一次图标、或按 Esc 都会自动收起**；右键图标有快捷菜单
- 菜单栏可选显示实时上下行速度
- 以 **root** 身份启动 / 停止 / 重启 sing-box（安装一次特权助手后无需重复输入密码；未安装时用系统授权窗口，等价于 `sudo`）
- 完整的配置编辑器（保留未知字段，不会因为编辑丢掉新版本选项）：
  - **出站**：vless / vmess / trojan / shadowsocks / hysteria2 / tuic / anytls / **ssh** / socks / http / wireguard / direct / block / selector / urltest
    - vless 支持 flow、TLS、uTLS 指纹、Reality（public_key / short_id）、transport、multiplex
    - ssh（SSH 隧道）支持 密码 / 私钥（内容或路径 + 口令）认证、host_key 固定、host_key_algorithms、
      client_version、cipher / mac / kex_algorithm（sing-box ≥ 1.14）、detour / domain_resolver 等拨号字段
  - **入站**：tun / socks / mixed / http / redirect / tproxy
  - **端点 endpoints**：wireguard（含 peers 列表编辑）、tailscale
  - **route.rules**：匹配条件 + 动作/出站，常用模板一键添加，支持高级 JSON
    - 出站选中 wireguard / tailscale 端点时，自动出现 `preferred_by`（填端点 tag，sing-box ≥ 1.13，改名会同步）
  - **route.rule_set**：local / remote / inline，内联规则编辑
  - **DNS**：服务器、规则、全局策略
  - **通用**：日志、route.final、Clash API、cache_file 等
  - **tag 只有定义处可以输入**：出站 / 入站 / 端点 / 规则集 / DNS 服务器的 `tag` 是唯一手填的地方；
    其余的引用（`route.final`、规则的 `outbound` / `inbound` / `rule_set` / `server`、`detour`、
    `download_detour`、`domain_resolver`、`dns.final`、selector / urltest 的候选出站等）都是从已有 tag 里选，
    改一个定义处的 tag 名字时会自动同步全部引用，不用再逐个排查
  - **其它联动项也做成了「选择 + 自动同步」**：
    - 删除出站 / 入站 / 规则集 / DNS 服务器时，列出被引用的位置，可以选择「删除并清理引用」
    - 切换规则动作（route / reject / resolve / sniff / hijack-dns）会自动清掉只属于旧动作的字段
    - 切换出站类型、传输层类型时保留两边都支持的字段，不再整块清空
    - 规则集 tag 改名时，`path` 里的 `.srs` 文件名、`url` 里的文件名会一起改，磁盘上的文件也会跟着改名
    - `protocol` / `network` / `query_type` / `clash_mode` 改成枚举选择（多选会保留未知值并标黄）
    - selector / urltest 会检查候选出站与默认出站是否一致、是否存在
    - 规则模板（直连、广告拦截、DNS 指向）用配置里真实存在的 tag，缺规则集时自动补一个
    - 设置页的下载代理从配置里的 socks / mixed 入站里选；Clash API 地址与配置不一致时会提示并可一键写入
  - **JSON**：整份配置直接编辑（带语法校验）
- 运行统计：实时上下行速度、累计流量、活动连接数、内存占用、速度曲线、连接明细（通过 sing-box 的 Clash API）
- 规则集更新：一键下载/更新 geosite、geoip 的 `.srs`，以及 gfwlist（自动 base64 解码并转换为 source rule-set）；可走本地 socks 代理下载
- 配置页顶部是加大号的 Tab（通用 / 入站 / 出站 / 端点 / 路由规则 / 规则集 / DNS / JSON），一行点到位
- 配置编辑器顶部有「保存并重启」：保存后立刻重启（未运行时为「保存并启动」），改完配置一键生效
- 配置保存前会做序列化自检，并保留 `config.json.bak`

## 构建

需要 macOS 14+ 和 Swift 工具链（Command Line Tools 即可，无需 Xcode）。

```bash
cd ~/Documents/sing-box-app
./build.sh            # 生成 build/SingBox.app
./build.sh --install  # 生成并复制到 /Applications
```

也可以直接：

```bash
open build/SingBox.app
```

## 首次使用

1. 启动 App，菜单栏出现盾牌图标，点击打开面板。
2. 面板里点击 **“安装后台服务（需要一次授权）”**，输入一次管理员密码。
   > 之后如果升级了 App，helper 二进制也需要更新：到「设置 → 特权控制服务」点一次
   > **“重新安装 / 更新后台服务”** 即可（同样只需一次授权）。
   安装内容：
   - `/Library/PrivilegedHelperTools/com.singbox.app.helper`
   - `/Library/LaunchDaemons/com.singbox.app.helper.plist`（开机自动启动）
   之后所有“启动/停止/重启”都由这个 root 守护进程执行，不再弹密码。
3. 在 **设置** 里确认 `sing-box` 可执行文件和配置文件路径（默认自动识别 `~/sing-box/bin/sing-box`、`~/sing-box/etc/config.json`）。
4. 点 **启动 Sing-Box**。

> 如果不想安装后台服务：直接点启动也可以，App 会通过 `osascript ... with administrator privileges`
> 以 root 身份执行（每次操作需要输入密码），效果同上。

### 统计功能

流量统计依赖 sing-box 的 Clash API。App 在启动前如果发现配置里没有
`experimental.clash_api.external_controller`，会自动补上（默认 `127.0.0.1:9090`）并保存，
可以在「设置 → 启动时自动写入 Clash API 配置」里关闭。

## 配置编辑器使用说明

- 左侧列表选择条目，右侧是表单；左下角 `+` 添加、🗑 删除、⬆⬇ 排序、复制。
- 每个条目底部都有 **“高级：直接编辑该条目的 JSON”**，表单覆盖不到的字段可以在那里改（不会被丢掉）。
- 修改后点 **保存**，再用 **保存并校验** 跑一次 `sing-box check`。
- `config.json.bak` 是上一次保存前的备份。
- 出站/入站/端点切换类型时会重建该条目（保留 tag），避免残留字段导致校验失败。

### SSH 隧道出站

“出站 → + → ssh” 会生成一条 SSH 隧道出站，表单分成三块：

- **服务器 / 认证**：`server`、`server_port`（默认 22）、`user`（默认 root）、`password`，
  以及私钥三种写法：`private_key`（直接粘贴 PEM 内容，会保留换行）、
  `private_key_path`（如 `$HOME/.ssh/id_ed25519`）、`private_key_passphrase`。
  密码和私钥可以都填，sing-box 会依次尝试。
- **SSH 选项**：`host_key`（留空 = 接受任意主机密钥，填了则必须匹配）、`host_key_algorithms`、
  `client_version`、`cipher` / `mac` / `kex_algorithm`（这三项需要 sing-box ≥ 1.14）。
- **拨号 dial**：`detour`（先走哪个出站再连 SSH，比如 `direct` 或某个节点）、
  `domain_resolver`、`connect_timeout`、`tcp_fast_open`。

示例（`route.rules` 里把想走 SSH 的流量指向它即可，也可以放进 selector / urltest 的候选）：

```json
{
  "type": "ssh",
  "tag": "ssh-jump",
  "server": "jump.example.com",
  "server_port": 22,
  "user": "tunnel",
  "private_key_path": "$HOME/.ssh/id_ed25519",
  "detour": "direct"
}
```

注意：SSH 出站只承载 TCP，UDP 流量（QUIC、DNS over UDP 等）不会经由它转发；
`detour` 是出站引用，改 `direct` / 节点的 tag 名字会自动同步。

### 更新 geosite / geoip

「规则集 → 在线更新 geosite / geoip」：

- 上半部分列出配置里已有的规则集：
  - local + binary：按 tag 自动映射到
    `SagerNet/sing-geosite`（`geosite-*`）或 `SagerNet/sing-geoip`（`geoip-*`）的 `.srs` 并覆盖本地文件
  - gfwlist：下载 gfwlist 并转换为 source 格式 JSON
  - remote：由 sing-box 自己按 `update_interval` 更新，无需手动处理
- 下半部分可以从推荐列表里挑规则集，下载到配置目录并自动添加到 `route.rule_set`
- 如果 GitHub 被墙：设置里勾选“通过本地代理下载规则集”，代理地址默认取 `127.0.0.1:1080`（可“从配置中探测”）

规则文件更新后需要重启 sing-box 生效，更新面板里有重启按钮。

## 文件与日志

| 内容 | 路径 |
| --- | --- |
| App | `build/SingBox.app` |
| 特权助手 | `/Library/PrivilegedHelperTools/com.singbox.app.helper` |
| 控制 socket | `~/Library/Application Support/SingBoxApp/control.sock`（0600，仅当前用户） |
| sing-box 日志 | `~/Library/Application Support/SingBoxApp/logs/sing-box.log` |
| 助手日志 | `/var/log/com.singbox.app.helper.log` |

## 安全说明

- 控制守护进程以 root 运行，只接受白名单命令：`ping / status / start / stop / restart / clearlog`，
  不接受任意命令或任意路径以外的参数（路径由 App 传入，但只作为 sing-box 的参数）。
- socket 位于用户私有目录，权限 `0600` 且校验对端 UID，其他用户无法连接。
- 卸载：「概览 / 设置」里的“卸载服务”，或
  `sudo launchctl bootout system/com.singbox.app.helper && sudo rm -f /Library/PrivilegedHelperTools/com.singbox.app.helper /Library/LaunchDaemons/com.singbox.app.helper.plist`

## 开发

```bash
swift build                                  # 调试构建
swift build -c release
.build/debug/SingBoxApp --render-previews /tmp/previews   # 离屏渲染界面截图
.build/debug/SingBoxApp --selftest                        # 配置读写/规则更新/gfwlist 自检
.build/debug/SingBoxApp --stats-test                      # 通过助手启动 sing-box 并验证 Clash API
.build/debug/SingBoxApp --control-test /path/config.json  # 走 AppState 的启动/重启/停止流程
.build/debug/SingBoxApp --popover-test                    # 打印状态栏图标与弹出面板的实际位置
```

界面全部可以离屏渲染成 PNG 逐一检查（`--render-previews`），包括弹出面板、概览、
配置编辑器各 tab、统计、日志、设置，以及浅色/深色菜单栏下的状态图标。

> 说明：本机只安装了 Command Line Tools，没有 Xcode，SDK 里的 `@State` 是一个需要
> Xcode 插件 `SwiftUIMacros` 的宏，无法编译。因此 `Sources/SingBoxApp/ViewState.swift`
> 用 `@StateObject` 实现了一个等价的 `@VState`，视图里用它代替 `@State`。
> 如果你用完整 Xcode 构建，可以把 `@VState` 换回 `@State`。

目录结构：

```
Sources/SingBoxCore/    JSON 模型、配置路径、控制协议、Clash API、规则更新
Sources/singbox-helper/ root 控制守护进程（launchd）
Sources/SingBoxApp/     SwiftUI 应用（AppState / 视图 / 配置编辑器）
build.sh                生成 .app
Tools/make_icon.swift   生成图标
```
