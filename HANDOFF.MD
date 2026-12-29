# FreePaste 项目交接

## 当前目标与范围（2026-10-30）

原 Vestigio 更名为 FreePaste。应用界面、安装产物、官网文案与真实演示截图统一使用新名称。当前版本：FreePaste 1.3.0 / build 14。本机已安装，官网源码与下载已同步；线上状态以 Sites 部署返回为准。

## 必须保持的兼容项

- Bundle ID `local.joey.mica`，内部 Mica / MicaCore target，`Mica.xcodeproj`，资料库 `~/Library/Application Support/Mica`，`.micabackup` 格式保持原值。改品牌不能创建空资料库或重置设置。
- `Vestigio.MenuBar` autosaveName 保留以继承菜单栏位置；图标原始资产的历史文件名保留，继续使用已确认的单枚几何爪印。
- 官网项目仍位于 `website/vestigio`，必须读取该目录 `.openai/hosting.json` 并复用已有 Sites 项目和访问范围。旧域名与旧下载链接兼容保留，不因文案改名而猜造新域名。

## 已踩过的坑

- “菜单栏只显示图标”专指 Mac 右侧状态栏。官网导航必须有图标和品牌文字。不能再次把官网的名字删掉。
- CUA 只暴露原生窗口和主应用菜单，未暴露右侧 NSStatusItem；不能把主应用菜单的截图当作状态栏实测。
- 构建、签名和安装包放在本机 `~/Library/Caches/Mica/Build`，不要在 iCloud 目录直接签名。使用当前有效的原开发签名，保持权限兼容；安装时先正常退出旧版，保存旧应用，再放入 FreePaste.app，避免双实例和快捷键冲突。
- 官网必须使用独立 `--demo --data-dir` 示例资料库截图，绝不发布正式用户的复制历史。旧截图会残留旧品牌，改名后必须重新截图。
- Sites 凭证只放会话内存并经 stdin 交给 source helper；可能单次使用，打包前获取新凭证。归档是 gzip tar，逐字节核对生成产物与源码，保留历史下载链接。

## UI 与性能约束

- 保留中英文、Lucide 图标和 Motion 动效，避免多余标签。改名无需新增前端依赖、远程字体或运行时服务。
- 发布检查页面首屏字号/导航，320px 窄屏不溢出，新旧下载链接，图片与字体资源大小、实际加载的脚本大小。改名不增加原生常驻任务。

## 本次验证与后续入口

- 138 项 Swift 测试通过；Release 通用构建和同一开发签名验证通过。旧版 646 个历史 ID 全部保留，设置解析后相同；完整快照在 `~/Library/Caches/Mica/Previous/Before-FreePaste-20261030/`。
- 已安装应用 `~/Applications/FreePaste.app`，安装包 `dist/FreePaste-1.3.0.dmg`；原生状态栏仍为 icon-only。旧安装路径已移入备份，避免两个正式实例。
- CUA 不允许控制 Terminal，独立 QA 使用预览 bundle 的 Info.plist `MicaDemoMode=true` 和 `MicaDemoDataDirectory` 启动同一个演示模式（命令行 --demo / --data-dir 仍可用）。正式 bundle 不含这两个键；不能将预览 bundle 放入下载包。
- 官网新图 `dist/assets/freepaste-library.jpg`（2240×1520，297,953 bytes），由 CUA 实际截取，图片预算 <350kB 通过。app.js gzip 3,109→3,112 bytes，vendor、字体和依赖不变，原生未增加轮询或后台任务。
- 网站外观与 320px 排版检查、英文切换、图片放大与 Escape 焦点返回通过。新旧 DMG 本地 HTTP 逐字节校验通过。Intel 和其他 macOS 实机、全套跨应用交互本轮未重测。

- 原生源码归档从项目根目录执行，官网命令在 `website/vestigio` 执行；两处均有 dist，避免相对路径混用导致找不到原生源码包。

## 本次上线结果与发布坑

- 官网版本 13 已发布成功，commit `10a3f5d1359c603fe15a4c398f06c574c76ff1a5`；deployment `appgdep_6ae4baa83c148191b9349360829ac14a`。仍使用原私有官网地址。
- 约 56MiB 的归档用 save+deploy 合并操作时曾未返回 structuredContent。必须先输出完整结果，并在存在 structuredContent 时才序列化保存，避免丢失错误信息。
- 遇到不明确结果，先 list_site_versions 按源码 commit 核对，不能直接重复建版本。本轮拆为 save_site_version 上传，再对返回的版本 ID 执行 deploy_private_site_version 成功。上传较慢时等待并持续反馈，不把已经构建的本地产物误称为已上线。

## GitHub 开源注意事项

- 官网曾是嵌套 Git 仓库，现作为主仓库普通目录管理；不要重新加入 gitlink。官网静态资源位于被全局忽略的 dist，新增必需文件时需检查根目录 .gitignore 的例外规则。
- 发布前检查完整 Git 历史、第三方许可和个人数据；仅删除当前文件不能从 Git 历史移除敏感内容。

## macOS 客户端深度重构与性能优化（2026-12-20）

