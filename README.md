# FreePaste

原生 macOS 剪贴板工具，使用 Swift 6、SwiftUI、AppKit 和系统 SQLite。支持 macOS 14 及以上版本，安装包同时包含 Apple Silicon 和 Intel 架构。

FreePaste 将历史保存在本机，通过底部抽屉快速取用，也提供独立资料库。没有账号、iCloud 同步、订阅、在线 AI 或自动更新服务。

FreePaste 直接表达复制与粘贴的用途；此前名称为 Vestigio。1.2.0 采用嵌套面板、炭黑与雾白双主题、暖橙强调色。

1.2.0 界面截图、参考对照与迭代修复见 [设计验收](design-qa.md)。1.2.1 修复图片采集与完整内容恢复，图片会保存到本机资料库，预览缩略图与完整图像数据分开处理，详见 [图片验证](docs/image-validation/2026-10-20/README.md)。

1.2.3 增加抽屉竖向滚轮横向浏览、历史使用后置顶和可配置的 ⌥V 纯文本粘贴；保留 1.2.2 的首次抽屉预绘制优化。

1.2.4 增加相同内容合并，保留自定义标题与收藏；格式不同的富文本仍分别保存。设置中的保留时间旁直接显示磁盘占用，并提供空间明细与清理。安装镜像增加中英文拖入 Applications 指引。

1.2.5（build 9）取消抽屉独立的 LINK／TEXT 类型栏，将来源、时间、收藏和快捷键合并至 28pt 底栏。默认 320pt 高度下，内容预览由约 148pt 增至 183pt；链接减少重复信息，文字按剩余空间展示更多行，图片不再叠加标题。资料库布局保持原样。实际截图和检查范围见 [抽屉空间优化](docs/drawer-density/2026-10-21/README.md)。

1.2.7（build 11）：应用和菜单栏换成确认的单枚几何爪印，图标不含文字。历史卡片、图片详情和大图预览均支持双击粘贴；预览中的 ⌘C 和 Return 操作当前图片。图片回写提供完整尺寸的 PNG、TIFF 及原始格式，粘贴时固定目标应用，避免重新使用历史时指向旧窗口。

当前版本为 **1.3.0（build 14）**：应用、窗口、菜单、备份默认名称及安装包统一改名为 FreePaste，继续使用现有资料库。Mac 顶部状态栏只显示爪印图标，点击可打开主界面、设置或退出。保留 1.2.8 的改进：抽屉显示当前粘贴目标；直接粘贴不可用时，抽屉关闭后仍显示不抢焦点的手动粘贴提示。资料库卡片移除独立类型栏和内层边框，来源、时间与收藏集中到底栏；搜索增加命中词高亮、正文与图片 OCR 的命中上下文，以及可单独移除或一键清除的筛选摘要。清除条件保留当前收藏夹或收藏范围。

## 已实现

- 文本、RTF/HTML 富文本、链接、图片、颜色、单文件和多文件记录；保留可读取的原始剪贴板格式及条目顺序。
- 中文及英文搜索，类型、来源应用、日期和收藏夹筛选；图片文字由本机 Vision 识别并加入搜索。
- 收藏夹、多选、拖放整理、排序、文本副本编辑、图片旋转、内容导出。
- 全局快捷抽屉、纯文本粘贴、批量文本合并、多文件复制和顺序粘贴队列。
- 暂停记录、定时恢复、应用排除、敏感及临时标记过滤、历史保留策略。
- 相同内容去重；按最近复制或使用时间保留 7 / 30 / 90 天或永久，收藏不随期限清理；磁盘占用明细与手动清理。
- 文件引用、手动归档副本、失效文件重新定位、完整备份和恢复前回滚快照。
- 中英文、浅色/深色/跟随系统、键盘操作、辅助功能标签与减少动态效果适配。

## 安装与使用

1. 使用安装镜像时，打开 `FreePaste-1.3.0.dmg`，按中英文提示，将左侧 `FreePaste.app` 沿箭头拖到右侧 `Applications`。
2. 从“应用程序”打开 FreePaste，完成首次引导。剪贴板读取与辅助功能是两项独立权限。
3. 在其他应用复制内容，用 `⌘⇧V` 打开抽屉；双击内容，或选择后按 Return 粘贴。
4. 抽屉底栏显示“粘贴到…”或“复制后按 ⌘V”。未启用辅助功能或无法直接粘贴时，独立提示会说明下一步；回到目标应用按 `⌘V` 即可。

