# 清眼 · Qingyan Eye Care

清眼是一个基于 Flutter、FastAPI 和 SQLite 的眼健康咨询与辅助诊疗应用，支持 Android 和 Web。它把多轮问诊、患者资料、图像附件、可恢复草稿和报告归档放在同一条流程中，并提供自有模型服务的配置入口。

默认演示模式可以在本地独立运行。账户、附件和业务记录真实保存；演示回答、分类分数与风险条目是流程样例，不是医学诊断结果。

## 快速开始

以下脚本适用于 Windows PowerShell。需要 Python 3.12+、Flutter，以及可用的网络连接；Android 开发另需 Android SDK 和兼容 JDK。Flutter 所带 Dart 版本需满足 `app/pubspec.yaml` 中的约束。

```powershell
git clone https://github.com/zhyzx35607/qingyan-eye-care.git
cd qingyan-eye-care
powershell -ExecutionPolicy Bypass -File scripts/setup.ps1
powershell -ExecutionPolicy Bypass -File scripts/start.ps1
```

也可用 Docker Compose 在单个端口运行 Flutter Web 与 FastAPI：

```powershell
docker compose up --build
```

打开 `http://127.0.0.1:8765`。SQLite 数据库与上传文件保存在 Compose 命名卷中。默认演示数据定时重置关闭；如需仅定期重置固定演示账户 `student` 的样例资料，可在运行环境设置 `DEMO_RESET_INTERVAL_SECONDS`（秒）。生产或实时模式请保持该值为 `0`。其他注册账户不受演示重置影响。

打开 `http://127.0.0.1:5180`，使用演示账号 `student`、密码 `Demo@2026` 登录。演示手机号为 `13800000000`，本地验证码显示在页面，不发送真实短信。首次启动会创建合成示例记录；也可以注册独立账户体验数据隔离。

后续可双击根目录的 **启动清眼.cmd** 和 **停止清眼.cmd**。源码仓库不包含 `.env`、数据库、上传文件、虚拟环境或构建产物；这些文件在本地配置或生成。

## 功能

- 账户注册、密码与验证码登录、登录状态保存、角色入口和账户数据隔离。
- 智能问诊与深度思考（DeepThought）：流式多轮问诊、`<thinking>` / `<think>` 流式解析折叠与耗时展示、动态引导式追问 Chips（点击锁定合并发送）、HPO 眼科表型标签与图像附件。
- 受控 Agent 资料助手：可见任务计划、6 种受控工具（含 HPO 表型提取、BM25 循证文献检索）、十段式眼科专科病历草稿（兼容旧六段）、前后矛盾质控提示、医生逐条人工确认后归档。
- 本地眼科知识目录：139 项双语 HPO 表型映射、36 张合成眼病/红旗教育卡；表型标签可回看 HPO 来源和录入核对提示。
- 十段式病历质控：32 条确定性矛盾与缺项规则，包含精确字段定位、Blocker/Warning/Info 等级和人工修订建议；200 份合成记录用于离线回归。
- 多角色问诊语音总结：支持医生 / 患者 / 家属第三角色补充与异议识别、医学关键词高亮、讨论要点/初步结论/待办事项生成，并支持一键转入十段式病历草稿或受控 Agent 助手。
- 患者资料、眼底/OCT 图像上传、分析结果展示、补充问诊和报告生成。
- 部分资料草稿保存、附件与进度恢复、版本冲突保护，以及患者档案搜索和继续编辑。
- 草稿版本快照与前后版本字段对比；病例归档报告快照可逐版比较。工作台和病例详情展示从明确标注检查数值提取的眼压/视力时间线。
- 资料完整性检查、缺项定位、临床矛盾提示和来源说明；报告保存生成时的检查快照。
- 图像格式与尺寸校验、分类结果和可选 PNG 病灶掩膜预览。
- 报告搜索、详情、删除、Markdown、打印优化 HTML 与 PDF 导出。
- 风险结果与健康资料查询历史。
- 文本模型配置草稿、连接测试、按账户启用或切回演示。
- 实时语音的采集、WebSocket 传输、播放、静音、打断和挂断适配代码。

