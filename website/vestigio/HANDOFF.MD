# FreePaste 官网交接

新任务先读项目根目录 `../../HANDOFF.MD`。

当前品牌 FreePaste；目录 `website/vestigio`、既有 Sites project_id、旧域名及 `vestigio-language` 存储键为兼容项，不能直接全文替换。官网显示爪印与文字，Mac 右侧状态栏只显示爪印。

下载：`dist/downloads/FreePaste-1.3.0.dmg`。真实示例截图：`dist/assets/freepaste-library.jpg`。旧下载保留兼容；不要发布用户正式资料库的截图。

发布性能预算：不新增前端依赖或远程资源，截图 <350kB；本次 297,953 bytes，app.js gzip 3,112 bytes，vendor/字体不变。部署之前用 source helper 打包准确提交，保留当前私有访问范围，凭证只通过 stdin。
