# FreePaste 当前资产（2026-10-30）

- 1.3.0 / build 14 正式更名为 FreePaste，继续使用已确认的几何爪印图标、现有字体、Lucide 和 Motion。没有增加前端依赖或外部请求。
- `dist/assets/freepaste-library.jpg`：2240×1520，297,953 bytes。通过 CUA 从独立演示 Release bundle 直接截取的原始 JPEG；只有示例内容。数据目录 `/tmp/FreePaste-Brand-20261030`，QA bundle ID `local.joey.freepaste.brandpreview`，正式安装包不包含演示启动标记。网页完整使用新截图，不修改截图内文字或像素。
- 下载 `dist/downloads/FreePaste-1.3.0.dmg`，6,275,297 bytes（5.98 MiB），SHA-256 `c88ba48007938f2f324613b351325eee4f8a4caddd7b8a29605fd385d75aa0d8`。
- 旧域名、旧下载和历史截图保留兼容；页面只引用 FreePaste 新截图和新下载。以下为旧版资产沿革。

---

# 当前页面资产（2026-10-23 字体与截图更新）

- 当前页面使用自托管 Geist Sans 正文字体、Geist Mono 快捷键字体、几何爪印、Lucide 1.60.0 图标与 Motion 14.4.0 动效。
- 正文与标题 Geist Sans 来自 Vercel 官方开源仓库固定 commit `1d6dfdb6e58c0ddd841c1e24e59aef01ec3916e4`，路径 `fonts/Geist/webfonts/Geist[wght].woff2`。原始文件字节保存为 `dist/assets/geist-sans.woff2`，69,760 bytes；SHA-256 `2ffebe993e969069a9789d15164b7715d42491b5835516c5e3b935d5f81b05f1`。许可证为 SIL OFL 1.1，随文件保存在 `Geist-OFL.txt`，与同仓库的 Geist Mono 共用许可。没有取用 Kiro 专有字体。中文采用系统中文字体。
- `dist/assets/library-1.2.8.jpg` 来自 `../../docs/interaction-refinement/2026-10-23/01-library-light.jpg`，2240×1520，原始像素未修改。SHA-256 `c41a33b603e90ac6f59ee6a628f3805ceafbbc3fc215d60916670d3ec2019e95`。
- 截图内容均来自独立演示资料库，来源与验证见原生项目同目录 README。没有读取或发布用户真实历史。页面 CSS 仅裁掉系统窗口标题条；打开大图显示完整原件。英文网页明确在 alt 中说明截图是中文应用界面。
- 当前 DMG 为 `dist/downloads/Vestigio-1.2.9.dmg`，build 13，6,271,945 bytes（5.98 MiB），SHA-256 `4f5e8c169bc06f290ecab104dd8f7c3a9ed35c5b086a2472da6cab2e9e769a3e`。原生 1.2.9 仅精简菜单栏状态项，完整菜单保持不变；截图继续使用 1.2.8 演示资料库。

以下为资产来源及旧版记录。

# Vestigio 网站资产

整理日期：2026-10-21。以下产品资产从仓库原件直接复制，未修改图片像素或安装包内容。网站目录中的图片不是参考站素材。

## 产品截图与图标

| 网站文件（相对 `dist/`） | 仓库来源 | 尺寸 / 用途 |
| --- | --- | --- |
| `assets/library-light.jpg` | `docs/design-review/2026-10-20/21-library-light-release.jpg` | 2240×1520，浅色资料库 |
| `assets/library-dark.jpg` | `docs/design-review/2026-10-20/15-library-dark-release.jpg` | 2240×1520，深色资料库 |
| `assets/drawer.jpg` | `docs/design-review/2026-10-20/19-drawer-release.jpg` | 5120×640，深色英文抽屉 |
| `assets/app-icon.png` | `Resources/Brand/Vestigio-Icon-1024.png` | 1024×1024，Vestigio 应用图标 |