## 演示与外部服务

默认 `APP_MODE=demo`，无需外部模型即可体验主要业务流程。图片会实际解码、校验并保存，但演示分类与风险项目不根据图片推断疾病。资料检查只说明记录是否完整和来自何处，不评价诊断准确率。

个人设置中的 **模型服务接入** 支持保存自建文本模型的地址、模型名称和可选密钥。服务准备好后可测试连接并启用；操作见 [模型接入说明](docs/model-integration.md)。图像分析、风险、短信、转写和实时语音通过 `server/.env` 配置，参考 [环境变量示例](server/.env.example) 与 [后端接入说明](server/README.md)。

仓库不包含医学模型权重、训练数据或服务凭据。语音和真实模型能力需要相应提供方及设备验证；当前协议测试与演示流程不代表临床效果或真实服务质量验证。配置的外部服务失败时会返回错误，不会静默替换成演示成功结果。

## Android 与 Web

Android 模拟器连接 `http://10.0.2.2:8765`。真机与电脑位于同一局域网时，先停止已有服务，再运行 `powershell -File scripts/start.ps1 -Lan`，并在应用登录页的“连接设置”中填写电脑局域网地址与端口 8765。

```powershell
cd app
flutter build apk --debug
flutter run -d emulator-5554
```

调试 APK 输出到 `app/build/app/outputs/flutter-apk/app-debug.apk`；发布签名需自行配置。后端需单独保持运行。修改 Web 前端后，在 `app` 下执行 `flutter build web --release --no-wasm-dry-run` 并刷新浏览器。

## 项目结构

```text
app/lib/
  core/              API、会话与数据模型
  features/          登录、工作台、问诊、诊疗、档案和语音页面
  services/          音频、WebSocket 和报告导出
  widgets/           公共组件与资料检查展示
server/
  main.py            HTTP/WebSocket 路由、鉴权和业务流程
  emr_qc.py          十段式病历字段定位与一致性规则
  ophthalmology/     HPO 目录、知识卡与检查时间线
  benchmarks/        200 份合成病历及离线质控评测
  database.py        SQLite 持久化与初始化
  services.py        外部服务适配器
  model_config.py    账户模型配置与连接测试
  records.py         草稿版本、完整性与来源检查
  schema.sql         数据库结构
  tests/             API 与协议测试
app/test/            Flutter 组件与音频格式测试
app/integration_test/ Android 本地后端流程测试
scripts/             安装、启动、停止和验证脚本
demo/                合成上传图片与报告示例
docs/                架构、接口、操作和接入说明
```

运行后访问 `http://127.0.0.1:8765/docs` 查看交互式 API 文档。

## 验证与开发

```powershell
# 后端测试、Flutter 静态分析与组件测试
powershell -ExecutionPolicy Bypass -File scripts/verify.ps1

# 先启动演示后端与 Android 模拟器，再运行设备流程测试
powershell -ExecutionPolicy Bypass -File scripts/verify-android.ps1 -NativeShare
```

项目通过 GitHub Actions 并行检查后端与 Flutter。完整本地验收命令为 `powershell -ExecutionPolicy Bypass -File scripts/verify.ps1`；另执行 Web 发布构建、200 例基准和脱敏扫描。测试使用虚构账户、合成图像及协议夹具，不能证明真实临床效果。详情见 [测试说明](docs/testing.md) 与 [200 例合成质控报告](docs/emr-qc-benchmark-200.md)。

Android 集成测试会构建测试入口 APK。测试结束后，重新运行 `flutter build apk --debug` 并安装普通入口版本。应用依赖锁定在 `app/pubspec.lock`，Python 版本锁定在 `server/requirements-lock.txt`。Windows 跨盘构建已禁用 Kotlin 增量缓存，避免 Pub 缓存与工程路径根不同导致编译失败。

进一步阅读：[系统架构](docs/architecture.md) · [接口约定](docs/api-contract.md) · [演示步骤](docs/demo-guide.md) · [文本模型接入](docs/model-integration.md) · [语音接入](docs/voice-integration.md)。

## 许可证

本项目使用 [MIT License](LICENSE)。
