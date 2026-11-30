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
- WS `/ws/chat?token=...&conversation_id=...`；发送 `{text,image_ids:[],thinking_enabled?:bool,guided_followups?:bool}`；开启深度思考时流式返回 `<thinking>...</thinking>` + 正文 delta，结束帧返回 `{type:"done",mode,follow_up_suggestions?:string[],phenotypes?:[{hpo_id,label,matched_term,category}]}` 或 `{type:"error",message}`。服务持久化两端消息，接收多轮消息；断连不写入伪完成回复。

## 图像与诊疗
- POST `/uploads` multipart `file`、`modality` (`fundus`|`oct`) → `{id,name,modality,width,height}`；检查类型、大小、图片可解码。
- POST `/cases` `{patient_name,age,sex,symptoms,history,examination,image_ids:[]}` → case（含 id 与 created_at）。
- GET `/cases` → case 数组。
- GET `/cases/{id}` → case 加 `images` 元数据、`reports` 数组、`review` 和同一账户下该患者的 `timeline`。
- GET `/cases/{id}/history` → 按报告归档时间返回病例快照版本与相邻版本字段差异；旧报告没有快照时标记 `snapshot_available:false`。
- GET `/timeline?patient_name=...&limit=5` → 当前账户病例按患者分组的就诊序列；每次就诊只解析检查字段中明确标注的左右眼视力/眼压数值，最多返回 12 次，不对缺失值插值。
- GET `/uploads/{id}/content` → 当前账户的 JPEG 图片字节，`Cache-Control: private, no-store`；响应不暴露磁盘路径。
- POST `/cases/{id}/analyze` `{}` → `{mode,quality,classification:[{label,score}],segmentation:{status,description,mask_base64?},summary}`，结果保存在 case.analysis。mask_base64 可选，必须为不超过 5 MB 的可解码 PNG（不接受 URL），前端展示并支持缩放。演示模式不把图片诊断成真实疾病，分类标签明确为样例。
- POST `/cases/{id}/report` `{supplement,disease}` → report。同一病例、分析、补充信息与疾病选择的重复提交复用报告。
- GET `/reports` → report 数组；GET `/reports/{id}` → report；DELETE `/reports/{id}`。
- report: `{id,case_id,title,patient_name,created_at,mode,summary,markdown,schema_version:2,supplement,disease,review}`；旧报告可能无新增字段。
- GET `/reports/{id}/export?format=markdown|html|pdf` → 当前账户报告文件；HTML 含打印样式，PDF 使用内置简体中文字体。

## 草稿与资料检查

- POST `/drafts` 创建；GET `/drafts` 按更新时间返回列表；GET `/drafts/{id}` 读取；DELETE `/drafts/{id}` 删除。
- 草稿输入：`{patient_name,age_text,sex,symptoms,history,examination,image_ids:[],supplement,disease,step,case_id:null}`；允许空字段，年龄保留原始文字，`step` 为 0–3。
- PATCH `/drafts/{id}` 提交全量草稿字段和 `version`。版本不一致返回 409，任何字段均不覆盖；客户端可保留输入另存新草稿。
- GET `/drafts/{id}/history` → 按版本返回草稿快照及与上一版逐字段差异；版本快照和草稿更新在同一 SQLite 事务内保存。
- 输出在输入字段外添加 `{id,version,created_at,updated_at,images,linked_case}`。图像/病例必须归登录账户，关联病例资料与草稿不一致则清空 `case_id`；没有可信分析时 `step` 最大为 1。
- POST `/records/review` 接收同一草稿输入，返回 `{complete_count,total_count,notice,items:[{field,label,status,message}],conflicts:[{id,section,field,fields,locations,severity,title,detail,suggestion,confirmed}],evidence:[{label,source,detail,mode}]}`。严重度为 `Blocker|Warning|Info`，`locations` 对应十段式病历字段；全部提示需人工核实。

## 风险与治疗
- POST `/risk` `{report_id?}` → `{id,mode,created_at,summary,items:[{name,level,description}]}`；GET `/risk` 历史。
- POST `/treatments` `{question}` → `{id,question,answer,mode,created_at}`；GET `/treatments` 历史。