屏幕顶部菜单栏只显示爪印图标。点击它，首项“打开主界面”可进入资料库，底部“退出 FreePaste”可完全退出应用。关闭资料库窗口后，这个入口继续保留。详细操作和权限说明见 [使用说明](docs/使用说明.md)。

复制应用完成后可推出安装磁盘。镜像内只显示应用和 Applications 快捷方式，安装说明直接呈现在背景上。Finder 若偏好在标签页中打开文件夹，外层窗口样式会随用户设置，拖动目标仍可直接使用。

本版本用于个人 Mac，未完成 Developer ID 公证，不作为面向公众分发的发行版。自建版本默认使用 ad-hoc 签名；可通过 `MICA_SIGN_ID` 指定本机可用的开发签名。系统可能要求按其提供的流程确认打开应用。

## 从源码构建

需要完整 Xcode、其命令行工具和 Python 3。当前工程在 Xcode 26.2 上构建验证；使用支持源码语法的 Swift 6 工具链。没有需要联网安装的第三方 Swift 包。

在仓库根目录运行：

```sh
swift build
swift test
```

制作通用 `.app` 与 DMG：

```sh
bash scripts/build-app.sh
bash scripts/package-dmg.sh
```

构建与打包脚本默认将以下产物写入 `~/Library/Caches/Mica/Build`；实际完成的验证见 [测试记录](docs/TESTING.md)：

| 文件 | 用途 |
| --- | --- |
| `FreePaste.app` | 已签名的通用应用 |
| `FreePaste-1.3.0.dmg` | 安装镜像；两个可见项目为应用与 Applications 快捷方式，背景含中英文安装指引 |
| `SHA256SUMS.txt` | DMG 校验值 |
| `build.log` | Xcode 构建日志 |

构建脚本会生成 Xcode 工程，将已保存的品牌图标转换为各尺寸资源，构建两个架构、清理产物的扩展属性，并验证签名。产物放在本机缓存目录，避免在同步目录中直接签名。脚本只覆盖具有 `local.joey.mica` 标识的同名输出应用。

DMG 打包脚本用 AppKit 绘制 2× 背景，并写入 Finder 图标位置、窗口布局及品牌磁盘图标。所需 Python 库以固定版本保存在仓库内，打包无需联网安装；说明见 [安装镜像资源](Resources/Installer/README.md)。

指定开发证书或其他输出目录：

```sh
MICA_SIGN_ID='本机可用的签名身份名称' bash scripts/build-app.sh
MICA_OUTPUT="$HOME/Library/Caches/Mica/CustomBuild" bash scripts/build-app.sh
MICA_OUTPUT="$HOME/Library/Caches/Mica/CustomBuild" bash scripts/package-dmg.sh
```

也可在 Xcode 中打开 `Mica.xcodeproj`，选择 `Mica` scheme 运行。添加或删除应用源码文件后，运行 `python3 scripts/generate-project.py` 更新工程。自动化测试通过 Swift Package 运行。

### 演示与独立数据目录

演示模式提供示例内容，禁用后台剪贴板采集和全局快捷键注册。默认使用系统临时目录 `$TMPDIR/Mica-Demo`（由 `FileManager.default.temporaryDirectory` 提供），不混入正式资料库：

```sh
swift run Mica --demo
```

也可以用 `--data-dir /tmp/Mica-Preview` 明确指定独立目录。需要演练真实采集时，指定另一个独立目录并省略 `--demo`。进行此类验证前先退出正在运行的 FreePaste，避免重复菜单栏实例与快捷键冲突。演示界面的“复制”操作仍会正常写入系统剪贴板。

## 数据与实现边界

正式资料库默认位于 `~/Library/Application Support/Mica/`。SQLite 保存条目、格式信息和收藏关系，资源目录保存图片、剪贴板二进制数据及归档文件，设置保存为 JSON。核心存储与检索在 `MicaCore`；应用协调、窗口及系统服务在 `Mica`；界面集中在其 `UI` 目录。

“设置 → 存储”在保留时间旁显示资料库的**磁盘占用**，不是运行内存。展开“空间详情”可查看内容与归档、缩略图、数据库与搜索索引、设置及其他文件。可确认清理过期历史并压缩资料库，或清空全部未收藏历史；收藏内容始终保留。外部引用的原文件及资料库目录以外的备份不计入该占用。

