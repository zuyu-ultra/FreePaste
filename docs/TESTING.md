# 验证记录

## FreePaste 1.3.0 / build 14（2026-10-30）

应用由 Vestigio 更名为 FreePaste。界面、窗口、菜单、辅助名称、权限说明、默认备份名、安装包与安装背景均更新；原 Bundle ID、数据库路径、备份扩展名及菜单栏位置存储键保持兼容。状态栏仍只显示爪印。

138 项测试通过、0 失败；Release 通用构建（arm64 + x86_64）和原 Apple Development 签名通过。1.3.0 已在当前 Mac 安装启动，原 646 个历史 ID 全部保留，设置 JSON 值一致；数据库 quick_check 为 ok。独立演示 bundle 验证新名称、11 条示例和设置 1.3.0，网页截图来源只含示例。

DMG 6,275,297 bytes，SHA-256 `c88ba48007938f2f324613b351325eee4f8a4caddd7b8a29605fd385d75aa0d8`；镜像校验、只读挂载、签名、应用名/版本、可执行文件与图标和安装版逐字节一致、Applications 链接均通过。正式 Info.plist 不含 QA 演示启动键。

新截图 297,953 bytes，低于 350kB 预算；前端 app.js gzip 只增加 3 bytes，依赖、字体、vendor 和原生轮询保持现有实现。没有新网络服务或运行时依赖。

右侧 NSStatusItem 仍不被当前 CUA 暴露；状态项显示通过代码及构建检查，不声明截图实测。Intel、其他系统及跨应用矩阵未重新验证。详情和踩坑记录见根目录 HANDOFF.MD。

## 1.2.9 状态栏显示（2026-10-23）

Mac 右侧状态栏项使用 squareLength 和 imageOnly，移除可见标题；保留爪印模板图像、辅助名称、悬停提示、完整菜单及刷新路径。官网导航恢复图标与品牌文字。

Release 双架构构建、同一 Apple Development 签名及严格校验通过。已安装并启动 1.2.9 / build 13，设置页版本确认；安装前后设置 JSON 值一致，界面内容数均为 93。此显示修改没有数据迁移，没有新增或运行镜像实现的单元测试。旧应用保存于 `~/Library/Caches/Mica/Previous/Before-1.2.9-20261023-114444/`。

DMG 校验与只读挂载通过，内部可执行文件和图标与安装版一致，Applications 链接正确。DMG 6,271,945 bytes，SHA-256 `4f5e8c169bc06f290ecab104dd8f7c3a9ed35c5b086a2472da6cab2e9e769a3e`。

CUA 仍只暴露窗口与主应用菜单，没有暴露右侧状态栏项，因此没有把主应用菜单当作状态栏视觉实测。本轮未重跑跨应用粘贴、Intel 硬件或其他系统矩阵。

## 1.2.7 当前验证（2026-10-22）

最终全量 **120 项测试通过，0 失败**。历史图片恢复、原尺寸与方向、多图、双击按 ID 取图、预览键盘指向当前图、目标跟踪与异步目标快照均有回归。隔离原生 UI 完成双击图片后复制、覆盖剪贴板再恢复、在 TextEdit 接收的验证。通用构建、签名、安装重启、设置保持和 DMG 只读挂载检查完成。官网 1.2.7 实际下载与本地 SHA-256 相同。

详细证据和实测边界见 [1.2.7 图标与图片验证](image-validation/2026-10-22/README.md)。真实自动粘贴矩阵、Intel 与其他系统版本仍未完成；不把模拟事件或手动 ⌘V 接收等同于全部实机通过。


记录日期：2026-10-19～21。测试环境：macOS 27.0.1、Xcode 26.2、当前 Apple Silicon Mac。最低部署目标为 macOS 14；构建目标包含 `arm64` 与 `x86_64`，编译架构支持不等于对应设备已实机验证。

## 1.2.6 菜单栏入口

Release 通用构建 **1.2.6 / build 10** 于 2026-10-21 完成并安装至 `~/Applications/Vestigio.app`。状态栏项改为单色 V 模板图标加可见的 Vestigio 名称，固定 autosaveName 并在创建时开启显示；首次点击前已填充完整菜单，打开时及语言变化时更新。主界面放在第一个可操作项，设置与退出有独立入口和快捷键。保留状态栏项的强引用及默认不可移除行为。

