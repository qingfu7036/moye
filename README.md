# 墨页 MOYE

本地 PDF 和 EPUB 阅读器。无需登录，书籍、标记和阅读进度都保存在设备上。

**[下载 Android ARM64 · v1.4.5](https://github.com/qingfu7036/moye/releases/download/v1.4.5/moye-android-v1.4.5-arm64-v8a.apk)**　·　**[下载 Windows x64 · v1.4.3](https://github.com/qingfu7036/moye/releases/download/v1.4.3/moye-windows-v1.4.3-x64.zip)**

- **Android**　安装 APK 后，在文件管理器里选择用墨页打开。轻点封面续读，轻点正文隐藏或显示工具栏。[安装说明](https://github.com/qingfu7036/moye/releases/tag/v1.4.5)
- **Windows**　完整解压后，双击 `moye.exe`。把书拖进窗口即可批量导入。

导入时保留原文件，自动跳过重复书籍。阅读时可搜索、添加书签和截图批注，在设置中可导出或恢复书库。

[使用指南](使用指南.md) · [更新记录](CHANGELOG.md) · [MIT 许可](LICENSE)

<details>
<summary>开发者指南</summary>

## 从源码构建

使用 Flutter 3.47.9 和 Dart 3.13.7。在项目根目录运行 `flutter pub get` 和 `flutter test`。

- **Android**　使用 JDK 17、Android SDK 36 和 NDK 28.2.13676358，运行 `flutter build apk --release --split-per-abi`。
- **Windows**　安装 Visual Studio 2022 的“使用 C++ 的桌面开发”工作负载、Windows SDK 和 NuGet CLI，运行 `flutter build windows --release`。

[构建环境](docs/phase-0/environment.md) · [技术文档](docs/)

</details>
