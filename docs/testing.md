# 测试与构建

## 2026-11-30 本轮验收

| 检查 | 结果 |
|---|---|
| `ruff check server` | **通过，0 errors** |
| `.venv\Scripts\python.exe -m pytest -q` | **331 项通过** |
| `python -m server.benchmarks.run_qc_eval` | **200 项合成记录；32 条规则；Precision / Recall / F1 均为 100%** |
| `flutter analyze --no-pub` | **No issues found** |
| `flutter test --no-pub` | **71 项通过** |
| `flutter build web --release --no-wasm-dry-run` | **成功生成 `app/build/web`** |
| `python <goal-cards-root>\scripts\desensitize_check.py <repository-path>` | **扫描 133 个文件；0 个禁止项与敏感命中** |
| `docker compose config --quiet` | **通过** |

病历基准全部为纯合成样例；这些指标表示规则回归表现，不代表真实病历的临床准确率。Docker Compose 配置已验证；是否能构建本地镜像取决于 Docker Engine 是否运行。

运行以上本地验证：

```powershell
powershell -ExecutionPolicy Bypass -File scripts/verify.ps1
```

## 2026-11-27 公开版基线

2026-11-27，公开版本在 Windows、Flutter、Dart、Python 3.12 环境执行全量验证：

| 检查 | 结果 |
|---|---|
| `python -m pytest -q` | **111 项通过**（含 Agent、十段式病历矛盾质控、HPO 表型、BM25 循证检索、多角色语音总结与 DeepThought 测试） |
| `flutter analyze --no-pub` | No issues found |
| `flutter test --no-pub` | **49 项通过** |
| `flutter build web --release --no-wasm-dry-run` | 成功生成 `app/build/web` |

---

### 2026-11-05 历史基线

2026-11-05，公开版本在 Windows、Flutter 3.47.5、Dart 3.13.4、Python 3.12 环境执行以下检查：

| 检查 | 结果 |
|---|---|
| `python -m pytest -q` | 75 项通过 |
| `flutter analyze --no-pub` | No issues found |
| `flutter test --no-pub` | 32 项通过 |
| `flutter build web --release --no-wasm-dry-run --no-pub` | 成功生成 `app/build/web` |

后端测试使用临时数据库、合成图像和模拟提供方，覆盖鉴权、账户隔离、草稿恢复/版本冲突、上传验证、报告快照与导出、模型配置、流式问诊生命周期。Flutter 测试覆盖窄屏页面、输入校验、恢复失败保留、离开保护、病例和报告交互。

## 重现

先按根目录 README 安装依赖，然后在仓库根目录执行：

```powershell
powershell -ExecutionPolicy Bypass -File scripts/verify.ps1
```

也可以在虚拟环境中运行 `python -m pytest -q`，在 `app` 下运行 `flutter analyze` 和 `flutter test`。Web 构建命令为 `flutter build web --release --no-wasm-dry-run`，Android 构建命令为 `flutter build apk --debug`。

## Android 集成验收

`app/integration_test/android_flow_test.dart` 使用新建虚构账户，测试登录、模型配置草稿、两轮问诊、语音未配置状态、部分资料草稿恢复、图片上传与分析进度恢复、资料检查、报告快照和导出。文字输入由测试驱动注入，选图使用程序生成的合成图片，其余请求连接真实本地后端。

启动本地演示后端和 Android 模拟器后运行：

```powershell
powershell -ExecutionPolicy Bypass -File scripts/verify-android.ps1 -NativeShare
```

该脚本在本机保存截图；公开仓库忽略这些产物。集成测试会把 APK 替换为测试入口，日常演示前应重新构建并安装普通 APK。本次公开版检查不包含再次执行设备集成测试。

模型协议测试不代表真实模型效果；实际短信、语音、图像服务和设备权限需要配置对应服务后单独验收。默认演示结果不用于医学判断。