本机原生 UI 检查通过：主应用菜单新增“打开主界面”可恢复资料库；设置显示 1.2.6；关闭设置与主窗口后进程继续运行；重新打开应用可恢复窗口；点击主应用菜单“退出 Vestigio”后进程结束，再次启动成功。升级前后 102 条记录 ID 全部保留，设置 JSON 值一致。退出保存会重排 JSON 键，因此以解析后的值比较，不以字节顺序判定设置变化。

**验证边界：** 当前 CUA 只提供应用窗口及主应用菜单，不能枚举或截图菜单栏右侧的 NSStatusItem；因此没有把主应用菜单点击算作右侧状态菜单的点击实测。状态菜单的创建、排序、action target、语言刷新及保留生命周期经过静态复核。系统应用菜单过长或屏幕空间不足时，AppKit 仍可能遮挡状态项；`isVisible = true` 并非所有桌面布局下的屏幕可见性保证。本轮未运行新的自动化测试，1.2.5 的 12 项定向结果及 1.2.4 的 103 项完整结果属于历史验证。

升级前应用及资料库备份：`~/Library/Caches/Mica/Previous/Before-1.2.6-20261021-153244/`。沿用原 bundle ID 与 Apple Development 签名；未修改用户权限。

最终 `Vestigio-1.2.6.dmg` 为 **6,774,689 字节**，SHA-256：`3b557fd496f6079a7b3d550a7bec6a180daad388d8f4afbc899570f7ee609777`。镜像校验、只读挂载、严格签名、版本/build、arm64 与 x86_64 架构、Applications 快捷方式及 Finder 图标布局检查通过。包内可执行文件与安装版逐字节一致。未重新演练 Finder 拖拽安装、全套粘贴矩阵、VoiceOver、其他 macOS 或 Intel 实机，也未做 Developer ID 公证。

## 1.2.5 抽屉内容空间优化

最终 Release 通用应用 **1.2.5 / build 9** 已于 2026-10-21 在当前 Mac 安装并启动，设置页确认版本。仅改变抽屉卡片的信息分配：取消独立类型标题栏，将来源、时间、收藏和快捷键合并为 28pt 底栏；默认 320pt 抽屉的内容区由约 148pt 增至 183pt。资料库卡片布局、抽屉动画和快捷键路径保持原实现。

运行 `swift test --scratch-path /tmp/mica-build --filter 'DrawerPresentationTests|HorizontalScrollTests'`，**12 项定向回归通过、0 失败**，用例执行约 1.332 秒。原始日志 `/tmp/vestigio-1.2.5-tests.log`，交付副本 `dist/test-results.txt`。本轮没有重跑下文 1.2.4 的完整 103 项测试，也没有重新测量性能。

独立演示资料库检查：中文浅色 320pt、中文浅色 260pt 并展开筛选、英文深色紧凑模式 320pt；文本、链接、图片、颜色和文件预览均无底栏遮挡。Down 进入卡片选择后 Right 切换、Space 预览、Esc 关闭已检查。类型信息仍在辅助功能标签和悬停提示内。截图、前后对照及范围见 [抽屉内容空间验证](drawer-density/2026-10-21/README.md)。

已安装至 `~/Applications/Vestigio.app`，继续使用 `local.joey.mica` 和原 Apple Development 签名。升级前应用与完整资料库快照保存于 `~/Library/Caches/Mica/Previous/Before-1.2.5-20261021-122300/`。启动后设置文件校验值不变，升级前 91 条记录 ID 全部保留。界面测试使用独立资料库，未修改正式历史。

最终 `Vestigio-1.2.5.dmg` 为 **6,768,038 字节**，SHA-256：`0d06afb112dfe6e40da1c98092d9b91301bb45872ea27f30ba5d097202fcc64b`。通过镜像校验、只读挂载、严格签名、版本/build、arm64 与 x86_64 架构、Applications 链接、两个可见项目和 Finder 图标视图/位置检查；包内可执行文件与安装版逐字节一致。安装背景延续 1.2.4 已实测的拖拽引导，更新版本号；本轮未重复 Finder 拖拽安装演练。