截图来自 **Vestigio 1.2.0** 的原生 Release 应用。根据仓库 `design-qa.md`，资料库使用独立演示目录 `/tmp/Vestigio-Design-20261020`，包含 11 条示例及 3 个收藏夹。可见文案、示例文件名与山景图可以和 `Sources/Mica/DemoData.swift` 对应；山景是代码绘制的演示内容。已逐张检查所选截图，不含用户正式剪贴板记录、账号或个人文件路径。本次整理没有读取用户正式资料库。

两张资料库截图左上角保留系统自动化指示；抽屉截图保留光标覆盖层。网页可通过布局裁切显示区域，但不应声称这些 1.2.0 静态截图验证了 1.2.2 的动画性能。没有收录正式安装实例截图 `22-shortcut-recovery-release.jpg`，也没有使用 `references/` 的其他产品设计图。

图标的生成来源与提示保存在 `Resources/Brand/README.md` 及 `Resources/Brand/icon-prompt.txt`。

## 下载包

- 网站文件：`dist/downloads/Vestigio-1.2.2.dmg`
- 仓库来源：`dist/Vestigio-1.2.2.dmg`
- 版本：**1.2.2，build 6**
- 大小：**5,771,119 bytes（5.50 MiB）**
- SHA-256：`13fb4aeeea83fc7dd777d624deb6848ff577e1b5bb94b88d12fcc3dfd4743eb3`

本次复制后重新计算 SHA-256，与源文件及仓库 `dist/SHA256SUMS.txt` 一致。此前构建、签名与镜像检查记录见 `docs/TESTING.md`；本次资产整理没有重新构建、安装或启动应用。

下载说明应保留以下事实：

- 最低部署目标 macOS 14，安装包包含 Apple Silicon 与 Intel 架构；Intel 及较早 macOS 的实机验证尚未完成。
- 当前为个人构建，**未完成 Developer ID 公证**。不能宣传为已公证、Mac App Store 发行版或已完成所有设备兼容验证。下载入口宜明确标注“个人预览版 · 未公证”。
- 打开 DMG 后将应用拖入“应用程序”。剪贴板读取与辅助功能分别授权；直接粘贴需要辅助功能，未授权时可复制后手动按 `⌘V`。
- 没有账号、订阅、iCloud 同步或自动更新服务。资料库留在本机，但资料库及备份没有应用级加密，敏感标记过滤不能识别所有未标记密码。
- 普通文件默认保存引用，长期保留需手动归档。图片保存完整内容，但读取及图像处理有容量限制；PNG 导出为转换后的静态图像，不是原文件与元数据的逐字节导出。详见仓库 `docs/使用说明.md`。

## Manrope 字体

