# 清眼 Flutter 客户端

支持 Android 和 Web，提供登录、流式问诊、患者资料、草稿恢复、图像分析结果展示、报告归档、模型设置及语音入口。客户端需要连接同仓库的 FastAPI 后端。

## 开发运行

在仓库根目录按 [项目说明](../README.md) 启动后端，然后在本目录执行：

```powershell
flutter pub get
flutter run -d emulator-5554
```

Android 模拟器默认使用 `http://10.0.2.2:8765`，Web 默认使用 `http://127.0.0.1:8765`。也可在登录页“连接设置”修改地址；已保存的地址优先于编译时默认值。

```powershell
# Web 开发
flutter run -d chrome

# 指定默认后端地址
flutter run -d emulator-5554 --dart-define=API_BASE_URL=http://10.0.2.2:8765

# 生成构建产物
flutter build apk --debug
flutter build web --release --no-wasm-dry-run
```

调试 APK 在 `build/app/outputs/flutter-apk/app-debug.apk`，Web 文件在 `build/web`。真机使用同一局域网内可访问的后端地址；后端需监听局域网接口。正式签名与分发配置由部署者提供。

## 测试

```powershell
flutter analyze
flutter test
```

设备流程测试位于 `integration_test/android_flow_test.dart`，可在仓库根目录运行 `scripts/verify-android.ps1`。它需要运行中的本地演示后端与 Android 模拟器，并创建合成测试账户和图片。完成后重新构建普通 APK，以替换测试入口。

## 代码组织

- `lib/core`：Dio 请求、会话、模型与图片解码。
- `lib/features`：业务页面及页面状态。
- `lib/services`：音频生命周期、WebSocket 和平台导出差异。
- `lib/widgets`：公共布局、提示、资料检查和掩膜展示。

文本模型由后端调用，服务密钥不写入客户端偏好设置。默认演示结果仅用于展示和验证流程，真实文字、图像和语音能力需要配置对应服务。详见 [接口约定](../docs/api-contract.md) 与 [模型接入说明](../docs/model-integration.md)。