本轮未重新实测 VoiceOver、全局 Carbon 快捷键、完整第三方应用粘贴矩阵、所有多屏/全屏组合、Intel 硬件及其他 macOS 版本。未做 Developer ID 公证。

## 1.2.4 历史、空间与安装体验

最终 Release 通用应用版本 **1.2.4 / build 8**，当前 Mac 已安装并重启验证。完整 **103 项测试通过，0 失败**，用例执行 10.560 秒；5 万条预热搜索 P95 **7.84ms**。日志为 `/tmp/vestigio-1.2.4-tests.log`，历史交付副本 `dist/test-results-1.2.4.txt`。新增 13 项测试覆盖规范化去重、旧指纹迁移、收藏与归档保护、到期清理、磁盘分类与压缩、界面状态刷新、Chromium/Qt/微信格式兼容及富文本差异保留。

去重指纹升级到 v3，旧资料库启动时只迁移一次，原始剪贴板格式数据仍保留。实际升级前快照（含 WAL）为 98 条，合并后 90 条，重启后仍为 90 条，SQLite 完整性检查通过。逐项只读核对 8 条被合并记录：5 条为纯文本编码/来源标记差异，3 条 HTML 与纯文本字节相同，仅 Chromium 来源标记不同；每条都有内容与格式等价的保留项。那组纯链接与带 HTML 的链接两条均保留。核对过程没有输出剪贴板正文。

本机应用路径为 `~/Applications/Vestigio.app`，继续使用 `local.joey.mica` 和同一 Apple Development 签名。旧应用及升级前完整资料库保存在 `~/Library/Caches/Mica/Previous/Before-1.2.4-20261021-115610/`；初次快照与 v3 迁移前快照分别保存。未在正式资料库执行手动清空，当前保留时间仍为 30 天。

使用独立演示资料库检查了中文浅色、英文深色、保留期限四项选择、展开/折叠分类、清理菜单及单次确认取消。修正英文界面的容量单位跟随应用语言。正式设置页显示 90 条内容与约 29.7 MB 实际磁盘占用（会随使用变化）。后台清理后的列表刷新、手动删除与数据库回收由自动化测试验证。截图与验证边界见 [存储与安装验证](storage-validation/2026-10-21/README.md)。

最终 `Vestigio-1.2.4.dmg` 为 **6,739,068 字节**，SHA-256：`c1fec0958121f99b784aac4368bee2b7519b1ac3b734b7f5bda48a59737ece06`。通过镜像校验、只读挂载、严格签名、版本/build、双架构及 Applications 链接检查；包内可执行文件与本机安装版逐字节一致。Finder 实际打开显示图标视图、对齐的应用与 Applications 两个真实目标和中英文拖拽指引；最终镜像中的背景与已检查资源逐字节一致，`vstl`、图标位置和两个可见项目另作读取校验。

本轮未重新实测完整的第三方应用粘贴矩阵、VoiceOver、所有多屏/全屏组合，也未在 Intel 或其他 macOS 版本实机验证。未做 Developer ID 公证。性能数字为指定搜索用例的结果，不代表所有真实资料库的端到端延迟。

## 1.2.3 工作流更新

最终 Release 通用构建与安装镜像校验通过，版本 1.2.3、build 7。**90 个测试全部通过，0 失败**，用例执行 10.48 秒；5 万条搜索 P95 8.21ms。日志为 `/tmp/vestigio-1.2.3-tests.log`，交付副本 `dist/test-results.txt`。新增测试覆盖滚轮转换、使用时间/迁移/备份、跨日期分组、设置升级、三键冲突、纯文本粘贴与富文本恢复。

三项改动：底部卡片区的竖向滚轮映射为横向浏览；成功复制/粘贴历史条目后按最近使用排序，下次展开回到首项；新增默认 `⌥V` 的当前剪贴板纯文本粘贴，`⌘⇧V` 继续打开抽屉。

本机 UI 已检查双向滚轮浏览、创建 A/B 后使用旧条目 A 并重新展开显示 A 在首位、三项默认快捷键显示、重复快捷键冲突提示及原值回退。两条本轮测试记录已删除，原 55 条历史保留。旧应用和升级前资料库快照保存在 `~/Library/Caches/Mica/Previous/`，未替换正式用户资料。

