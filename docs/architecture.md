# 清眼系统架构与数据设计

清眼由 Flutter 客户端和 FastAPI 后端组成，使用 SQLite 保存账户、病例、历史会话、图像元数据、草稿与报告。客户端通过 Dio 发起 HTTP 请求，通过 WebSocket 接收流式问诊与音频事件。文本、图像、短信及语音服务均通过显式配置的适配器连接，默认演示模式可在本地运行。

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
| reports | id、owner_id、case_id、data、created_at | 从病例生成不可变报告快照，含 Markdown 与演示/真实标记 |
| risk | id、owner_id、data、created_at | 关联报告与风险服务返回值的历史快照 |
| treatments | id、owner_id、data、created_at | 查询问题、回答、模式与时间 |
| model_configs | owner_id、data | 一账户一份文本模型配置；含来源、地址、模型和密钥，读取接口仅回传是否存在密钥 |

```mermaid
erDiagram
    users ||--o{ sessions : holds
    users ||--o{ conversations : owns
    conversations ||--o{ messages : contains
    users ||--o{ uploads : owns
    users ||--o{ cases : owns
    users ||--o{ drafts : owns
    cases ||--o{ reports : produces
    users ||--o{ reports : owns
    users ||--o{ risk : owns
    users ||--o{ treatments : owns
    users ||--o| model_configs : configures
```

SQLite 开启外键和 WAL。病例及报告的多字段内容存为 JSON，便于扩展记录结构；用户、会话与资源所有权保持关系字段，便于访问控制。图像 id 位于病例 JSON 中，通过业务层逐一检查所有者；风险记录的 report_id 是历史关联信息，不设删除级联，以保留生成时快照。

## 主要流程

注册时对密码执行带随机盐的 PBKDF2-HMAC-SHA256。登录生成随机令牌，数据库仅保存令牌摘要，客户端在后续 HTTP 请求携带 Bearer。WebSocket 在握手后及每次消息处理时验证令牌。医生与患者身份影响界面入口，均只能读取自己的病例与报告。

图像上传先检查 MIME、大小、像素限制并实际解码，随后重新编码为 JPEG 并去除 EXIF。病例创建时确认关联图像归当前用户所有。图像分析完成后写回病例；若病例已关联图片但尚未分析，报告接口拒绝提前生成。报告保存患者资料、图像摘要、补充信息和关注疾病的快照，导出由本地后端生成 Markdown 或 HTML 字节。

草稿允许姓名、年龄等尚未完整填写，但图像与病例关联必须归当前账户。保存用 `id + owner_id + version` 原子更新，旧版本返回 409；前端保留输入并可另存新草稿。恢复前先读取完整详情和所有图片，任一失败则保留原表单。患者资料或图像改变后清除旧分析关联；服务端也复核关联病例是否匹配，未分析草稿不能恢复到分析以后的步骤。

`server/records.py` 根据字段是否存在、年龄是否合规及分析来源生成资料检查；未知性别、缺项和演示分析均明确标识。报告以 `schema_version=2` 固化补充问诊、关注方向和检查结果，后续编辑草稿不会改写既有报告。来源为表单、上传、图像服务和文字摘要模式，未实现逐条陈述到问诊会话 ID 的证据链。

问诊每轮按会话串行处理，携带历史消息调用配置的 AI 服务。SSE 内容转换为 WebSocket delta 事件，完整结束后才保存用户消息和助手回复。服务报错或流中断时不会保存伪造的完成回复。演示模式以固定追问模板验证交互和存储，结果直接标识其性质。

真实风险结果来自专用 `RISK_API_URL` 或真实图像分析返回的 risk 字段；不会通过通用文本模型编造疾病风险概率。真实短信通过自有 HTTP 网关发送，验证码成功后消费。语音代理在一侧断开后取消另一侧协程并关闭上游连接。

## 服务边界

| 模块 | 本地职责 | 外部依赖 |
|---|---|---|
| 账户与记录 | 鉴权、所有权检查、草稿版本、持久化 | 无 |
| 图片附件 | 解码、尺寸校验、重编码、鉴权读取 | 医学分析需要图像服务 |
| 文字问诊 | 会话编排、流式转发、完整回合保存 | 启用真实回答后需要文本模型 |
| 报告 | 资料快照、来源标记、HTML/Markdown 导出 | 真实文字摘要需要文本模型 |
| 语音 | 客户端采集播放与后端代理 | 转写及实时音频模型 |
| 风险结果 | 结果验证、展示与历史保存 | 专用风险服务或真实图像分析结果 |

演示模式使用固定内容验证界面、通信和数据保存。服务端将演示与真实来源写入记录，前端据此标记；服务调用失败时单独返回错误。客户端导出在 Web 上下载文件，在 Android 上打开系统分享面板。

## 当前工程边界

当前版本提供应用流程和外部服务接入，不包含模型训练、医院多租户、医生资质认证或处方审核。账户角色用于选择界面入口，资料检查也不验证医学真实性。实际模型效果、短信到达率与音频体验需结合自己的服务和设备验证；自动测试不等于临床验证。

接口字段见 [接口约定](api-contract.md)，提供方配置见 [后端说明](../server/README.md)。
