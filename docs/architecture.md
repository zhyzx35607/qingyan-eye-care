# 清眼系统架构与数据设计

清眼是一个面向眼科健康咨询与辅助诊疗的独立前后端工程。移动端基于 Flutter、Dio 与 WebSocket 构建，服务端采用 FastAPI 和 SQLite（16 张表，开启外键与 WAL），使注册、病例、历史会话、图像附件、十段式病历草稿、多角色问诊总结、受控 Agent 运行与报告归档能够在本地独立运行和保存。AI、图像、短信及语音均由显式配置的适配器连接。

## 分层与调用关系

```mermaid
flowchart LR
    U[Flutter 页面与表单] --> A[Dio 接口与会话状态]
    U --> C[问诊 WebSocket]
    U --> V[语音采集与播放]
    A --> F[FastAPI 身份验证与业务接口]
    C --> F
    V --> W[实时语音 WebSocket 代理]
    F --> D[(SQLite)]
    F --> I[本地图片附件]
    F --> P[提供方适配器]
    P --> L[文本与视觉模型]
    P --> M[眼科图像及全身风险服务]
    P --> S[短信与转写网关]
    W --> R[实时语音服务]
```

`app/lib/core/api.dart` 负责服务地址、令牌持久化、Dio 请求、上传和报告导出。`app/lib/features` 组织问诊、辅助诊疗、报告及健康洞察页面。语音服务单独处理录音、播放、音频帧、静音与销毁生命周期。模型设置页输入的密钥提交后在客户端清空，由后端保存与使用，不回显或写入客户端偏好设置。

`server/main.py` 定义输入模型、鉴权依赖和接口流程。`server/database.py` 提供事务、数据库结构、密码散列和初始演示数据。`server/services.py` 实现文本流、图像、风险及短信等外部接口；环境参数来自 `.env`。实际表结构可直接查看 `server/schema.sql`。

`server/agent.py` 在上述业务层之上组织有限工具调用；`agent_provider.py` 负责模型选择工具与结构化草稿协议；`agent_knowledge.json` 是人工整理的有限参考资料卡。Agent不直接执行模型生成的代码、URL或SQL。前端工作台展示任务计划、执行事件、补充问题和待审核草稿。

## 数据库

| 表 | 关键字段 | 关系与用途 |
|---|---|---|
| users | id、username、password_hash、name、phone、role、created_at | 用户名和手机号唯一；角色为 patient 或 doctor |
| sessions | token_hash、user_id、expires_at | 多会话登录；保存令牌摘要；到期或注销后失效 |
| sms_codes | phone、code_hash、expires_at、issued_at、attempts | 一次性验证码、冷却时间及错误次数 |
| conversations | id、owner_id、title、created_at | 用户的历史会话 |
| messages | id、conversation_id、role、content、image_ids、mode、created_at | 按自增 id 排序；记录生成模式；删除会话时级联删除 |
| uploads | id、owner_id、name、modality、width、height、path、mime、created_at | 附件由随机 id 命名，数据库记录元数据与所有者 |
| cases | id、owner_id、data、created_at | data JSON 保存患者资料、关联图像 id 和分析结果 |
| drafts | id、owner_id、data、version、created_at、updated_at | 不完整表单、图像 id、补充问诊、进度；version 原子比较防止覆盖新修改 |
| draft_history | draft_id、version、created_at、data | 草稿每次成功保存的不可变快照；删除草稿时级联清理 |
| reports | id、owner_id、case_id、data、created_at | 从病例生成不可变报告快照，含 Markdown 与演示/真实标记 |
| risk | id、owner_id、data、created_at | 关联报告与风险服务返回值的历史快照 |
| treatments | id、owner_id、data、created_at | 查询问题、回答、模式与时间 |
| model_configs | owner_id、data | 一账户一份文本模型配置；含来源、地址、模型和密钥，读取接口仅回传是否存在密钥 |
| agent_runs | id、owner_id、status、version、data、created_at、updated_at | 输入快照、计划、十段式草稿、提供方配置摘要与任务状态 |
| agent_events | run_id、seq、data | 每个任务按seq保存开始、完成、失败、补充、取消和确认事件；删除任务时级联 |
| consultations | id、owner_id、data、created_at、updated_at | 多角色（医生/患者/家属）问诊转写分段、异议标记、医学关键词、总结与转病历草稿 |