纯文本粘贴使用稳定剪贴板快照，只发送纯文本；发送后等待 250ms 再恢复原格式，有外部新复制时跳过恢复。没有辅助功能权限时保留纯文本供手动粘贴。系统没有目标消费回执，`.sent` 仅代表发送请求。定向 UI 自动化未送达全局 Carbon 快捷键，因此本轮**不声称实际全局 ⌥V 或所有第三方目标接收已验收**；相关逻辑使用命名 pasteboard 和注入的事件发送结果测试。

## 自动化测试

Vestigio **1.2.2（build 6）** 于 2026-10-21 完成整套复跑，**65 个测试全部通过，0 个失败**，用例执行 7.79 秒。命令为 `swift test --scratch-path /tmp/mica-build`；原始日志 `/tmp/vestigio-1.2.2-tests.log`，交付副本为 `dist/test-results.txt`。新增两项首帧预绘制及显示周期取消/替换测试；其余 63 个用例继续通过。代码复核和验证边界见 [首次抽屉修复](drawer-validation/2026-10-21/README.md)。

此前 Vestigio **1.2.1（build 5）** 于 2026-10-20 完成整套复跑，63 个测试全部通过、0 失败，用例执行约 12 秒。原始日志 `/tmp/vestigio-1.2.1-tests.log`。该版新增 11 个图片采集用例、8 个图片工作流用例和 1 个存储/OCR 恢复用例；旧有 43 个用例继续通过。

新用例覆盖真实 Finder file-reference URL 及文件名辅助格式、删除原图后的内容复制、多图边界、PNG/TIFF/JPEG/GIF/BMP/WebP、Safari WebArchive 和 data URI、富文本与图片混合选择、坏图及读取预算、完整分辨率与 EXIF 方向、按 ID 复制、逐张 PNG 导出、OCR 启动恢复/并发/重试、备份恢复。采集和复制测试使用命名 pasteboard，不改写用户的通用剪贴板；现场图片验证另见 [1.2.1 图片验证](image-validation/2026-10-20/README.md)。

在仓库根目录运行全部测试：

```sh
swift test
```

只运行某部分：

```sh
swift test --filter MicaCoreTests
swift test --filter AppModelTests
swift test --filter MicaSystemTests.SystemTests
swift test --filter OCRIntegrationTests
swift test --filter HotkeyEventPolicyTests
swift test --filter testFiftyThousandSearchPerformance
```

此前 Vestigio **1.2.0（build 4）** 于 2026-10-20 完成整套复跑，**43 个测试全部通过，0 个失败**：17 个存储用例、2 个队列用例、1 个 AppModel 用例、12 个系统用例、4 个抽屉布局/状态用例、3 个快捷键录制恢复用例、3 个 Carbon 事件时间过滤用例和 1 个本地 Vision OCR 用例。本机历史日志为 `/tmp/vestigio-tests-final.log`。

| 范围 | 覆盖内容 |
| --- | --- |
| 存储与格式 | 多条目/多格式原样往返、去重、重命名和收藏保留、迁移及持久化 |
| 查询 | 中文单字/双字、英文、字面特殊字符、OCR、组合筛选、标题变化 |
| 收藏与清理 | 收藏顺序与成员关系、历史过期时保护收藏、删除与清空 |
| 文件 | bookmark 跟踪重命名、归档目录、原件删除后继续使用、失效重定位、归档失败不留下部分元数据 |
| 备份 | 设置/图片/归档副本恢复、生成回滚快照、不复制外部引用文件、损坏及不安全路径/符号链接拒绝 |
| 并发一致性 | 已取消写入、归档与重命名并发、恢复期间旧归档任务隔离、存储用量统计 |
| 队列和选择 | 保持已消费项顺序、移动/反转/跳过/返回、范围选择与可见顺序 |
| 系统服务 | 本地 HTML/RTF 解码、原格式保留、颜色、文件、图片缩略图、采集过滤和定时恢复、自写标记不会漏掉外部新版本、权限检查不入库、延迟读取目标的粘贴串行保护 |
| 抽屉 | 物理屏幕底边、全宽、负坐标副屏、小屏高度限制、快速反向时旧关闭回调隔离、粘贴前即时关闭；首帧离屏绘制不显示/抢焦点，冷开取消及显示周期替换 |
| 快捷键录制 | 按键释放及弹窗结束后的恢复等待、恢复后的正常输入；按原始事件发生时间过滤迟到事件，覆盖重新注册后旧事件仍被延迟送达的情况 |
| OCR | 对测试生成的英文图片执行真实本地 Vision 识别 |

