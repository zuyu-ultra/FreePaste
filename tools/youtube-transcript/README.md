# 听稿 TINGAO

输入 YouTube 链接，提取视频字幕；没有字幕时可用本机 Whisper 将声音转成文字。也支持上传本地音视频，提供可搜索的段落与时间轴、一键复制、TXT / Markdown / SRT 导出，以及浏览器中的最近记录。

这是独立工具，位于 `tools/youtube-transcript/`，与同仓库的 Vestigio 应用分开运行。

## 打开工具

macOS 双击 **启动听稿.command**，或在此目录运行：

```sh
./start.sh
```

启动脚本使用 [uv](https://docs.astral.sh/uv/getting-started/installation/) 安装锁定的依赖和 Python 3.12，随后打开 **http://127.0.0.1:8765**。首次启动需要联网安装依赖。此工作区已经安装好运行环境。

如果端口被其他程序占用：

```sh
./start.sh --port 8766
```

关闭终端会结束服务。也可以按 `Ctrl+C` 退出，下次仍用同一个脚本打开。工具只监听本机回环地址。

## 使用

1. 粘贴 `youtube.com/watch?v=…`、`youtu.be/…`、Shorts、直播回放或嵌入链接，也可以直接输入 11 位视频 ID。
2. 默认“自动”模式先取字幕，没有字幕才下载音频并使用 Whisper。“仅字幕”不会下载音频；“语音识别”直接从音频转写。
3. 语言选项用于选择字幕语言或告诉 Whisper 视频中的口语语言。**不会翻译原文。** 自动选择字幕时优先人工字幕，语音识别时由 Whisper 检测口语语言。
4. 查看、搜索或复制文字稿；可导出 TXT、Markdown 或带精确时间码的 SRT。文字稿中的时间可以跳转回 YouTube。
5. 已有本地文件时，选择上传音视频。文件上限 250 MB，时长上限 3 小时；语音识别完成后删除临时媒体文件。

Whisper 的 tiny / base / small 模型按需下载并保存在 Hugging Face 的用户缓存目录。模型越大，通常识别越好、处理越慢。默认 base；快速试用可选 tiny。模型下载完成后，本地文件的转写可离线运行，无需付费 API Key。只想安装字幕功能时，可执行 `uv sync`，随后 `uv run python app.py --open`。

## YouTube 访问限制

视频字幕不是保证可用的公共 API。YouTube 可能限制当前网络地址、要求登录，或限制某些视频的地区和年龄；私密、已删除、付费或正在直播的视频也可能无法处理。工具会显示失败原因与可执行的下一步。遇到网络封锁时，不会将其误报为“无字幕”，也不会静默开始耗时的模型下载。你仍可用手头已有的本地音视频进行转写。

如你的网络需要现有 HTTP 代理，在启动前配置环境变量：

```sh
export YTT_PROXY=http://127.0.0.1:7890
./start.sh
```

也支持已有的 `HTTP_PROXY` / `HTTPS_PROXY`。没有环境配置时，会自动读取 macOS 系统代理，双击启动也可生效；用 `YTT_PROXY=direct ./start.sh` 可明确停用代理。字幕、视频信息和音频下载使用同一代理配置。代理地址不会写入文字稿或浏览器，界面只显示是否检测到代理，不显示账号或密码。**代理生效不代表 YouTube 一定放行**：同一出口可能允许部分视频，对另一些视频要求登录验证，此时应切换可播放该视频的节点再试。

工具不读取浏览器 Cookie。yt-dlp 的完整 YouTube 支持还需要 JavaScript 运行时；会使用可用的 Node.js 22+ 或 Deno。已安装 `yt-dlp[default]`，含官方 EJS 组件。音频由 PyAV 解码，不要求另装 FFmpeg 命令行程序。

## 数据保存

转写在本机运行，字幕及音频从 YouTube 请求，首次模型下载从 Hugging Face 请求。不会将音频发送到第三方转写 API。最近记录保存在当前浏览器的本地存储中，可以清空；存储容量不足时以界面提示为准，建议下载保留重要文字稿。共享电脑上的同一浏览器用户可以看到这些记录。服务内存中的任务最多保留 20 个，24 小时后在新任务提交时清理，重启服务会清空。

同一时间只处理一个任务，避免模型争抢内存。重启服务会中断正在进行的任务。

## 开发与验证

```sh
uv sync --extra whisper --extra dev
uv run --extra whisper --extra dev pytest -q
uv run --extra whisper python app.py
```

依赖版本由 `uv.lock` 锁定。接口包括 `GET /api/health`、`POST /api/jobs`、`POST /api/jobs/upload`、`GET /api/jobs/{id}`、`GET /api/jobs/{id}/download?format=txt|md|srt`。

本机已完成 56 项自动测试及真实音频的浏览器转写验证；范围和 YouTube 网络限制见 [验证记录](qa/README.md)。

## 开源组件

没有整体复制现成应用；围绕这些开源库实现了本地任务服务和中文界面：

| 组件 | 用途 | 上游许可 |
| --- | --- | --- |
| [youtube-transcript-api](https://github.com/jdepoix/youtube-transcript-api) | 读取字幕和语言列表 | MIT |
| [yt-dlp](https://github.com/yt-dlp/yt-dlp) | 获取视频信息、下载原始音轨 | Unlicense，部分打包依赖另有许可 |
| [faster-whisper](https://github.com/SYSTRAN/faster-whisper) | 本地语音识别 | MIT |
| [FastAPI](https://github.com/fastapi/fastapi) | 本地 HTTP 服务 | MIT |

模型权重及各个传递依赖遵循它们自己的许可。