FreePaste 不上传资料库；链接预览不主动抓取网页，点击“打开链接”时由浏览器处理。资料库和 `.micabackup` 没有应用级加密，本机账户权限及磁盘加密由 macOS 管理。应用排除和敏感标记过滤不能识别所有未被来源应用标记的密码。

复制的图片保存完整图像内容；Finder 中单独复制图片或同时复制一组可读取图片时，也会保存图片内容。读取和图像处理有容量限制，详见 [使用说明](docs/使用说明.md#图片内容与文件归档)。普通文件和包含其他文件类型的混合选择仍默认保留引用。要长期保留这些普通文件，先执行“归档文件副本”。备份包含已保存的图片和已归档副本，不会自动将所有外部引用的文件复制进去。

直接粘贴会恢复目标应用焦点后发送 `⌘V`。系统只能确认请求已发送，无法保证任意第三方应用接受了内容；目标应用仍决定支持的格式。当前自动化测试与实机验证的范围见 [测试记录](docs/TESTING.md)。

## English quick start

FreePaste is a native, local clipboard manager for macOS 14+. It includes a bottom drawer, searchable library, collections, local OCR, file archiving, paste queues, and backup/restore. It has no account, iCloud integration, online AI, or third-party Swift dependencies.

Build with `bash scripts/build-app.sh`, then create the installer with `bash scripts/package-dmg.sh`. Outputs are in `~/Library/Caches/Mica/Build`. Press `⌘⇧V` to open the drawer and `⌘⌥V` to paste the next queued clip. Direct paste requires Accessibility permission; copying and manual `⌘V` remain available without it.

Version 1.2.4 (build 8) merges repeated copies while keeping titles and collections; distinct rich-text formatting is preserved. Settings → Storage shows disk usage next to retention (7, 30, 90 days, or forever), with a breakdown and confirmed cleanup actions. Retention uses the last copy or use time and protects clips in collections. The DMG presents a bilingual guide: drag the app into Applications, open it there, then eject the disk.

Version 1.2.5 (build 9) gives drawer content more room: separate type headings are removed, while source, time, collection status, and shortcuts share one 28pt footer. At the default 320pt drawer height, the preview grows from approximately 148pt to 183pt. Text adapts to the available height, links avoid repeated labels, and images have no title overlay in the drawer. The library layout is unchanged. See the drawer QA record for screenshots and the limited verification scope of this update.

Version 1.2.7 (build 11) replaces the V artwork with the approved single geometric paw. Double-click saved images in cards, details, or the full preview to paste; preview Copy and Return use the displayed image. Image replay supplies full-resolution PNG and TIFF alongside originals, and paste destinations are captured before asynchronous image preparation. The menu bar remains available for opening the library, settings, or quitting.

Version 1.3.0 (build 14) renames the app to FreePaste while preserving the existing library, settings, bundle identity, and backup format. It uses an icon-only paw in the Mac menu bar, with the full library, settings, and quit menu retained. It includes the 1.2.8 improvements: it shows the paste destination in the drawer. When direct paste is unavailable, a nonactivating message stays visible after the drawer closes and explains whether to paste manually or choose the clip again. Normal dispatch stays quiet and does not claim the target accepted it. Library cards remove the separate type strip and inset border, with source, age, and collection status in one footer. Search highlights literal matches, reveals matching body/OCR context, and keeps active filter chips visible. Remove one condition or clear search and filters while retaining the current collection or pinned scope.

The local database and backups are not encrypted by the app. This personal build is not notarized for public distribution. See the Chinese usage guide and test record for detailed behavior and verification limits.

## 从 Vestigio / Mica 更新

FreePaste 是同一个本地应用的品牌与界面更新。应用标识 `local.joey.mica`、数据目录 `~/Library/Application Support/Mica/`、`.micabackup` 备份格式及内部 Swift target 保持兼容；更新会继续使用原资料库。

更新时先退出 Vestigio / Mica，将 `FreePaste.app` 放入“应用程序”，再移走旧的 `Vestigio.app` / `Mica.app`。应用文件改名不会自动移除旧版本，请避免同时运行两个实例。保留 `Application Support/Mica` 数据目录；删除旧的 `.app` 不会删除资料库。系统若要求重新确认权限，按提示授权即可。

## 许可证

项目自有源码采用 [MIT License](LICENSE)；第三方组件和字体遵循各自附带的许可证。
