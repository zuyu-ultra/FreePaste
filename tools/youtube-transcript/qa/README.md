# 验证记录 · 2026-10-23

## 自动检查

- Python 3.12.11，macOS Apple Silicon。
- `python -m pytest -q`：**56 passed**。
- `node --check static/app.js`、`bash -n start.sh 启动听稿.command` 通过。
- 覆盖 YouTube 链接校验、字幕语言选择、上游异常与回退、代理优先级、媒体大小及时长、缺失依赖、任务状态、跨站请求限制、上传与磁盘错误清理、TXT / SRT / Markdown 内容及毫秒时间码。

## 真实转写

使用系统语音生成 5.157 秒 WAV，再通过本地页面选择 tiny / 英语上传。实际运行 faster-whisper / CTranslate2 CPU int8，得到：

> Welcome to the transcription test, this tool turns spoken words into readable text.

已在浏览器确认转写完成状态、正文、最近记录，刷新后可重新打开；搜索 `transcription` 显示 1 处高亮；时间轴与时间戳开关、整份文字稿复制均可用。已点击 SRT 导出，但自动化浏览器不允许打开其内部下载页，未确认下载文件落盘。服务端导出内容另有自动测试覆盖。

最初发现 faster-whisper 1.2.1 与 PyAV 19 的 `metadata_errors` 接口不兼容；已约束 `av>=11,<17`，锁定 16.1.0 后真实转写通过。未使用 FFmpeg 命令行。

## YouTube 实网检查

使用 yt-dlp 官方测试中的 `QRS8MkLhQmM` 视频。字幕库返回 `RequestBlocked`；yt-dlp 返回机器人登录验证。本地页面正确展示具体失败原因和代理 / 本地文件处理建议，未自动下载模型或误报成功。**当前网络下 YouTube 链接的成功提取尚未验证。** 可正常访问 YouTube 的网络仍可能受其风控限制。

## 页面检查

Tabbit 实际浏览器中检查了 1440×1000 桌面和 390×844 手机视口。手机无横向溢出。验证截图：

- [桌面工作台](workspace.png)
- [手机文字稿](mobile-transcript.png)