系统剪贴板测试使用临时命名 pasteboard，不读写用户的通用剪贴板。数据库测试使用临时目录，测试结束后清理。自动化测试没有证明任意第三方应用会接收模拟的粘贴事件。

## 性能证据

1.2.2 最终测试中，5 万条记录的搜索 P95 为 **9.59 ms**（此前 1.2.1 为 8.61 ms）。用例直接插入固定测试记录，预热后执行 20 次查询，交替检索英文长词与中文双字，每次返回 200 条结果；断言 P95 小于 250 ms。

该数字反映测试环境中的存储检索耗时，不包含用户打字、搜索防抖、界面绘制、冷启动和实际资料分布成本。它不是所有查询或其他 Mac 的性能保证。抽屉呼出的 P95 目标为 150 ms，目前没有可报告的正式测量结果。

## 1.2.2 当前构建与实机验证

Release 通用构建通过，安装版为 `~/Applications/Vestigio.app`，版本 1.2.2、build 6，继续使用原签名和资料库。两轮退出重启后的首次抽屉打开、同进程再次打开、搜索聚焦及 Esc 收起检查通过。旧 1.2.1 应用已保存在 `~/Library/Caches/Mica/Previous/Vestigio-1.2.1-before-cold-drawer-fix-20261021-001955.app`。

`Vestigio-1.2.2.dmg` 已通过镜像校验、只读挂载、签名/双架构/版本/Applications 链接/说明一致性检查，包内可执行文件与安装版一致。抽屉状态验证不等于逐帧流畅度测量；完整变更和验证边界见 [首次抽屉修复](drawer-validation/2026-10-21/README.md)。

## 1.2.1 历史构建与实机验证

最终 Release 通用构建通过，`arm64` 与 `x86_64` 均包含，版本 1.2.1、build 5。应用已更新至 `~/Applications/Vestigio.app`，继续使用相同 Apple Development 签名、`local.joey.mica` 标识和正式资料库。原 1.2.0 应用保存在 `~/Library/Caches/Mica/Previous/Vestigio-1.2.0-before-image-fix-20261020-014122.app`，现有用户历史和权限保留。

Finder 与 Safari 原生复制实测通过。删除本次测试源 PNG、停止本地 HTTP 服务并关闭源网页后，重启 Vestigio，两条图片仍可预览及复制。由 macOS“预览”的“从剪贴板新建”实际接收，再保存接收结果并进行统一 sRGB RGBA 像素比较：完整 1024×1024，三份结果均与源图相同。Finder 保存的 PNG 字节也与源文件 SHA-256 完全一致。预览显示“已保存到本机”、真实尺寸和复制成功反馈。现场截图、记录格式及边界见 [图片修复验证](image-validation/2026-10-20/README.md)。

`Vestigio-1.2.1.dmg` 已生成并通过 `hdiutil verify`，只读挂载后确认应用版本/签名/双架构、`Applications → /Applications` 链接和中文使用说明逐字节一致，检查后已卸载。未做 Developer ID 公证。

本轮新增实机证据是图片内容的保存、持久化、复制和目标接收；未将定向 UI 自动化的来源应用名称、模拟全局粘贴或所有应用矩阵算作通过。

## 1.2.0 历史构建状态

Release 通用应用已构建通过，包含 `arm64` 与 `x86_64`，继续使用原应用的 Apple Development 签名身份和 `local.joey.mica` 标识。当前应用产物为 `~/Library/Caches/Mica/Build/Vestigio.app`，内部可执行文件仍名为 `Mica`，现有资料库目录保持不变。

