# FreePaste 官网

中英文产品介绍与下载页。按 Kiro 首页的黑底、紫色、12 列栅格、首屏侧栏、交错功能区、居中 FAQ 与紫色下载区重新排版。保留 FreePaste 几何爪印品牌与真实产品信息，不复用 Kiro 标识、产品图片或专有字体。浅紫展示区使用真实原生 1.3.0 资料库截图，内容来自独立演示数据。官网顶部显示几何爪印与 FreePaste 名称；Mac 顶部状态栏只显示爪印图标。

## 本地开发

`dist/` 可直接静态托管，HTML / CSS / 原生 JavaScript，无 React 和运行时 CDN。字体、Lucide 图标及 Motion 动效均自托管。

```sh
cd website/vestigio
npm ci --ignore-scripts
npm run build:vendor
python3 -m http.server 4179 --bind 127.0.0.1 --directory dist
```

打开 http://127.0.0.1:4179/；结束后按 Ctrl+C。修改 HTML/CSS/app.js 不需要重新构建，修改依赖或图标集合后重建 vendor。

## 交互约定

- 语言：初次跟随浏览器语言；中文或英文可手动切换，并保存到 `vestigio-language`。无法使用 localStorage 时本次切换仍有效。正文、页面标题、描述、辅助标签和复制反馈同步切换。
- 字体：本地 Geist Sans 用于正文与标题，Geist Mono 用于快捷键与校验信息；中文优先苹方。中英文分别设定字号、行距、字距与段落宽度。正文双语在静态 HTML 中，加载前即确定语言，避免切换闪烁。
- 图标：Lucide 1.60.0，统一 1.6px 描边。仅打包选中的十个图标。
- 动效：Motion 14.4.0，`motion/mini` 用原始 transform/opacity；入场 450–500ms，按钮反馈 120–180ms，语言滑块 220ms。按钮填色与图标反馈同样使用 Motion；无循环装饰或滚动劫持。系统锚点滚动尊重减少动态效果设置。
- 无障碍：键盘操作即时响应，原生 details/summary，焦点轮廓，aria-pressed 和复制结果 live region。尊重并动态响应 prefers-reduced-motion。
- 资料库截图：页面保持完整构图；点击图片或“查看大图”打开原生 dialog。手机可在大图中横向查看。支持 Escape、背景点击、关闭按钮，焦点返回对应入口；动效使用 Motion 并遵循减少动态效果。
- 下载与 FAQ 无需脚本；复制校验值需要浏览器 Clipboard API，失败会提供手动复制提示。

## 文件结构

- `dist/index.html`：静态双语页面、版本说明与 SHA-256。
- `dist/styles.css`：响应式布局与静态控件状态。
- `dist/app.js`：语言、Motion、Lucide、校验值复制。
- `dist/demo.js`：历史交互示例脚本保留，当前页面不再加载。
- `src/vendor.js` / `scripts/build-vendor.mjs`：按需依赖构建。
- `dist/vendor/`：生产 ESM、版本清单和许可证；15,028 bytes，gzip 6,209 bytes。
- `dist/assets/`：本地字体、favicon、1.3.0 真实资料库截图；旧版截图保留但不再引用。
- `dist/downloads/`：带版本号的真实安装包。
- `qa/kiro-copy/` / `design-qa.md`：本轮桌面、手机、平板对照与交互验证记录；此前 QA 目录作为历史保留。

## 下载与发布

当前下载 **1.3.0（build 14）**，6,275,297 bytes（5.98 MiB）。macOS 14+，Apple Silicon / Intel 通用包。当前为开发签名的个人预览版，尚未 Developer ID 公证；Intel 设备尚未实机验证。上述说明在两个语言版本中保留。没有账号、iCloud 或自动更新。

1.3.0 将 Mac 状态栏改为单枚爪印图标，保留完整菜单；官网导航保留品牌名称。此前 1.2.8 增加抽屉粘贴目标及不抢焦点的手动粘贴提示，资料库卡片减少容器层次；搜索提供命中词高亮、正文与 OCR 上下文，以及可单独移除或一键清除的筛选条件。保留单枚几何爪印、双击历史图片粘贴和既有菜单栏入口。SHA-256：`c88ba48007938f2f324613b351325eee4f8a4caddd7b8a29605fd385d75aa0d8`。

更新安装包时同步两个语言的版本说明、下载文件名、大小和 SHA-256。通过实际 HTTP 读取安装包并校验字节。旧版本链接暂时保留。

`.openai/hosting.json` 绑定现有 Sites 项目。网址 https://vestigio-for-mac.pumpkiiinnnn.chatgpt.site/ ，沿用当前仅所有者可见的私人预览权限。用 Sites source workflow 推送准确源码、打包 dist，然后发布同一项目；不要另建网站或自行扩大访问范围。
