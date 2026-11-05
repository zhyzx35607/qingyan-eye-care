# 语音模块接入与验证

实时语音通过独立 `VoicePage(api: api)` 页面使用。聊天输入通过 `recordTranscription(context, api)` 弹窗录音，识别后返回文字，用户检查后自行发送。没有服务配置时显示服务端说明，不生成虚假的识别结果。

## 服务配置

实时语音使用后端 `/api/ws/voice` 代理。服务端配置 `QWEN_REALTIME_URL` 和 `AI_API_KEY`，客户端只持有清眼登录令牌。`/api/health` 的 `voice_configured` 控制可用状态。连接检查只检测本地后端与配置状态，开始通话进一步验证上游连接及 `session.updated`。

语音输入使用 `/api/speech/transcribe`，按服务端说明配置 `SPEECH_API_URL`。录音采集 16 kHz、单声道、PCM16，最长 60 秒；结束后在内存封装 WAV 作为 multipart `file` 上传，没有固定平台文件路径。

## 实时协议

- 使用 `Api.wsUri('/ws/voice')` 构建地址，避免硬编码服务域名或供应商密钥。
- 发送 `session.update` 设置 PCM16 输入输出、服务端 VAD 和转写；等待 `session.updated` 后启动音频。
- 麦克风输出 16 kHz PCM16，通过 `input_audio_buffer.append` 的 Base64 `audio` 发送。
- 接收 `response.audio.delta` 的 24 kHz PCM16，分块加入有界播放队列，并等待播放器反压。
- 展示 `conversation.item.input_audio_transcription.completed` 和 `response.audio_transcript.delta` 的文字。
- 手动打断发送 `response.cancel`，清空本地播放队列并重启播放器；静音时不发送麦克风数据并清空输入缓冲。
- 挂断、页面退出及应用进入后台均释放录音、播放和 WebSocket 资源；连接和会话就绪各有超时。

不同供应商和模型的实时协议可能有差异。当前实现面向兼容 Qwen Realtime 事件的代理；模型配置、转写模型支持和采样率需要用实际服务验证。

## 平台要求

Web 使用原生 getUserMedia 与 AudioWorklet 发起浏览器录音授权，不调用 permission_handler 的 Web 麦克风授权流程。Web 录音由 `pcm_web.dart` 持有音轨并在停止时逐一调用 track.stop，防止浏览器持续占用麦克风；原生平台录音与跨平台播放使用 flutter_sound。浏览器需 HTTPS 或 localhost 安全上下文，并允许麦克风与音频播放。Android 需 RECORD_AUDIO 权限。移植 iOS 时需添加 NSMicrophoneUsageDescription、相应权限宏及音频会话实机验证。

## 手动验收

1. 未配置服务时打开实时语音，连接检查应明确显示未配置；点击开始通话不应伪造转写。
2. 麦克风检查请求权限，采集两秒后停止；拒绝权限显示可操作错误。
3. 配置有效上游后通话，说一句话，检查录音转写、回复文字与回复声音；检查连续两轮对话。
4. 回答过程中打断，应停止已排队声音；静音期间不上传录音；挂断与返回后麦克风占用应消失。
5. 服务不可达、服务端关闭、会话就绪超时均应显示错误，可重新开始。
6. 聊天录音取消不发送，完成录音调用实际转写接口；未配置接口显示 503 说明；识别文字仅填入输入框。

代码静态分析不代表已完成实际模型语音质量、浏览器设备或 Android 真机验证。实际验收结果应记录在项目测试说明中。
