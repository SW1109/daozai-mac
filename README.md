<p align="center"><img src="docs/assets/daozai-icon.png" width="88" height="88" alt="岛仔应用图标"></p>

<h1 align="center">岛仔 macOS 版 · Daozai for Mac</h1>

<p align="center"><strong>MacBook 刘海上的灵动岛</strong></p>

<p align="center">平时贴着刘海，鼠标靠近就展开。听歌歌词双控、液态玻璃与虹彩光浪皮肤、AI 额度、外设电量、日程月历与验证码，一抬眼就能看到。</p>

<p align="center">
  <a href="https://github.com/SW1109/daozai-mac/releases/latest"><strong>下载 Mac 版</strong></a> ·
  <a href="#功能预览">功能预览</a> ·
  <a href="#版本对比">版本对比</a> ·
  <a href="CHANGELOG.md">更新记录</a> ·
  <a href="https://github.com/SW1109/daozai-mac/issues">反馈问题</a>
</p>

<p align="center">Apple 芯片 · macOS 14+ · SwiftUI 原生社区移植</p>

![岛仔 Mac 音乐页，左侧控制播放，右侧滚动显示同步歌词](docs/assets/gallery/music.webp)

## 功能预览

下图来自 Mac 版界面，邮件、歌词、账号和系统读数均为演示数据。

