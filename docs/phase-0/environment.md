# Phase 0 环境报告

本页为 Phase 0 构建与验证环境的脱敏摘要。

> 公开仓库中的 `<REPO_ROOT>`、`<TOOLCHAINS>`、`<ASCII_BUILD_DIR>` 是为隐私清洗保留的路径占位符，不是缺失文件。外部构建请按 [README 的“从源码构建”](../../README.md#从源码构建) 替换成自己的实际路径。

## 1. 构建目标

Windows 桌面构建通过。Android APK 在纯 ASCII 路径下构建通过，运行验证未完成。

## 2. 工具链

以下是阶段验证使用的工具版本，供复现参考。

| 组件 | 版本 |
|---|---|
| Flutter | 3.47.9 stable，revision `c197ca5199` |
| Dart | 3.13.7 |
| Java | Temurin OpenJDK 17.0.20.1+1 |
| Android SDK | Platform 36 / Build-Tools 36.0.0 / Platform-Tools 37.0.1 |
| Android NDK | 28.2.13676358 |
| CMake | 3.22.1 |
| NuGet CLI | 7.9.0.83（`flutter_tts` Windows 构建必需） |
| Gradle | Flutter 模板生成的 Gradle Wrapper（构建日志 9.3.1） |

### Windows Developer Mode

pdfrx 的 native assets 构建使用符号链接。构建前应启用 Developer Mode，或使用具有符号链接权限的构建环境。

### Android 路径问题

以下记录针对含非 ASCII 字符的构建路径。

- 直接构建：失败，报 `CopyFlutterJniLibsTask` 的中间目录不存在。
- 添加 `android.overridePathCheck=true`：绕过 Gradle 的首层路径检查，但在 `jni` 的 CMake/NDK 阶段仍失败。
- 将同一源码树复制到 `<ASCII_BUILD_DIR>`（纯 ASCII）后：`flutter build apk --debug` 成功。

结论：**中文路径不是“警告”，而是当前 Windows + Android 工具链的构建阻塞项。** Phase 1 前必须确定仓库路径或固定 ASCII 构建流程。

同一路径还会导致 `flutter analyze` 的 analysis server 以 code 255 崩溃；`dart analyze lib` 正常。不要把工具崩溃误判为代码错误。

## 3. Android 运行环境缺口

阶段验证范围如下。

- **APK 构建通过（ASCII 路径）**
- **APK 包结构校验通过**
- **Android 上的 PDF 渲染、选区、TTS 均未运行验证**

本报告不把 APK 构建成功当作 Android 运行验收。

## 4. 网络与依赖

阶段验证中 `flutter pub get` 成功。首次构建需要下载 SDK 与依赖，建议在 CI 配置依赖缓存。

## 5. 复现命令

```bash
export TOOLS="<TOOLCHAINS>"
export PATH="$TOOLS/flutter/bin:$TOOLS/jdk/bin:$TOOLS/nuget:$PATH"
export JAVA_HOME="$TOOLS/jdk"
export ANDROID_SDK_ROOT="$TOOLS/android-sdk"
export ANDROID_HOME="$TOOLS/android-sdk"

cd spikes/phase0_lab
flutter pub get
flutter test test
flutter build windows --debug

# Android：必须从 ASCII 路径构建
cd "<ASCII_BUILD_DIR>"
flutter pub get
flutter build apk --debug
```

## 6. 结论

Windows 技术验证环境可用。Android 编译环境可用，但运行环境缺失；这是 Phase 0 尚未闭合的验收项，而不是代码构建失败。