已安装至 `~/Applications/Vestigio.app` 并启动，原两条历史记录保留，辅助功能状态仍显示已启用。原 `Mica.app` 已保存至 `~/Library/Caches/Mica/Previous/Mica-before-Vestigio-20261020-010609.app`。本轮没有重新授予权限，也没有把演示资料库替换到正式目录。

实际界面核对包含中英文、浅深色、五种类型卡片、设置、首次引导、默认 320pt 抽屉以及 260pt 加筛选栏的最小高度。最小高度裁切、菜单描边丢失及颜色卡对比问题修复后重新截图确认。完整 Before/After、状态和截图索引见 [设计验收](../design-qa.md)。

正式安装版中，Ctrl+Option+K 录制成功；将队列设为同一组合时出现冲突提示，并恢复原队列组合。测试后恢复默认 `⌘⇧V` 与 `⌘⌥V`，已核对持久化设置。定向 UI 自动化未证明全局 Carbon 快捷键的实际触发，因此不把这个检查等同于跨应用实机验收。重新检查剪贴板读取权限时，没有获得可单独报告的肯定结果。

`Vestigio-1.2.0.dmg` 已制作并复制至 `dist/`，大小 5,576,404 字节。`hdiutil verify` 通过；使用 `-readonly -nobrowse` 挂载，确认卷不可写。包内应用通过 `codesign --verify --deep --strict`，包含 `x86_64 arm64`，版本及 build 分别为 1.2.0、4。Applications 符号链接指向 `/Applications`，中文说明与源码中的文件逐字节一致。检查后正常卸载。使用的是 Apple Development 签名，未做 Developer ID 公证。

## 1.0～1.1 历史实机与交付记录

以下为此前 Mica 版本在当前 Mac 上的验证，不代表 Vestigio 1.2.0 已完成同一轮实机检查。

此前已验证资料库显示、`⌘F` 聚焦、中文搜索、Down 选中后 Space 预览、Esc 关闭、菜单打开底部抽屉及抽屉搜索聚焦、浅色/深色设置切换和重启后的设置持久化。1.0.1 检查过全宽贴底抽屉、搜索自动聚焦、方向键选择、Esc 收起和辅助功能高度调整。当时抽屉采用固定窗口内的 Core Animation 位移动画，打开 220ms、收起 160ms；减少动态效果使用 100ms 淡入淡出，未测量动画帧率或端到端延迟。

旧版 Release 通用应用通过 `codesign --verify --deep --strict`，`lipo -info` 确认包含 `x86_64 arm64`。旧版 DMG 通过 `hdiutil verify` 并以只读方式挂载，包内应用签名、双架构、Applications 快捷方式与中文使用说明均已核对，随后正常卸载。

当时正式应用安装至 `~/Applications/Mica.app`，从该路径启动并显示首次引导。用户授予剪贴板读取及辅助功能权限，完成管理员验证，系统设置与应用均显示辅助功能已启用。通过 TextEdit 的“编辑 → 拷贝”菜单复制测试文本后，Mica 成功记录为富文本。CUA 定向操作的应用与系统报告的前台应用可能不同，来源及跨应用焦点/全局快捷键未据此完成验收。历史演示界面检查使用独立资料库，没有替换正式资料库；旧版交付目录附有当轮自动化测试日志和 SHA-256 校验文件。

## 尚未完成的实机验证范围

以下范围仍需实测：

- 辅助功能授权后，Safari、备忘录、TextEdit、Finder 中的真实直接粘贴矩阵，包含文本、富文本、图片、多文件和队列。
- 多显示器、全屏空间、权限在使用中撤销、目标应用退出等交互。
- VoiceOver 朗读流程、中文输入法实际组字和高对比/减少透明度的完整人工走查。
- Intel Mac 与 macOS 14～26 的实机兼容性。
- 抽屉 150 ms 的正式 P95 测量，以及大型真实资料库在持续 OCR/归档负载下的交互性能。

## 安装包检查命令

可独立复核签名、架构、磁盘镜像和校验值：