**v0.21.3 额度查询修复。** Antigravity 后台查询会拦截浏览器启动。联网失败时延后重试，登录失效时暂停该账号的自动查询。额度页保留上次读数并显示失败原因。[发布说明](https://github.com/SW1109/daozai-mac/releases/tag/v0.21.3)

### v0.21.1 – v0.21.2 新增

- **三款动态主题皮肤。** 新增「液态玻璃」（原生水滴光学层与指针动态折射）、「虹彩光浪」（黑曜石渐透与双层五色流光波浪）与「透明标」（收起全透明）。
- **音乐歌词双控与顺滑进度。** 可分别控制展开音乐页滚动歌词显隐与收起态单行歌词快捷开关；暂无同步歌词自动回退歌名，拖动进度防回弹、切歌即时归零。
- **全外设电量与耳机直读。** 接入系统配件电源直读（与菜单栏同源，覆盖 `HUAWEI FreeBuds` 等耳机），支持罗技全系 2.4G 接收器及有线/双模鼠标电压换算，并扩展雷蛇、赛睿、华硕 ROG 等大牌外设识别。
- **AI 额度增强与统一凭据保险箱。** 支持调整账号展示顺序、原生配色子菜单与 `Antigravity CLI` 兼容；全应用敏感凭据合并存入单条「岛仔凭据保险箱」钥匙串记录并缓存内存，多账号也只需授权一次。
- **月历放大与交互细节。** 日程页月历与展开画布舒展放大并修复年份千位逗号；沿用 `v0.21.0` 的胶囊默认外观、分场景窗口避让、菜单直达与 `⌘1` 至 `⌘9` 快捷键及跨屏拖动。

### 邮件与验证码

在刘海展开邮件、查看未读和回收站，验证码可以点按复制。可按邮箱和起始日期筛选已加载的邮件，也可以同时开启「只看未读」。

![邮件页选择 studio@example.com 并应用起始日期筛选，列表显示该邮箱的邮件](docs/assets/gallery/mail.webp)

<details>
<summary>查看验证码与消息提醒</summary>

<p align="center">
  <img src="docs/assets/gallery/codes.webp" width="390" alt="验证码页显示邮件和短信验证码，可点按复制">
  <img src="docs/assets/gallery/messages.webp" width="390" alt="消息页列出微信和飞书的 Dock 未读数量">
</p>

</details>

### 六款精选皮肤与两种岛形

液态玻璃（macOS 26+ 原生水滴光学透视）、虹彩光浪（黑曜石渐透五色流光）、极光夜幕（深邃墨蓝双层极光丝带）、深空柔雾（顶黑渐透与光标柔光）、冰霜浅玻（通透浅底深墨字）与经典纯黑。岛体可选刘海形或胶囊形，展开大小可在 80%–140% 之间调节，无刘海屏幕支持顶部或底部停靠。

<p align="center">
  <img src="docs/assets/gallery/skin-cream.webp" width="390" alt="奶油皮肤，暖白背景与深棕文字">
  <img src="docs/assets/gallery/skin-fluid.webp" width="390" alt="悬浮云皮肤，半透明背景与封面氛围光">
</p>

<details>
<summary>查看经典和两款毛玻璃皮肤</summary>

<p align="center">
  <img src="docs/assets/gallery/skin-classicBlack.webp" width="390" alt="经典皮肤，黑色岛体与白色文字">
  <img src="docs/assets/gallery/skin-glassLight.webp" width="390" alt="浅色毛玻璃皮肤">
  <img src="docs/assets/gallery/skin-darkGlass.webp" width="390" alt="深色毛玻璃皮肤">
</p>

</details>

### 日程与专注

日历、待办和番茄计时都可以在岛上操作。置物架留住临时文件，剪贴板历史可固定常用文字。

<p align="center">
  <img src="docs/assets/gallery/agenda.webp" width="390" alt="日程页左侧是月历，右侧是当天的会议和日程">
  <img src="docs/assets/gallery/focus.webp" width="390" alt="专注页显示番茄计时和当天完成次数">
</p>

<details>
<summary>查看待办、健康提醒和置物架</summary>

<p align="center">
  <img src="docs/assets/gallery/todo.webp" width="390" alt="待办页显示完成进度和任务清单">
  <img src="docs/assets/gallery/health.webp" width="390" alt="健康页显示当天饮水量和每小时记录">
  <img src="docs/assets/gallery/shelf.webp" width="390" alt="文件置物架及剪贴板历史切换入口">
</p>

</details>

### 一眼看状态

天气、蓝牙电量、系统性能和 AI 额度各有专页。常用信息可以放在收起的岛体旁，点按进入对应页面。

<p align="center">
  <img src="docs/assets/gallery/weather.webp" width="390" alt="天气页显示实况、日出日落和七日预报">
  <img src="docs/assets/gallery/performance.webp" width="390" alt="性能页显示 CPU、内存、网络和磁盘的读数与曲线">
</p>

<details>
<summary>查看无线设备、AI 额度和今日页</summary>

<p align="center">
  <img src="docs/assets/gallery/devices.webp" width="390" alt="无线设备页显示耳机、键盘与触控板电量">
  <img src="docs/assets/gallery/quota.webp" width="390" alt="AI 额度页显示 Codex 周期额度和 DeepSeek 余额">
  <img src="docs/assets/gallery/today.webp" width="390" alt="今日页集中显示时间、天气、电量和下一项日程">
</p>

</details>

## 下载安装

在发布页选择 `.dmg` 安装包，打开后把「Daozai」拖进「应用程序」，再双击打开。把鼠标移到屏幕顶端的小岛即可展开，也可以用菜单栏的胶囊图标打开设置。[GitHub Releases](https://github.com/SW1109/daozai-mac/releases/latest)

首次打开若被 macOS 拦截，关闭提示后到「系统设置 → 隐私与安全性」点「仍要打开」并确认。之后可直接打开。通过 DMG 安装后，岛仔会检查更新，也可在「设置 → 关于」手动检查。[功能权限](#3-权限)

## 版本对比

| 功能 | v0.20.0 | v0.21.0 | v0.21.2 |
| --- | --- | --- | --- |
| 窗口避让 | 全屏时隐藏 | 菜单可分别控制全屏、普通窗口避让 | 菜单可分别控制全屏、普通窗口避让 |
| 页面切换 | 岛上图标、滚轮 | 增加菜单直达与键盘数字快捷键 | 菜单直达、快捷键与日程月历放大 |
| 多显示器 | 在设置里指定 | 支持拖动日期跨屏停靠 | 支持拖动日期跨屏停靠 |
| 外观皮肤 | 5 款皮肤，默认刘海形 | 默认胶囊，保留已保存选择 | 8 款皮肤（新增液态玻璃、虹彩光浪、透明标） |
| 歌词与进度 | 音乐页默认显示歌词 | 音乐页歌词滚动 | 展开/收起双控歌词、拖动防回弹、切歌归零 |
| 无线电量 | 蓝牙设备 | 增加部分罗技 USB 接收器外设 | 系统配件电源直读 + 罗技全系及主流大牌接收器/有线外设 |
| 凭据与额度 | 分散钥匙串存储 | 新增多平台 AI 额度 | 统一「岛仔凭据保险箱」单条授权 + 账号排序/配色菜单 |

[v0.21.2 发布说明](https://github.com/SW1109/daozai-mac/releases/tag/v0.21.2) · [v0.21.0 → v0.21.2 源码差异](https://github.com/SW1109/daozai-mac/compare/v0.21.0...v0.21.2)

## 开发与实现

基于 MIT 许可的 [岛仔 Windows 原版](https://github.com/Renly1994/xiaotang-daozai)移植。开发者可查看[从源码编译](#2-编译运行)、[功能权限](#3-权限)和[与原版的对应关系](#7-与岛仔-windows-版的对应关系)。

## 1. 准备环境

| 工具 | 是否必需 | 安装 |
|---|---|---|
| Xcode 或 Command Line Tools | 必需 | `xcode-select --install`（约 1–2 GB），或在 App Store 安装 Xcode |
| Rust | 可选（不装也能跑，农历改用系统实现、不显示节气） | `curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs \| sh` |

```bash
make doctor        # 检查环境
```

> **只装了 Command Line Tools 时的注意事项**
> 新版 macOS SDK 里，SwiftUI 的 `@State` 等写法改成了宏实现，宏插件（SwiftUIMacros）只随完整版 Xcode 提供。
> 本项目因此不使用 `@State`、`@Environment`、`@AppStorage`、`@Observable`、`#Preview` 这类宏，
> 界面状态统一放在 `ObservableObject` 里，用 `@ObservedObject` / `@Published` 传给视图。
> 新增代码请保持这个约定；如果装了完整版 Xcode，可以放开限制。
> 否则编译会报：`external macro implementation type 'SwiftUIMacros.StateMacro' could not be found`。

## 2. 编译运行

开发时：

```bash
make run           # 编译并运行调试版（Ctrl+C 退出）
make selftest      # 自检：验证码、邮件、天气、歌词、播放器接口等
```

`make run` 会先自动编译播放器接口（用系统自带的 clang，几秒钟）。编译失败不影响运行，只是退回只支持「音乐」和 Spotify。

日常使用，安装成 .app：

```bash
make signing-cert  # 只需一次：生成本机签名证书，之后重新安装不会丢系统权限（会弹窗要登录密码）
make install       # 打包、装进「应用程序」、替换并重启正在运行的旧版本
```

- 同一时间只会运行一个岛仔：已经有一个在运行时，再次启动（双击 .app 或 `make run`）只会让刘海处提示「岛仔已经在运行」。
- 以 .app 运行后，日历、短信等权限需要给「岛仔」重新允许一次（之前给「终端」的授权不会带过来）。
- 开机自动启动：设置 → 通用 → 登录时启动（需要先 `make install`）。
- 卸载：`make uninstall`（保留设置）或 `./scripts/uninstall.sh --all`（连设置和缓存一起删）。
- 不跑 `make signing-cert` 也能用，只是每次重新安装后，系统可能会再问一次日历、钥匙串等权限。

用 Xcode 开发：`make xcode`（直接打开 `Package.swift`，Xcode 原生支持）。

## 3. 权限

下表列出各功能所需的权限及触发时机。用 `make run` 运行时，系统可能会把权限记在「终端」名下；打包成 .app 后需为「岛仔」单独授权。

| 功能 | 需要的权限 | 什么时候请求 |
|---|---|---|
| 正在播放、歌词、天气、性能 | 无 | — |
| 日程 | 日历（读取） | 在「日程」页或设置里点「允许访问日历」 |
| 邮件验证码 | 无系统权限；授权码存在钥匙串里 | 在设置里添加邮箱。重新编译后，系统可能问一次「是否允许访问钥匙串」，点「始终允许」 |
| 未读消息 | 辅助功能 | 在设置 → 消息或「消息」页里点「去授权」 |
| 蓝牙设备电量 | 蓝牙（部分系统版本会问一次） | 启动后第一次读取蓝牙设备时 |
| 短信验证码 | 完全磁盘访问权限 | 在设置里打开「读取『信息』里的短信验证码」后，去系统设置里允许 |
| 通用接口失效时的后备 | 自动化（「音乐」/ Spotify） | 只有通用播放器接口不可用时才会弹 |

## 4. 已完成的功能

- **刘海适配**：实时读取刘海宽高（不同机型宽度不同），岛体严丝合缝地贴住刘海；外接屏或无刘海机型自动换成悬浮胶囊，中间显示时间。插拔显示器、改分辨率、切换桌面、睡眠唤醒后自动重新摆放，支持指定固定某台显示器。
- **全屏应用**：前台应用全屏（包括浏览器里的视频全屏）时自动隐藏小岛，不挡全屏应用顶部的工具栏；验证码和日程提醒仍会弹出。可在设置里关闭。
- **开合交互与页面管理**：支持全局呼出/收起热键（默认 `⌥ Space`）、鼠标悬停 0.2 秒展开、移开或点别处收起；主动展开后可直接按 `Esc` 收起、`←` / `→` 翻页、`⌘1`–`⌘9` 直达功能页，也可钉住「保持展开」。岛上所有输入框均完整支持 `⌘C` / `⌘V` / `⌘X` / `⌘A` / `⌘Z` 编辑快捷键，支持右键切换皮肤、极简模式与跨屏移动。只有指针在岛体上时窗口才接收鼠标，其余区域照常点击菜单栏和其他应用。
- **岛体外形与动效**：轮廓移植自岛仔 `shape.rs`（顶部外翻的「肩」＋底部圆角），开合弹簧参数换算自岛仔 `app.rs`。悬停时岛体先轻轻鼓起再展开；展开后顶栏、页面、切页条依次浮现；切页按方向左右滑入；提示从刘海里弹出、同类提示（音量、输入法）原地更新；数字变化用滚动数字。全屏隐藏时自动暂停动画并优化后台唤醒功耗，系统打开「减少动态效果」时全部换成简短淡入淡出。
- **六款精选皮肤**：液态玻璃（原生 `.glassEffect` 水滴透视光学材质）、虹彩光浪（顶黑渐透叠加五色流光波浪）、极光夜幕（低饱和双层极光丝带）、深空柔雾（刘海纯黑渐透融合光标柔光晕）、冰霜浅玻（浅色通透磨砂配深墨高对比文字）与经典纯黑。展开大小是 80%–140% 的连续滑杆，岛体形状可选刘海或胶囊。
- **极简模式与时间格式**：极简模式下收起时只贴着刘海，不显示常驻组件、封面和歌词；时间可选 12 / 24 小时制、上午下午等时段、显示秒。
- **顶部适配**：有刘海的屏幕上始终贴着刘海，只能停靠在顶部；外接屏等无刘海屏幕可以在「设置 → 位置」选贴顶部或贴底部。刘海右边是系统状态栏图标，所以翅膀默认只往左长；收起时的单行歌词默认放在菜单栏里、刘海左边，不会垂到下方挡住应用窗口（也可以改回刘海下方或关闭）。外接屏的胶囊可以放在顶部居中或偏左。连接多台显示器时，支持从右键菜单切换屏幕或拖动展开面板左上角的日期移动。
- **正在播放（任意播放器）**：网易云、QQ 音乐、Spotify、「音乐」、浏览器里的视频和音乐，只要应用向系统报告播放信息就能读到，带封面。播放时刘海两侧伸出「翅膀」（左封面、右律动条）；切歌时弹出一行歌名提示；展开后有封面、进度条（防回弹可点拖）、上一首 / 播放暂停 / 下一首。
- **歌词**：按岛仔的规则依次从网易云、QQ 音乐、LRCLIB 查找，校验歌手和时长，避免套错翻唱或 Live 版本；韩文、日文歌优先原文而不是罗马音。支持收起态单行歌词快捷开关与展开滚动歌词独立切换，同步歌词支持临时手滑预览与点按任意句直接跳到对应进度。
- **今日页**：时间、日期、农历、电量、下一个日程，并汇总进行中的专注倒计时与今日待办进度（点击直达）。链接 Rust 核心时还可显示节气。
- **日程**：读取系统「日历」（iCloud、Google、Exchange、CalDAV 等账户均会同步）。「日程」页左边是月历（周一开头，有日程的日子带日历颜色的小点，可以翻月、回到今天），右边是选中那天的日程和农历、节气；点「新建」或点一条日程即可展开全宽多行编辑器修改标题、地点或会议链接并支持一键快速设时长，保存进系统「日历」。日程开始前刘海处弹出提醒；含腾讯会议、飞书、钉钉、Zoom、Teams、Google Meet 链接时点提醒或「加入」直接进会议。
- **待办与专注**：待办支持全宽多行编辑、定时提醒快捷时间与每周重复预设；专注页支持岛上直接切换 `15`/`25`/`45`/`60` 分钟预设与「+5 分钟」一键续钟。
- **未读提醒**：微信、QQ、企业微信、飞书、钉钉（可加上其他任何应用）。读取 Dock 图标上的红点数字，不读取聊天内容。收起时刘海两侧显示应用图标和未读数（放歌时右侧变成带红点的图标）；来新消息时弹出提示，点一下打开对应应用；「消息」页列出所有未读。同一个应用 20 秒内只提示一次，前台全屏时不打扰。需要辅助功能权限。
- **设备电量**：覆盖蓝牙耳机/外设（融合系统配件电源与蓝牙框架读数，支持 Huawei FreeBuds、AirPods 左右和充电盒）、罗技全系 2.4G 接收器及有线/双模鼠标、常见大牌接收器与有线键鼠；支持低电量分级提醒。
- **性能**：「性能」页有总览和 CPU、GPU、内存、磁盘、网络五个详情页（版式参考岛仔）。CPU：用户 / 系统占比、平均负载、已运行时间、每个核心、最占 CPU 的程序；GPU（Apple 芯片免权限直读）：总利用率、渲染器 / 分块器占比与系统共享显存；内存：和「活动监视器」同一口径的构成、压力、交换；磁盘：活动时间、读写速度和每秒次数、本机分区容量、读写最多的程序；网络：上下行镜像曲线、网卡、链路速率和占用。只在页面可见或开启网速翅膀时每秒采样，平时不占资源。
- **天气**：数据来自 Open-Meteo（与岛仔相同），默认按网络出口自动定位，也可以在设置里搜索指定城市（同名地点会列出省份让你确认）。「天气」页显示实况、体感、湿度、风速、日出日落和七日预报，今日页也会显示当前天气。每 15 分钟刷新一次，失败时逐步延长间隔，离线时显示上一次结果。
- **验证码**：
  - 邮件：QQ、163、126、腾讯企业邮、iCloud、Gmail 和自定义 IMAP。用 IMAP IDLE 推送（不支持时 60 秒轮询），默认在本机整理状态，授权码存在本机钥匙串。
  - 短信：iPhone 打开「短信转发」后，读取 Mac「信息」里的短信（需要完全磁盘访问权限，默认关闭）。
  - 识别算法原样移植自岛仔 `otp.rs`（加权打分，门槛 65 分，宁可漏不可错），岛仔原有的 60 多条测试用例都在 `make selftest` 里。
  - 新验证码在刘海处弹出 15 秒，点按复制；也可以设成自动复制。复制时标记为敏感内容，剪贴板管理工具一般不会记录。「验证码」页保留最近 8 条。
- **AI 额度**：岛仔支持的 19 个来源全部移植——Codex、Claude（Claude Code / 桌面版）、Kimi、Kiro、Gemini、Antigravity、Grok Bot、WorkBuddy、豆包、DeepSeek、GLM（含 ZCode 用户）、MiniMax、OpenCode Go，以及中转站的 New API、One API、Sub2API、通用余额、自定义查询脚本（兼容 CC Switch）。「额度」页每个账号一行，周期额度用圆环显示，余额类显示金额或积分。低于 10% 时刘海处提醒。正常每 5 分钟刷新，网络失败时延后重试，登录失效后暂停自动查询。
  - 本机登录（只读，不续期、不改写）：Codex `~/.codex/auth.json`、Kimi `~/.kimi/credentials/kimi-code.json`、Kiro `~/.aws/sso/cache/kiro-auth-token.json`、Claude 桌面版的本地用量记录、Antigravity CLI（`agy`）。第一次启动自动扫描。
  - Claude Code：岛仔不读它的登录令牌。在设置里点「配置 Claude Code 状态栏」，会写入一个用系统自带 JavaScript 运行的小脚本，Claude Code 每次刷新状态栏时把它提供的额度写到 `~/.claude/daozai-usage.json`。已有别的状态栏配置时不会覆盖，可以自己在那个命令里写同样格式的文件：`{"version":1,"account":"<accountUuid>","organization":"<organizationUuid>","at":<秒>,"rate_limits":{"five_hour":{"used_percentage":12,"resets_at":<秒>},"seven_day":{...}}}`。
  - API Key（DeepSeek、GLM、MiniMax、OpenCode Go、中转站）、Cookie（Gemini、豆包）、浏览器授权（Grok Bot、WorkBuddy）只存在本机钥匙串。GLM、MiniMax 要手选地区，Key 不会跨区重试；中转站的 Key 只发给你填写的站点，不跟随重定向。
- **待办**：一次性待办和每周重复的待办（每天 / 工作日 / 周末 / 任选星期几），可设提醒时间，到点在刘海处提醒；重复待办第二天自动变回未完成。岛上的「待办」页可以直接新建、勾选、修改、删除（在岛上输入时小岛保持展开，回车保存、Esc 取消）；设置里能管理全部待办，并导入 / 导出岛仔 Windows 版的 todo.txt。
- **专注**：番茄计时，专注 / 休息时长可调；计时中收起小岛时刘海左边显示剩余时间，结束时提示并播放提示音，自动切到下一阶段等你开始。
- **健康提醒**：喝水（每日目标、每次记录量、提醒间隔，带每小时柱状图，误点可撤销）和久坐（坐满多久提醒）。只在提醒时段内提醒，午休免打扰，专注中不提醒久坐；提醒后保持待处理，点一下提示就算喝过 / 起身过。离开电脑 5 分钟（键盘鼠标没动或电脑睡眠）自动算起身过。
- **置物架**：把文件从访达拖到刘海上，小岛直接展开到「置物」页，松手放进去（只记位置，不复制文件）。点一下打开，右键可在访达中显示、复制路径，也能拖出去放到别的应用；文件被移走或删除时会标出来。
- **剪贴板记录**：最近复制的 30 条文字，点一下重新复制，常用的可以固定（最多 20 条，清空时保留）。只记文字、只存本机；1Password、钥匙串等标记为敏感或临时的内容不记录，岛仔复制的验证码也不会。可以在设置里关闭。
- **邮件**：岛上的「邮件」页列出所有邮箱最近收到的邮件，未读带蓝点，带验证码的可以直接复制。打开邮件可查看排版后的正文和链接。新邮件在刘海处提示，也可设置为只提示带验证码的邮件。
- **邮件整理**：右键邮件可以标为已读 / 未读、移到回收站，「邮件」页有收件箱 / 回收站和「只看未读」；默认只在本机整理，打开「同步邮件操作到邮箱」后会同步到服务器（用邮箱自己的回收站，需要支持 MOVE）。验证码可以在 30 秒 / 60 秒 / 5 分钟后自动遮住。带日历邀请的邮件可以一键加入系统日历。移植自岛仔 mail_manage.rs、mail_privacy.rs。
- **常驻组件**：收起时刘海旁边可以同时常驻日期、农历（带节气）、天气、岛仔表情、AI 额度、蓝牙电量（最多两台）、电脑电量、实时网速、CPU、内存，在「位置 → 常驻组件」里开关和排序，放不下的从后往前省掉；点组件直接打开对应的页。对应岛仔的常驻栏。
- **封面兜底**：播放器没给封面时（电台、部分网页播放），等 4 秒后按歌名和歌手在网易云找同一首歌的封面，找不到 30 秒后再试一次；Live 版、翻唱不算。
- **OLED 像素偏移**：外接 OLED 显示器上的胶囊收起静止时每 45 秒左右挪 1 像素（最多 3 像素），默认关闭；刘海屏不挪。
- **岛仔表情**：在「位置 → 常驻组件」开启。听歌、专注、犯困和睡着时有各自的矢量表情，待机、悬停、喝水或完成番茄时会播放原版的序列图表情，共十二组。浅色皮肤使用深色线条。
- **音乐音量**：音乐页的控制按钮旁边有音量条，点喇叭静音。「音乐」和 Spotify 调播放器自己的音量；macOS 不能单独调其他应用的音量，网易云、QQ 音乐、浏览器等调系统音量。
- **和风天气**：天气可选 Open-Meteo（免费）或和风天气。和风要填控制台分配的 API Host（*.qweatherapi.com）和 API Key，「测试并保存」通过后才切换；Key 存钥匙串，不跟随重定向，本机每月最多 5,000 次请求，凭据被拒、请求过多时暂停自动刷新。
- **自动更新**：GitHub 发布包已配置更新来源，每天检查一次新版本，有更新会在小岛上提示。安装前会核对 Bundle ID、版本号和签名，失败时保留旧版本。自己编译的版本可在「设置 → 关于」配置 GitHub 仓库。
- **岛上进设置**：展开后左上角（日期、图钉旁边）有齿轮，直接打开当前这一页的设置；小岛上点右键也有「岛仔设置」「当前页设置」「保持展开」「退出岛仔」。
- **电源与低电量提示**：接通或断开电源时弹出提示；使用电池且电量降到阈值（默认 20%）及 10% 时各提醒一次。
- **设置**：版式和配色取自岛仔的设置界面——左侧分组侧栏（岛仔：通用、外观、位置、页面管理；功能：音乐、消息提醒、日程、验证码、AI 额度、天气、系统性能、无线设备；关于），右侧卡片；功能页顶部有功能卡片，显示开启状态、可一键在岛上打开。设置窗口可选跟随系统 / 浅色 / 深色。包含显示位置、收起翅膀与常驻显示、页面开关与排序、悬停与收起延迟、各类提示开关、在截图和录屏中隐藏、登录时启动。

## 5. 目录结构

```
daozai-mac/
├── Package.swift                 SwiftPM 工程（Xcode 可直接打开）
├── Makefile                      常用命令
├── Support/                      Info.plist、签名授权、应用图标
├── scripts/                      build-adapter.sh 编译播放器接口、bundle.sh 打包、install.sh 安装、
│                                 uninstall.sh 卸载、make-signing-cert.sh 本机签名证书、doctor.sh 环境检查
├── Sources/
│   ├── Daozai/                   SwiftUI 应用
│   │   ├── App/                  入口、菜单栏图标、设置模型
│   │   ├── Window/               透明面板、指针跟踪与点击穿透
│   │   ├── Screen/               刘海检测与屏幕选择
│   │   ├── Island/               岛体外形、尺寸动效、状态中心
│   │   ├── Services/             正在播放（通用接口 + AppleScript 后备）、电量、时钟
│   │   ├── Lyrics/               歌词解析、匹配、在线查找、缓存（移植自岛仔 lyrics.rs）
│   │   ├── Calendar/             读取系统日历、日程提醒、会议链接识别
│   │   ├── Mail/                 IMAP 客户端、MIME 解析、邮箱账号与钥匙串、收信服务
│   │   ├── Codes/                验证码识别（移植自岛仔 otp.rs）、短信读取、验证码汇总
│   │   ├── Weather/              天气解析、城市搜索（移植自岛仔 weather.rs）、定位与刷新
│   │   ├── Messages/             读取 Dock 红点、未读汇总
│   │   ├── Bluetooth/            蓝牙设备、电量、连接通知
│   │   ├── Performance/          CPU、内存、网络、磁盘采样
│   │   ├── Core/                 Rust 核心的 Swift 入口（含无 Rust 时的备用实现）
│   │   └── Views/                收起 / 展开 / 各页面 / 设置
│   └── DaozaiCoreFFI/            Rust 核心的 C 头文件
├── vendor/mediaremote-adapter/   读取任意播放器的第三方组件（BSD 3-Clause，未修改）
└── core/                         Rust 逻辑核心（复用岛仔源码）
    └── src/
        ├── lib.rs                C 接口
        ├── lunar_calendar.rs     原样复制自岛仔
        ├── otp.rs                原样复制自岛仔（邮件验证码，第二阶段接入邮件时使用）
        └── mail_format.rs        岛仔同名文件的两个函数
```

## 6. 架构

```
┌──────────── SwiftUI / AppKit（Sources/Daozai）────────────┐
│ IslandPanel     透明无边框面板，层级在菜单栏之上            │
│ IslandWindowController  指针跟踪 → 切换点击穿透 → 悬停开合  │
│ IslandModel     开合 / 页面 / 提示 → IslandMetrics（尺寸）   │
│ Views           收起翅膀、提示行、展开页面                  │
│ Services        NowPlaying · Lyrics · Calendar · Mail       │
│                 Codes · Weather · Battery · Clock           │
└───────────────┬────────────────────────────────────────────┘
                │ C 接口（daozai_core.h），字符串由 Rust 分配、Swift 用完释放
┌───────────────▼──────────── Rust（core/）──────────────────┐
│ 农历节气 · 邮件验证码 ·（后续）日程 · 邮件 · 天气 · AI 额度 │
└────────────────────────────────────────────────────────────┘
```

几个关键做法：

- **窗口固定、岛体形变**：窗口是 640×300 的透明画布，贴着屏幕顶边居中；开合时只改 SwiftUI 里岛体的尺寸，不改窗口大小，动画更顺、不闪烁。
- **点击穿透**：岛仔 Windows 版靠裁剪窗口区域实现不规则点击；macOS 上改为在指针进入岛体时关闭 `ignoresMouseEvents`，离开后恢复。鼠标移动用全局事件监听（不需要辅助功能权限），另有 0.5 秒兜底轮询。
- **只运行一个**：启动时对 `~/Library/Application Support/io.github.daozai.mac/instance.lock` 加文件锁，拿不到锁就通知已在运行的那个，然后退出。进程结束（包括崩溃）时系统自动释放锁。
- **正常退出**：Ctrl+C、`kill`、`make install` 发来的结束信号都会走正常退出流程，关掉读取播放信息的 perl 子进程和邮箱连接，不留孤儿进程。
- **任意播放器**：macOS 15.4 起第三方应用不能直接调用系统私有的 MediaRemote 框架。mediaremote-adapter 借系统自带、有权限的 `/usr/bin/perl` 加载一个小框架代读，岛仔启动一个常驻的 `perl … stream` 子进程，逐行读取 JSON 增量。子进程退出会自动退避重启；连续三次启动即退出，就判定接口失效，退回 AppleScript。
- **Rust 可选链接**：`DAOZAI_RUST=1` 时链接 `libdaozai_core.a` 并定义编译条件 `DAOZAI_RUST`；否则 Swift 侧走备用实现，没有 Rust 工具链也能跑。

## 7. 与岛仔 Windows 版的对应关系

| 岛仔模块 | macOS 版 | 状态 |
|---|---|---|
| `shape.rs` 岛体轮廓 | `Island/IslandShape.swift`（移植算法） | ✅ |
| `anim.rs` + `app.rs` 弹簧参数 | `Island/Layout.swift`（换算成 SwiftUI 弹簧） | ✅ |
| `display_layout.rs` 多屏布局 | `Screen/ScreenGeometry.swift` | ✅ |
| `side_dock.rs` 停靠位置 | `Window/IslandWindowController.swift` + `Island/IslandShape.swift`（垂直镶像） | ✅ 顶部 / 底部、跨屏拖动；⏳ 左右两侧 |
| `native.rs` 窗口区域 / 点击穿透 | `Window/` | ✅ |
| `lunar_calendar.rs` 农历节气 | `core/` 原样复用 | ✅ |
| `smtc.rs` 系统媒体 | `Services/NowPlayingService.swift` + `MediaRemoteAdapter.swift` | ✅ 任意播放器 |
| `lyrics.rs` 歌词 | `Lyrics/`（Swift 移植，规则与用例一致） | ✅ 网易云 / QQ 音乐 / LRCLIB；⏳ 酷狗、汽水的本机歌词缓存 |
| `calendar.rs` + `calendar/exchange.rs` 日程 | `Calendar/`：改为读取系统日历，不再自己实现 CalDAV / Exchange | ✅ |
| `mail.rs` + `mail_fetch.rs` 邮件 | `Mail/`：Swift 实现 IMAP + MIME，账号预设和操作指引沿用岛仔 | ✅ 收验证码、邮件阅读与整理、`.ics` 会议邀请 |
| `otp.rs` 验证码 | `Codes/OTP.swift`：逐函数移植，测试用例同步 | ✅ |
| Windows 系统通知读取 | `Codes/MessagesWatcher.swift`：改读「信息」短信 | ✅ 短信验证码 |
| `weather.rs` 天气 | `Weather/`：逐函数移植，测试用例同步 | ✅ Open-Meteo |
| `qweather.rs` 和风天气 | `Weather/QWeather.swift` | ✅ 可在设置里填写 API Host 和 Key |
| `quota*.rs` AI 额度 | `Quota/`：Swift 移植全部 19 个来源（支持重命名、配色、明细展开、收起态置顶） | ✅ |
| `messenger/`、`wechat.rs` 微信等未读 | `Messages/`：改为读取 Dock 红点（需辅助功能权限），能拿到具体未读数 | ✅ |
| `bt/` 蓝牙电量 | `Bluetooth/`：系统蓝牙框架的设备电量属性 + 连接通知 | ✅ |
| `performance*.rs` 性能 | `Performance/`：mach、sysctl、getifaddrs、IOKit 公开接口 | ✅ CPU、GPU（Apple 芯片免权限直读）、内存、网络、磁盘 |
| `spike/` 插件系统 | 待评估 | ⏳ |
| 六款精选皮肤 + 原生液态玻璃 | 全局墨色 / 纸色 + 原生 `.glassEffect` / SwiftUI 材质 | ✅ |

## 8. 路线

**第二阶段：信息**
1. ✅ 任意播放器：接入 mediaremote-adapter。
2. ✅ 歌词：收起一行、展开滚动。
3. ✅ 日程：系统日历、开始前提醒、一键入会。
4. ✅ 验证码：邮件（IMAP）＋短信（「信息」），点按复制。
5. ✅ 天气：Open-Meteo，自动定位或指定城市，七日预报。

**第三阶段：效率**
- ✅ 微信、QQ、企业微信、飞书、钉钉的未读提醒：读 Dock 红点。
- ✅ 蓝牙设备电量。
- ✅ 性能页。
- ✅ AI 额度：19 个来源。
- ✅ 自动更新（GitHub Releases，自带校验），岛仔表情，音乐音量，和风天气。
- 开发者签名并公证（需要 Apple 开发者账号）。

## 发布新版本

```bash
make signing-cert                         # 只需一次。发布前一定要有，别人装的岛仔只接受同一张证书签名的更新
make export-cert                          # 备份证书到桌面（换电脑后还能继续发布）
make publish-code REPO=用户名/daozai-mac  # 第一次把代码推到 GitHub（之后用 git push）
# 改 Support/Info.plist 的版本号，在 CHANGELOG.md 顶部写这个版本的更新内容
make release REPO=用户名/daozai-mac       # 自检、打包 .dmg 和 .zip，生成校验文件和发布说明
```

`make release` 最后会提示怎样在 GitHub 网页上新建 Release 并上传文件；装了 [gh](https://cli.github.com/) 的话加上 `PUBLISH=1` 直接发布。

## 9. 已知限制

- 通用播放器接口依赖苹果没有公开的机制，未来某次 macOS 更新可能让它失效。失效时岛仔会自动退回只支持「音乐」和 Spotify，设置里的「播放信息来源」会显示原因。
- 歌词查找走网易云、QQ 音乐的公开网页接口，平台改版时可能暂时查不到，LRCLIB 是长期稳定的后备。
- 未读提醒依赖应用在 Dock 图标上显示红点：应用没在 Dock 里、或在「系统设置 → 通知」里关掉了「标记」时读不到。微信多开（多个账号）在 Dock 上只有一个图标，显示的是合计。macOS 27.3 起辅助功能授权改为按应用单独授予，新装时需要在系统设置里选中岛仔。
- 蓝牙电量读的是系统蓝牙框架里没有写进文档的属性（「控制中心」也用它）。读之前会先确认属性存在，不存在时只显示「已连接」；苹果改了以后最坏情况是看不到电量，不会崩溃。只通过低功耗蓝牙电量服务报告电量的设备暂不支持。
- Apple 芯片已通过公开 IOKit 图形加速接口支持 GPU 利用率与共享显存读取；芯片温度暂不读取。网络速率只统计物理网卡，开 VPN 时不会重复计算。
- 天气的自动定位按网络出口 IP 估算，开代理或 VPN 时会定到代理所在城市；这种情况请在设置里指定城市。没有用系统定位，是为了不额外申请定位权限。
- Outlook / Hotmail 需要 OAuth，暂不支持。同步回收站和恢复操作需要邮箱支持 IMAP MOVE。
- 短信读取依赖「信息」的本地数据库格式，苹果改版时可能需要跟着调整。macOS 27.3 起「完全磁盘访问权限」可以只授权部分文件夹，届时需要把「~/资源库/Messages」授权给岛仔。
- 重复日程请在系统「日历」里编辑。只读日历可查看日程。
- 歌词引擎目前是 Swift 移植版（逐函数对照 `lyrics.rs`）。之所以没放进 Rust 核心：Rust 版依赖它自己的网络层（ureq + TLS），而本机还没装 Rust，放进去就没法编译验证。装好 Rust 后可以把匹配规则换回 Rust 原版、网络请求继续由 Swift 做。
- 「在截图和录屏中隐藏」依赖窗口共享设置，部分基于 ScreenCaptureKit 的录屏工具可能不遵守。
- 本机签名证书（`make signing-cert`）只在这台 Mac 上有效。分发给别人需要 Apple 开发者账号签名并公证，否则对方打开时会看到安全警告。
- AI 额度：Gemini 和豆包在 Windows 版能从浏览器自动导入登录，macOS 版需要从浏览器开发者工具里复制 Cookie（浏览器的 Cookie 加密存储，读取需要额外授权）。Grok Bot 和 WorkBuddy 的官方客户端本机登录在 Windows 上用系统加密，macOS 版改用浏览器授权。各家额度接口大多没有公开文档，接口改版时会显示「接口已变化」而不是猜一个数字。
- 全屏检测依据前台应用的窗口位置和系统的全屏状态。极少数自己画全屏的游戏或播放器可能识别不到，这时可以在设置里看「当前前台应用」是否显示「全屏」。

## 10. 同步岛仔上游

`core/src/lunar_calendar.rs` 和 `core/src/otp.rs` 原样复制自岛仔 v0.6.70，文件开头有说明。上游更新时直接覆盖这两个文件，再跑 `make test` 确认没问题。

`Sources/Daozai/Codes/OTP.swift` 逐函数对照岛仔 `src/otp.rs` 移植（另含 `mail_format.rs` 里的 `visible_html` 和 `decode`）。验证码算法与 `core/src/otp.rs` 的 Rust 原版是同一套规则：装好 Rust 后可以改为调用 Rust 版，两边的测试用例相同。

`Sources/Daozai/Lyrics/` 逐函数对照岛仔 `src/lyrics.rs` 移植，函数注释里写了对应的上游函数名；上游改了匹配规则时照着同步，再跑 `make selftest`。

第三方组件与许可见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