- 文件：`dist/assets/manrope.woff2`
- 字体：Manrope，正体可变字重 **200–800**，Google Fonts 的 **Latin 子集**。
- 不含中文字形；中文界面应使用系统中文字体回退。
- Google Fonts CSS 来源：<https://fonts.googleapis.com/css2?family=Manrope:wght@200..800&display=swap>
- 原始 WOFF2：<https://fonts.gstatic.com/s/manrope/v20/xn7gYHE41ni1AdIRggexSvfedN4.woff2>
- SHA-256：`e310b55a7fd9677f5e3555e6c6c4d064fa1f1d24393f0ddbe217cea12a8c432f`
- 许可：SIL Open Font License 1.1，完整原文随网站保存在 `dist/assets/Manrope-OFL.txt`。
- 许可来源：<https://raw.githubusercontent.com/google/fonts/main/ofl/manrope/OFL.txt>
- Copyright 2018 The Manrope Project Authors (<https://github.com/googlefonts/manrope>)。

字体按原始字节保存，未转换或修改。许可证应随字体一起分发。网站可以自托管该字体，不必在访问时请求 Google Fonts。


## Inter 字体

- 文件：`dist/assets/inter.woff2`（73,016 bytes）。
- 字体：Inter，正体可变字体，Google Fonts 的 **Latin 子集**。不含中文字形，中文使用系统字体回退。
- 已读取 WOFF2 内 `fvar` 表核实：`wght` **100–900**（默认 400），`opsz` **14–32**（默认 14）。
- Google Fonts CSS 来源：<https://fonts.googleapis.com/css2?family=Inter:opsz,wght@14..32,100..900&display=swap>
- 原始 WOFF2：<https://fonts.gstatic.com/s/inter/v20/UcCo3FwrK3iLTcviYwYZ8UA3.woff2>
- SHA-256：`dd8a4575be9806105ac3decd02805cd2782fe7c05abb02c582316bc436ce03ae`
- 许可：SIL Open Font License 1.1，完整许可随网站保存在 `dist/assets/Inter-OFL.txt`。
- 许可来源：<https://raw.githubusercontent.com/google/fonts/main/ofl/inter/OFL.txt>
- Copyright 2020 The Inter Project Authors (<https://github.com/rsms/inter>)。

字体按 Google Fonts 原始字节保存，未转换或修改；许可允许随网站自托管并分发。参考站当前使用 Inter Display，本网站采用官方 Inter 的光学尺寸轴呈现对应显示字形，未复制参考站字体文件。保留原有 Manrope 资产以便回退。

## Geist Mono（2026-10-23）

- 文件：`dist/assets/geist-mono.woff2`，71,596 bytes。官方原始 WOFF2 字节，未转换、裁切或修改。
- 来源：Vercel 官方开源仓库 `vercel/geist-font`，固定 commit `1d6dfdb6e58c0ddd841c1e24e59aef01ec3916e4`，路径 `fonts/GeistMono/webfonts/GeistMono[wght].woff2`。
- 原始文件：<https://raw.githubusercontent.com/vercel/geist-font/1d6dfdb6e58c0ddd841c1e24e59aef01ec3916e4/fonts/GeistMono/webfonts/GeistMono%5Bwght%5D.woff2>。
- 字体内部版本：1.700。已使用 fontTools 读取 `fvar` 表核实可变字重轴 `wght` **100–900**，默认 **400**；正体。建议英文大标题用 400–450，等宽辅助标签用 400–500，避免过重。
- 含基本拉丁文、数字与常用标点；不含中文字形。中文仍使用系统字体回退，正文继续使用已有 Manrope。
- SHA-256：`afaacc4c5fbba89d2ebf7a02dc4070208540874592a5504d57175782fe893101`。
- 许可：**SIL Open Font License 1.1**，Copyright 2024 The Geist Project Authors。完整原文随网站保存为 `dist/assets/Geist-Mono-OFL.txt`（4,383 bytes）。
- 许可原文来源：<https://raw.githubusercontent.com/vercel/geist-font/1d6dfdb6e58c0ddd841c1e24e59aef01ec3916e4/OFL.txt>；SHA-256：`c683bfbcc7e087f5d37a54ef628f10387c451a83ddc459b151403a164ac46c90`。
- 下载来自字体作者官方仓库，不取用参考站 Kiro 的字体、标识或其他品牌资产。字体与许可证可随网站自托管分发，保留完整许可。


## 2026-10-23 Kiro 版式对照

参考 https://kiro.dev/ 的实际页面与 CSS 数值：黑色底面、#9147ff / #c59eff 紫色、12 列栅格、44–60px 标题范围、16px 按钮圆角、48px 展示区与下载区圆角、交错双栏和居中 FAQ。参考截图仅用于仓库 QA，不随 dist 发布。

没有分发 AWS Diatype、Kiro 标识、截图、视频、商标或文案。标题采用已许可的 Manrope 替代，Geist Mono 用于品牌和小标签。剪贴板示例为本站原生 HTML/JS，四条虚构片段，无用户剪贴板数据。中立链接使用 example.com。Lucide 与 Motion 版本不变，仍自托管。