```sh
codesign --verify --deep --strict "$HOME/Library/Caches/Mica/Build/Vestigio.app"
lipo -info "$HOME/Library/Caches/Mica/Build/Vestigio.app/Contents/MacOS/Mica"
hdiutil verify "$HOME/Library/Caches/Mica/Build/Vestigio-1.2.2.dmg"
# 在仓库 dist 目录中执行：
shasum -a 256 -c SHA256SUMS.txt
```

这些检查证明产物完整性与签名结构，不代表已获得 Developer ID 公证、macOS 授权或所有设备上的运行验证。

本次交付目录 `dist/` 另含源码 ZIP、`test-results.txt` 与以文件名为条目的 `SHA256SUMS.txt`；在该目录运行 `shasum -a 256 -c SHA256SUMS.txt` 可检查交付副本。

## 历史设计复核：Mica 1.1（2026-10-19～20）

以下截图来自此前 Mica 1.1 的独立演示资料库，不代表 Vestigio 1.2.0 的当前界面。当时检查顺序为资料库浏览、选中内容详情、底部抽屉、设置与快捷键。截图保存在 `docs/design-review/2026-10-19/`，保存后均重新打开核对。演示内容不进入正式资料库。

| 步骤 | Before | After / 状态 | 证据 |
| --- | --- | --- | --- |
| 1. 浏览资料库 | 默认空详情占约三分之一窗口，顶部标题和口号挤占内容 | 184pt 导航，默认全宽内容，宽窗口搜索进入60pt工具栏；当前1120pt窗口展示三列。显示正常 | 01-library-before / 10-library-final |
| 2. 查看详情 | 自动标题和正文重复，元数据始终占位 | 按需展开300pt详情；主要内容优先，信息和OCR折叠。浅色链接、深色图片显示正常 | 02-detail-before / 06-detail-after / 08-dark-image-after |
| 3. 呼出抽屉 | 各类型近似白色盒子，来源图标及时间层级弱 | 图片、色值、文件、文本和链接分别呈现；真实来源应用图标，稳定分钟级时间。搜索聚焦、方向键选择、Esc关闭正常 | 03-drawer-before / 11-drawer-final |
| 4. 设置与快捷键 | 页面级标语、大块空白、修饰键拼装 | 紧凑原生控件，620×580窗口，直接录制组合。演示环境Ctrl+Option+K录入、恢复默认、Esc取消正常 | 04-settings-before / 12-settings-final |
| 5. 首次引导 | 大标题和功能宣传区 | 两项权限说明与开始操作完整可见。使用新隔离目录检查，未授予额外权限 | 13-onboarding-final |

1.1 当轮静态检查包含中英文、浅深色、文字/链接/图片/颜色/文件卡片，原生控件有可访问名称。截图不能证明完整VoiceOver朗读、高对比度或动态效果的可访问性；这些仍在上文待验证范围。演示模式禁用Carbon全局快捷键，因此录制实测不代表系统冲突和真正跨应用全局触发已通过；相关暂停、恢复及失败回退路径完成代码审查。动画帧率与端到端延迟没有新测量结果。

Mica 1.1 资料库：

![Mica 1.1 资料库](design-review/2026-10-19/10-library-final.jpg)

Mica 1.1 抽屉：

![Mica 1.1 抽屉](design-review/2026-10-19/11-drawer-final.jpg)

按需详情与深色：

![链接详情](design-review/2026-10-19/06-detail-after.jpg)

![深色图片详情](design-review/2026-10-19/08-dark-image-after.jpg)

Mica 1.1 设置：

![Mica 1.1 设置](design-review/2026-10-19/12-settings-final.jpg)

当时首次引导另用全新隔离目录检查，未点击权限授予或完成引导；两项权限说明及开始操作完整可见（13-onboarding-final.jpg）。该轮 1.1.0 DMG 曾只读挂载并验证包内签名与双架构；当时将本机应用更新至 Mica 1.1.0，并把前一版保存在本机缓存的 Previous 目录，正式资料库没有被替换。

![首次引导](design-review/2026-10-19/13-onboarding-final.jpg)


## 1.2.8 / build 12（2026-10-23）

138项自动测试通过；粘贴反馈、资料库与搜索的变更和原生验证范围见 `interaction-refinement/2026-10-23/README.md`。测试、构建与打包日志保存在dist对应1.2.8文件中。
