# 清眼后端运行与服务接入

FastAPI 后端提供账户鉴权、SQLite 持久化、图片附件、病例、可恢复草稿、报告与历史记录。默认演示模式不依赖外部模型，AI 内容明确标记为演示。配置自己的服务后，通过下列适配器接入；服务失败时返回错误，不以演示内容替代真实响应。

## 启动与测试

在项目根目录使用 Python 3.11+ 创建虚拟环境并安装锁定依赖：

```powershell
python -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r server/requirements-lock.txt
.\.venv\Scripts\python.exe -m uvicorn server.main:app --host 127.0.0.1 --port 8765
```

保持服务运行，在另一个终端执行测试：

```powershell
.\.venv\Scripts\python.exe -m pytest server/tests -q
```

浏览器访问 `/docs` 可交互查看 OpenAPI，`/api/health` 返回服务配置状态。Android 模拟器使用 `http://10.0.2.2:8765`。真机需使用局域网 IP 并显式绑定 `--host 0.0.0.0`；允许的浏览器来源用 `CORS_ORIGINS` 逗号分隔配置。

如需外部服务，在项目根目录执行 `Copy-Item server/.env.example server/.env`，然后编辑 `server/.env` 填入自己的地址和密钥。该文件不提交到 Git。配置中的相对路径以 server 目录为基准，默认数据库为 `data/qingyan.sqlite3`，附件为 `data/uploads/`。

[schema.sql](schema.sql) 与 `database.py` 中的 SCHEMA 对应，包含 users、sessions、sms_codes、conversations、messages、uploads、cases、drafts、reports、risk、treatments、model_configs 共十二张表。HTTP 字段和草稿版本约定见 [接口文档](../docs/api-contract.md)。

## 模式与账号

`APP_MODE=demo` 首次启动创建 `student / Demo@2026`，手机号 `13800000000`，并生成一份报告样例。演示账号也使用 PBKDF2 密码散列，令牌随机生成并只在数据库保存 SHA-256 摘要，24 小时过期，可通过退出登录撤销。

`APP_MODE=live` 不创建演示账号，不返回演示验证码。已有数据库中的演示账号不会因切换模式自动删除，部署前应使用新的数据库并自行注册账号。角色用于区分界面入口；所有业务资源只允许创建者访问，本系统没有医院组织级授权模型。

演示模式下，未配置服务时的图像分类概率是固定展示样例，病灶分割状态为 `not_performed`；系统不宣称这些是上传图片的医学结果。全身风险使用可配置专用模型服务或真实图像服务附带的风险结果，未配置时仅展示明确标记的演示项目。

## AI 文本服务

应用个人设置中的“模型服务接入”支持按账户保存草稿、测试连接和选择 server/demo/custom 来源；操作与配置 API 见 [模型接入说明](../docs/model-integration.md)。只有当前账户的问诊、报告文字和治疗查询读取该覆盖配置，其他服务沿用环境变量。账户密钥保存在后端数据库，不在配置响应中返回，当前没有额外磁盘加密。

设置 `AI_BASE_URL`、`AI_API_KEY`、`AI_MODEL`，作为服务端默认值。自建无鉴权文本服务可不填密钥。适配器请求 `<AI_BASE_URL>/chat/completions`，有密钥时使用 Bearer 鉴权，SSE 携带最近 40 条会话消息。图像作为 data URL 放入当前用户消息，要求提供方模型支持视觉输入；如果模型不支持，由上游明确报错。必须收到 finish_reason 或 `[DONE]` 才将回复认定为完成。失败和不完整回复不会写入完成的会话记录。

## 图像分析服务

设置 `IMAGE_API_URL`，可选 `IMAGE_API_KEY`。适配器 POST JSON：

```json
{"patient":{"age":25,"sex":"女","symptoms":"主诉","history":"病史","examination":"检查"},"images":[{"modality":"fundus","mime":"image/jpeg","base64":"..."}]}
```

上游返回以下结构，其中 score 在 0 到 1 之间。服务端检查字段和范围后标记 `mode=live`：