- **100×+ 性能提升**：在 `MicaRepository` 引入基于 `PRAGMA data_version` 自动同步的内存倒排二元组/单字索引 `HotIndex`（配合 C `Darwin.memmem` 字节子串校验、SQLite 预编译语句缓存、单跳 `snapshot` 快照、单遍 `ImageIO` 探测、共享分钟时钟及应用/文件图标缓存）。50,000 条记录搜索 P95 从 **7.03 ms → 0.07 ms（Debug，100×）/ 0.03 ms（Release，234×）**。
- **代码精简 >50%**：`Sources/` 从 **7,011 行**精简至 **3,480 行（删减 50.36%）**，零破坏性变更，所有 Bundle ID / 资料库路径 / `.micabackup` / `Vestigio.MenuBar` / 旧 `settings.json` 兼容项完整保留。
- **自定义分钟级自动清理 + 精确日期时间清理**：`MicaSettings` 新增 `retentionMinutes: Int?`（兼容旧 `retentionDays`），支持最短 **1 分钟**自动过期及自定义时长（分钟/小时/天）；设置页新增精确到分钟的 `DatePicker` 手动清理（实时统计待删除未收藏条数，清理后自动 `VACUUM` 压缩）；搜索筛选器新增「最近 15 分钟 / 最近 1 小时」。
- **克莱因蓝视觉与丝滑交互**：统一克莱因蓝（`#1426E8` / `#4E6BFF`）× 画廊白 / 深钴黑视觉令牌；抽屉弹出升级为临界阻尼 `CASpringAnimation`；筛选切换 0ms 响应、输入防抖 12ms。
- **属性测试与形式化不变量**：新增 22 组随机化属性测试（[PropertyTests.swift](file:///Users/joey/orca/projects/freepaste/Tests/MicaCoreTests/PropertyTests.swift)、[SystemPropertyTests.swift](file:///Users/joey/orca/projects/freepaste/Tests/MicaSystemTests/SystemPropertyTests.swift)），总测试数 **160 / 160 全通过**；所有 12 条形式化不变量证明与 12 个已修复反例记录在 [docs/INVARIANTS.md](file:///Users/joey/orca/projects/freepaste/docs/INVARIANTS.md)。
- **搜索与内容动作增强**：`HotIndex` 支持空格多词 AND、零依赖 `CFStringTransform` 拼音全拼（音节起始对齐防误命中）/ 拼音首字母索引、`img:/link:/color:/file:/text:/rich:/pin:/app:` 快捷前缀、抽屉/搜索自动预选首项、触控板轻震反馈、`⌘P` 快速收藏、默认纯文本粘贴反转开关；底部抽屉接入原生 `NSVisualEffectView` 磨砂材质与克莱因蓝顶部极细高光；新增纯本地 [Transforms.swift](file:///Users/joey/orca/projects/freepaste/Sources/MicaCore/Transforms.swift)（颜色 HEX/RGB/HSL/SwiftUI/CSS、JSON 格式化/压缩、时间戳/ISO 8601、URL/Base64 编解码、文本清理）与图片 JPEG 压缩复制。
- **内联设置、保留时间轴与全量清理**：设置内嵌进主窗口（移除独立设置窗口）；历史保留时长改为可平滑拖动的时间轴滑块（松手再落盘，避免滑过 `1m` 时误删）；下拉菜单改由透明原生 `NSPopUpButton` 驱动；新增 `.everything` 清理范围支持一键清空全部内容（含收藏）。
- **抽屉按来源应用着色**：`AppTintColor` + `IconCache.appColor(bundleID:name:)` 为底部抽屉卡片提供三层配色（主流 macOS 应用专属品牌色 → 自动提取应用图标主色 → 确定性 12 色 FNV-1a 哈希回退），文本/链接/文件卡片呈现浅/深色自适应背景渐变与同色底栏/边框，图片与色块卡片保持原内容无失真并仅着色底栏与边框。最新 `swift test` **162 / 162** 全部通过，`~/Library/Caches/Mica/Build/FreePaste.app` 通用构建完成。
- **双版本独立分发（官网直发版 + Mac App Store 沙盒版）**：
  - **官网直发版（保持不变）**：Target `Mica`、Bundle ID `local.joey.mica`、非沙盒、完整支持辅助功能直接粘贴与文件归档，构建脚本 [scripts/build-app.sh](file:///Users/joey/orca/projects/freepaste/scripts/build-app.sh) 默认使用 `Apple Development: zhuyu wang (AST6B57TM6)` 签名。
  - **Mac App Store 版（已提交审核）**：Target `FreePasteMAS`、Bundle ID `com.joey.freepaste`（App ID `6849876024`）、编译宏 `APP_STORE`、强制沙盒（[FreePaste-AppStore.entitlements](file:///Users/joey/orca/projects/freepaste/Resources/FreePaste-AppStore.entitlements) 仅开启 `app-sandbox` 与 `files.user-selected.read-write`，零网络权限、零 `AXIsProcessTrusted`/`CGEventPost` 符号）、[Info-AppStore.plist](file:///Users/joey/orca/projects/freepaste/Resources/Info-AppStore.plist) 含 `LSApplicationCategoryType` 与 `ITSAppUsesNonExemptEncryption=NO`。一键归档上传脚本：[scripts/upload-appstore.sh](file:///Users/joey/orca/projects/freepaste/scripts/upload-appstore.sh)。
  - **隐私政策与支持页**：已发布到 `gh-pages` 分支：`https://zuyu-ultra.github.io/FreePaste/privacy.html` 与 `support.html`。
  - **提交记录**：`FreePaste 1.0 (1)` 已完成上传、4 张 2560×1600 截图、年龄分级 4+、App 隐私（未收集数据）、全球 175 地区免费定价及中国大陆安全评估/AIGC 合规声明，已于 2026-12-20 提交 App Store 审核（状态：**等待审核**）。
- `scripts/build-app.sh` 改为显式调用 `/usr/bin/xattr -cr`，避免被 PATH 中的非系统 `xattr` 拦截。