现有数据库共16张表，旧库通过 `CREATE TABLE IF NOT EXISTS` 增加表结构，不覆盖原病例或报告；已有草稿会迁移当前版本作为首个快照。

```mermaid
erDiagram
    users ||--o{ sessions : holds
    users ||--o{ conversations : owns
    conversations ||--o{ messages : contains
    users ||--o{ uploads : owns
    users ||--o{ cases : owns
    users ||--o{ drafts : owns
    drafts ||--o{ draft_history : snapshots
    cases ||--o{ reports : produces
    users ||--o{ reports : owns
    users ||--o{ risk : owns
    users ||--o{ treatments : owns
    users ||--o| model_configs : configures
    users ||--o{ agent_runs : owns
    agent_runs ||--o{ agent_events : records
```

SQLite 开启外键和 WAL。病例及报告的多字段内容存为 JSON，降低版本迭代中的数据迁移成本；用户、会话与资源所有权保持关系字段，便于访问控制。图像 id 位于病例 JSON 中，通过业务层逐一检查所有者；风险记录的 report_id 是历史关联信息，不设删除级联，以保留生成时快照。

## 主要流程

注册时对密码执行带随机盐的 PBKDF2-HMAC-SHA256。登录生成随机令牌，数据库仅保存令牌摘要，客户端在后续 HTTP 请求携带 Bearer。WebSocket 在握手后及每次消息处理时验证令牌。医生与患者身份影响界面入口，均只能读取自己的病例与报告。

图像上传先检查 MIME、大小、像素限制并实际解码，随后重新编码为 JPEG 并去除 EXIF。病例创建时确认关联图像归当前用户所有。图像分析完成后写回病例；若病例已关联图片但尚未分析，报告接口拒绝提前生成。报告保存患者资料、图像摘要、补充信息和关注疾病的快照，并提供 Markdown、打印优化 HTML 和中文 PDF 导出。

草稿允许姓名、年龄等尚未完整填写，但图像与病例关联必须归当前账户。保存用 `id + owner_id + version` 原子更新，旧版本返回 409；前端保留输入并可另存新草稿。恢复前先读取完整详情和所有图片，任一失败则保留原表单。患者资料或图像改变后清除旧分析关联；服务端也复核关联病例是否匹配，未分析草稿不能恢复到分析以后的步骤。

`server/records.py` 根据字段是否存在、年龄是否合规及分析来源生成资料检查；未知性别、缺项和演示分析均明确标识。`server/emr_qc.py` 执行 32 条确定性病历矛盾与缺项检查，返回字段路径、Blocker/Warning/Info 严重度和人工修订建议。草稿更新与版本快照在同一 SQLite 事务中保存。报告以 `schema_version=2` 固化补充问诊、关注方向和检查结果，后续编辑草稿不会改写既有报告。来源为表单、上传、图像服务和文字摘要模式，未实现逐条陈述到问诊会话 ID 的证据链。

`server/ophthalmology/` 保存 139 项双语 HPO 映射、36 张合成教育知识卡，并从明确标注的检查文本提取视力/眼压用于纵向时间线。缺项不插值，数值不用于疾病推断。`server/benchmarks/` 的 200 例合成病历用于离线规则回归，结果不代表临床准确率。

问诊每轮按会话串行处理，携带历史消息调用配置的 AI 服务。SSE 内容转换为 WebSocket delta 事件，完整结束后才保存用户消息和助手回复。服务报错或流中断时不会保存伪造的完成回复。演示模式以固定追问模板验证交互和存储，结果直接标识其性质。

真实风险结果来自专用 `RISK_API_URL` 或真实图像分析返回的 risk 字段；不会通过通用文本模型编造疾病风险概率。真实短信通过自有 HTTP 网关发送，验证码成功后消费。语音代理在一侧断开后取消另一侧协程并关闭上游连接。

## Agent 资料助手与新增模块