```json
{"quality":"图像质量说明","classification":[{"label":"模型分类名称","score":0.5}],"segmentation":{"status":"completed","description":"分割结果说明"},"summary":"模型摘要"}
```

`segmentation` 可选返回 `mask_base64`，只接受纯 Base64 编码的 PNG 掩膜，解码后不超过 5 MB；不接受 data URI 或任意图片 URL。服务端校验上限为 3000 万像素，客户端预览上限为 1600 万像素，因此接入服务应返回不超过 1600 万像素的掩膜以保证可显示。缺失该字段时仅展示分割说明。

不内置医学模型权重，不训练模型，不提供未经验证的准确率声明。附件限 JPEG/PNG/WebP、10 MB、3000 万像素，每病例最多 8 张；上传时实际解码并重编码，去除 EXIF 等元数据。

## 眼观全身风险服务

设置 `RISK_API_URL` 和可选 `RISK_API_KEY`，选择一份报告后由后端传入其患者资料、图像和真实图像分析结果。POST JSON 包含 `patient`、`images`（格式同图像服务）和 `image_analysis`。演示图像分类不会作为真实分析传给风险模型。

模型需返回 `{"summary":"风险摘要","items":[{"name":"项目名称","level":"模型分层","description":"模型说明"}]}`。这些字段只用于展示服务实际返回的结果，不由本系统构造医学结论。若图像服务本身返回同结构的 `risk` 字段，且图像分析标记为 live，可直接复用，无须重复请求。真实模式且没有风险模型配置/结果时返回 503；已配置服务请求失败则返回 502。

## 短信服务

设置 `SMS_API_URL` 和可选的 `SMS_API_KEY`。后端生成六位随机验证码，POST `{"phone":"13800000000","code":"123456","expires_in":300}`。网关 HTTP 2xx 表示已接受发送；有业务错误码的具体厂商需在网关中转换为非 2xx。密钥以 `Authorization: Bearer ...` 发送。

验证码仅保存摘要，5 分钟有效，每手机号 60 秒冷却，最多错误尝试 5 次，成功后消费。配置真实短信网关时不向客户端返回验证码。没有网关的演示模式在响应中返回 `demo_code` 并明确说明未发送短信。

## 转写与实时语音

`SPEECH_API_URL` 指向兼容音频转写接口的完整路径；使用 `AI_API_KEY` Bearer 鉴权，multipart file，支持可选 `SPEECH_MODEL`，期望 `{"text":"识别结果"}`。

`QWEN_REALTIME_URL` 指向提供方完整 WebSocket URL（含模型参数），使用 `AI_API_KEY`。服务端创建音频与文本会话，配置 PCM16、server_vad 和 `QWEN_VOICE`，双向代理输入音频、打断事件、转写及音频流。设备端采集和播放由 Flutter 完成。网络中断或任意一端退出后取消代理协程并释放上游连接。未配置时返回明确的配置错误。

真实 AI、医学图像、短信和音频服务需要用户自有凭据。本仓库测试使用 HTTP 协议夹具验证适配器；未声称通过真实付费服务或真实手机麦克风验收。

## 导出和错误处理

报告可导出 UTF-8 Markdown 与可打印 HTML。HTML 对所有用户输入转义并设置内容安全策略。报告、会话、图像与病例均通过 owner_id 验证所有权，猜测其他用户资源 ID 返回 404。表单错误为 422，令牌过期为 401，频率限制为 429，未配置服务为 503，上游失败为 502。

相同病例、图像分析结果、补充信息、关注疾病及模型配置的报告重试会复用已生成报告，避免响应丢失后重复创建。修改输入后生成新的报告。个人资料 PATCH 可只传 name 或 role，不接受空对象、null 或未知字段。问诊过程中每个回复分块检查会话与令牌；客户端断连会取消生成，未完成回合不会作为完成历史保存。

数据库包含用户资料、问诊信息和账户模型配置，备份时应同时备份数据库与 uploads。仓库仅提供合成演示素材，运行数据库、上传文件和配置凭据保留在本地。
