# 墨页 MOYE

墨页是一款本地 PDF 和 EPUB 阅读器。无需登录，书籍、标记和阅读进度都保存在你的设备上。

**[下载 Windows x64 便携版 · v1.4.3](https://github.com/qingfu7036/moye/releases/download/v1.4.3/moye-windows-v1.4.3-x64.zip)** · [使用指南](使用指南.md) · [更新记录](CHANGELOG.md) · [MIT 许可](LICENSE)

完整解压后，双击 `moye.exe`。把一本或多本书拖进窗口即可导入，墨页会保留原文件，自动跳过重复的书。

## 阅读与标记

- **继续阅读**　再次打开书时，自动回到上次读到的位置。支持书内搜索和语音朗读。
- **管理书签**　点击空心书签添加，点击橙色书签移除。误删后可在 5 秒内撤销。
- **截图批注**　框选页面区域，写下备注。之后可从标记详情跳回原文。
- **备份书库**　在设置中导出 `.moye` 文件，换电脑时可用它恢复书库。

<details>
<summary>开发者指南</summary>

## 从源码构建

使用 Flutter 3.47.9（Dart 3.13.7）。在项目根目录运行以下命令。

```sh
flutter pub get
flutter test
```

- **Windows**　安装 Visual Studio 2022 的“使用 C++ 的桌面开发”工作负载、Windows SDK 和 NuGet CLI。运行 `flutter build windows --release`，产物位于 `build/windows/x64/runner/Release/`。
- **Android**　使用 JDK 17、Android SDK 36 和 NDK 28.2.13676358，在纯 ASCII 路径下运行 `flutter build apk --debug`。此前首次构建约需 13–14 分钟，尚未完成真机验证。

[构建环境](docs/phase-0/environment.md) · [技术文档](docs/)

</details>