## 语音与多角色问诊总结
- WS `/ws/voice?token=...`：兼容 Qwen Realtime 的 input_audio_buffer.append、response.cancel、session.update 以及音频/转写输出事件。服务端代理已配置的 QWEN_REALTIME_URL 与 AI_API_KEY，客户端不保存服务密钥。没有配置则发送 `{type:"error",error:{message:"请配置实时语音服务"}}` 并关闭。提供独立演示文字交互不伪装成真实语音识别。
- POST `/speech/transcribe` multipart file → `{text}`，转发配置的 SPEECH_API_URL；未配置返回 503。
- POST `/consultations/summarize` `{title?,patient:{patient_name,age_text,sex,chief_complaint},segments:[{speaker,role?,text,begin_ms,end_ms}],transcript_text?}` → 生成并保存多角色（医生/患者/家属第三角色）问诊总结，含 `role_summary`（含 `has_third_party`/`dissent_count`）、`keywords`、`phenotypes`、`discussion`、`conclusions`、`to_do_items` 与 `suggested_draft`（可直接转入十段式草稿或 Agent）。
- GET `/consultations`、GET `/consultations/{id}`、DELETE `/consultations/{id}`：按账户隔离读取与删除语音总结记录。

## 表型提取、循证检索与受控 Agent
- POST `/phenotypes/extract` `{text}` → `{phenotypes:[{hpo_id,label,english_name,category,matched_term,check_points,source,source_url}],keywords}`；目录包含 139 项双语眼科 HPO 映射。
- GET `/ophthalmology/knowledge` → `{phenotypes,disease_cards,notice}`；提供 HPO 来源和 36 张合成教育知识卡，不提供个体诊断。
- 离线基准：`python -m server.benchmarks.run_qc_eval` 评估 200 份合成病历及 32 条规则，报告写入 `docs/emr-qc-benchmark-200.md`。指标只表示合成规则回归集表现。
- POST `/references/search` `{query,limit?}` → `{query,phenotypes,items:[{id,title,study_type,evidence_grade,year,journal,source,score,detail,url?}],summary}`（基于本地精选指南库的 BM25 + 关键词融合检索，不编造 DOI）。
- `/api/agent/runs` 系列接口支持创建、推进（6 个受控工具：`check_record`、`extract_phenotypes`、`analyze_images`、`search_reference`、`compose_record`、`quality_check`）、补充输入、编辑十段式草稿、取消、重试及人工确认归档（`confirm` 校验 `draft_hash` 与 `confirmed_conflicts`）。

## 前端共享约定
`lib/core/api.dart`: `Api extends ChangeNotifier`，字段 `String baseUrl, String? token, Map<String,dynamic>? user, Map<String,dynamic> health`；方法 `Future<void> initialize()`, `get(String path)`, `post(String path,[Map<String,dynamic>? data])`, `patch(String path,Map<String,dynamic> data)`, `delete(String path)`, `upload(XFile file,String modality)`, `exportReport(String id,String format)`, `Uri wsUri(String path,[Map<String,String>? query])`, `refreshHealth()`, `login(username,password)`, `register(Map data)`, `loginSms(phone,code)`, `logout()`, `configure(String url)`；get/post/patch/delete 返回 dynamic，错误抛 ApiException(message)。path 不带 /api 前缀，如 `/reports`。

页面构造均接收必填 `Api api`。业务页面：`ChatPage`、`DiagnosisPage`、`ReportsPage`、`ResourcesPage`；位置 `lib/features/{chat,diagnosis,reports,resources}_page.dart`。Shell 将页面放进 Expanded，不再嵌套 Scaffold；页面可自带滚动。语音独立 `VoicePage(api: api)`，路由整页 Scaffold。公共 UI `lib/widgets/ui.dart` 由业务页面作者编写。

`Api.imageContent(id)` 读取鉴权图片字节；`ApiException.statusCode` 保留服务端状态码供草稿 409 冲突处理。`RecordsPage(api: api)` 自带 Scaffold，选择后返回 `{kind: 'draft'|'case', record: {...}}`；`DiagnosisPage(initialRecord: ..., protectRoute: true)` 用于工作台打开的编辑路由，保护未保存修改。内嵌诊疗页随底部页签保留状态。
