# 清眼接口约定

API 前缀 `/api`，HTTP 使用 `Authorization: Bearer <token>`。时间为 ISO8601；资源 id 为字符串。普通返回直接为对象/数组，不包 data。失败返回 `{detail: "中文说明"}`。默认本地服务 `http://127.0.0.1:8765`，Android 模拟器使用 `http://10.0.2.2:8765`。所有列表和资源均按用户隔离。

## 账户
- GET `/health` → `{status, mode: "demo"|"live", ai_configured: bool, image_configured: bool, voice_configured: bool}`。
- 登录后携带令牌读取 `/health` 时，文本模型状态按当前账户计算。
- GET/PATCH `/settings/model`：账户独立的文本模型配置草稿与启用选择，读取不返回密钥。
- POST `/settings/model/test`：使用提交配置发送固定测试文字；不保存配置或切换来源。字段与错误约定见 `model-integration.md`。
- POST `/auth/register` `{username,password,name,phone,role}` → `{token,user}`。
- POST `/auth/login` `{username,password}` → `{token,user}`。
- POST `/auth/sms` `{phone}` → `{message,demo_code?}`；本地验证码仅在演示模式返回。
- POST `/auth/sms/login` `{phone,code}` → `{token,user}`；已注册手机号。
- GET `/auth/me` → user；PATCH `/auth/me` `{name,role}` → user。
- POST `/auth/logout` 撤销当前令牌。
- user: `{id,username,name,phone,role}`；role=`patient` 或 `doctor`。演示账号 `student` / `Demo@2026`，手机号 `13800000000`。

## 会话
- GET `/conversations` → `[{id,title,created_at}]`；POST 同地址 `{title?}` 创建。
- GET `/conversations/{id}` → `{id,title,messages:[{role,content,created_at}]}`。
- DELETE `/conversations/{id}`。
- WS `/ws/chat?token=...&conversation_id=...`；发送 `{text,image_ids:[]}`；返回 `{type:"delta",text}`、`{type:"done",mode}` 或 `{type:"error",message}`。服务持久化两端消息，接收多轮消息；断连不写入伪完成回复。

## 图像与诊疗
- POST `/uploads` multipart `file`、`modality` (`fundus`|`oct`) → `{id,name,modality,width,height}`；检查类型、大小、图片可解码。
- POST `/cases` `{patient_name,age,sex,symptoms,history,examination,image_ids:[]}` → case（含 id 与 created_at）。
- GET `/cases` → case 数组。
- GET `/cases/{id}` → case 加 `images` 元数据、`reports` 数组与 `review`。
- GET `/uploads/{id}/content` → 当前账户的 JPEG 图片字节，`Cache-Control: private, no-store`；响应不暴露磁盘路径。
- POST `/cases/{id}/analyze` `{}` → `{mode,quality,classification:[{label,score}],segmentation:{status,description,mask_base64?},summary}`，结果保存在 case.analysis。mask_base64 可选，必须为不超过 5 MB 的可解码 PNG（不接受 URL），前端展示并支持缩放。演示模式不把图片诊断成真实疾病，分类标签明确为样例。
- POST `/cases/{id}/report` `{supplement,disease}` → report。同一病例、分析、补充信息与疾病选择的重复提交复用报告。
- GET `/reports` → report 数组；GET `/reports/{id}` → report；DELETE `/reports/{id}`。
- report: `{id,case_id,title,patient_name,created_at,mode,summary,markdown,schema_version:2,supplement,disease,review}`；旧报告可能无新增字段。
- GET `/reports/{id}/export?format=markdown|html` → 文件响应；前端通过 Dio 下载字节后系统分享/保存。

## 草稿与资料检查

- POST `/drafts` 创建；GET `/drafts` 按更新时间返回列表；GET `/drafts/{id}` 读取；DELETE `/drafts/{id}` 删除。
- 草稿输入：`{patient_name,age_text,sex,symptoms,history,examination,image_ids:[],supplement,disease,step,case_id:null}`；允许空字段，年龄保留原始文字，`step` 为 0–3。
- PATCH `/drafts/{id}` 提交全量草稿字段和 `version`。版本不一致返回 409，任何字段均不覆盖；客户端可保留输入另存新草稿。
- 输出在输入字段外添加 `{id,version,created_at,updated_at,images,linked_case}`。图像/病例必须归登录账户，关联病例资料与草稿不一致则清空 `case_id`；没有可信分析时 `step` 最大为 1。
- POST `/records/review` 接收同一草稿输入，返回 `{complete_count,total_count,notice,items:[{field,label,status,message}],evidence:[{label,source,detail,mode}]}`。`status` 为 `recorded|missing|pending`。仅做资料检查与来源说明，不输出诊断准确率或风险概率。

## 风险与治疗
- POST `/risk` `{report_id?}` → `{id,mode,created_at,summary,items:[{name,level,description}]}`；GET `/risk` 历史。
- POST `/treatments` `{question}` → `{id,question,answer,mode,created_at}`；GET `/treatments` 历史。

## 语音
- WS `/ws/voice?token=...`：兼容 Qwen Realtime 的 input_audio_buffer.append、response.cancel、session.update 以及音频/转写输出事件。服务端代理已配置的 QWEN_REALTIME_URL 与 AI_API_KEY，客户端不保存服务密钥。没有配置则发送 `{type:"error",error:{message:"请配置实时语音服务"}}` 并关闭。提供独立演示文字交互不伪装成真实语音识别。
- POST `/speech/transcribe` multipart file → `{text}`，转发配置的 SPEECH_API_URL；未配置返回 503。

## 前端共享约定
`lib/core/api.dart`: `Api extends ChangeNotifier`，字段 `String baseUrl, String? token, Map<String,dynamic>? user, Map<String,dynamic> health`；方法 `Future<void> initialize()`, `get(String path)`, `post(String path,[Map<String,dynamic>? data])`, `patch(String path,Map<String,dynamic> data)`, `delete(String path)`, `upload(XFile file,String modality)`, `exportReport(String id,String format)`, `Uri wsUri(String path,[Map<String,String>? query])`, `refreshHealth()`, `login(username,password)`, `register(Map data)`, `loginSms(phone,code)`, `logout()`, `configure(String url)`；get/post/patch/delete 返回 dynamic，错误抛 ApiException(message)。path 不带 /api 前缀，如 `/reports`。

页面构造均接收必填 `Api api`。业务页面：`ChatPage`、`DiagnosisPage`、`ReportsPage`、`ResourcesPage`；位置 `lib/features/{chat,diagnosis,reports,resources}_page.dart`。Shell 将页面放进 Expanded，不再嵌套 Scaffold；页面可自带滚动。语音独立 `VoicePage(api: api)`，路由整页 Scaffold。公共 UI `lib/widgets/ui.dart` 由业务页面作者编写。

`Api.imageContent(id)` 读取鉴权图片字节；`ApiException.statusCode` 保留服务端状态码供草稿 409 冲突处理。`RecordsPage(api: api)` 自带 Scaffold，选择后返回 `{kind: 'draft'|'case', record: {...}}`；`DiagnosisPage(initialRecord: ..., protectRoute: true)` 用于工作台打开的编辑路由，保护未保存修改。内嵌诊疗页随底部页签保留状态。
