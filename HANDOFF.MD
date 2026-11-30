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