用户提交目标和不完整资料快照后，任务进入 ready。每次 advance 只执行一个白名单工具（共 6 个受控工具）：`check_record` 检查姓名、年龄和主诉；`extract_phenotypes` 本地确定性提取眼科标准 HPO 表型编码；`analyze_images` 按需使用已有图像服务；`search_reference` 在本地精选临床指南/资料卡中执行 BM25 + 关键词融合检索并标注证据等级；`compose_record` 生成十段式眼科专科病历草稿（兼容旧六段）；`quality_check` 列出缺项、临床前后矛盾提示（眼别不一致、过敏与医嘱冲突、年龄与婚育史矛盾等）及核对建议。

草稿质控完成后为 `waiting_review`，医师可编辑十段内容并逐条勾选确认矛盾项（`confirmed_conflicts`）。存在未确认矛盾时 `confirm` 返回 409 拒绝归档；全部确认后在一个 SQLite 事务中保存病例、`schema_version=3` 报告、完成状态及事件。

此外，智能问诊（`/api/ws/chat`）支持 `thinking_enabled` 开关与 `<thinking>` 推理链流式解析折叠展示、`follow_up_suggestions`（1–3 条动态追问 chips）；多角色问诊语音总结（`/api/consultations/summarize`）支持医生、患者、家属第三角色补充与异议识别、医学关键词高亮及一键转入十段式病历草稿或受控 Agent 任务。

默认规则策略明确标为 `planner_mode=demo`。模型配置有效时，策略为model，每次用 `tools` 要求模型返回一个function调用，服务端校验工具名、依赖和参数后执行。模型生成草稿采用独立JSON请求，六个字段及长度均受限制。模式区分demo、live、mixed；真实文字整理并用演示图像时标为mixed，不能把演示分类当作真实依据。

## 容器交付与演示重置

Docker 多阶段构建先生成 Flutter Web，再由同一个 FastAPI 进程托管静态资源与 `/api`。容器只暴露一个 HTTP 端口，SQLite 和上传目录挂载到命名卷。Web 客户端默认请求当前站点 origin，因此单容器部署无需将 API 地址编译进前端。`DEMO_RESET_INTERVAL_SECONDS` 默认关闭；在 demo 模式开启后，后台任务仅清理固定演示账户的数据并重新生成合成样例，不触碰其他账户。

检查缺项后状态为waiting_input，补充接口替换快照并重新检查；与新资料不匹配的旧病例关联和分析失效。草稿质控完成后为waiting_review，用户可编辑六段文本。confirm核对版本及草稿哈希，在一个SQLite事务中保存病例、schema_version=3报告、完成状态及事件。报告保留用户确认的内容和来源，不在确认后再次调用模型。重复相同确认不生成第二份报告。

```mermaid
stateDiagram-v2
    [*] --> ready
    ready --> running: advance一个工具
    running --> ready: 工具完成
    running --> waiting_input: 必填资料缺失
    waiting_input --> ready: 补充并重新检查
    running --> waiting_review: 草稿与质控完成
    waiting_review --> waiting_review: 人工修改
    waiting_review --> completed: 确认当前哈希
    running --> failed: 工具失败或重启
    failed --> ready: 有限重试
    ready --> cancelled: 取消
    running --> cancelled: 取消并丢弃迟到结果
```

任务更新以version作事务比较，并发advance被拒绝。实际调用前写入tool_started，结束后再写tool_completed或tool_failed；结果提交前复核运行状态与版本，已取消任务的迟到结果不写回。事件按seq持久化，支持刷新或重启后回看。单任务最多推进24次、失败重试3次。提供方配置只保存摘要指纹，推进前后校验；配置改变时要求新建任务。

当前运行边界为单进程、单worker。应用启动时将遗留running恢复为failed，允许人工重试，因此不能多worker并行启动。关闭页面会停止后续推进；已经发出的一个请求仍可能完成。取消保证结果不写入，不能撤回上游已经接受的计算。没有分布式队列、自动后台推进或向量检索。

## 当前工程边界

此版本没有模型训练、医院多租户、医生资质认证、处方审核、监管部署或真实患者数据管理系统。它专注于跨平台眼科咨询、结构化病历草稿管理与外部智能服务调用边界。实际模型效果、短信到达率与设备音频体验必须通过用户自有服务和真实设备验证；模拟测试结果不等于临床效果或真实服务验收。

Agent 协议与业务测试使用合成输入和模拟提供方。它是受控单 Agent 工程实现，质量规则、临床矛盾检查和来源展示仅辅助人工核对，不能替代执业医师判断。
