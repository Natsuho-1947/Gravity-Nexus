# GNX for HarmonyOS 7
# GNX HarmonyOS 7 版本

This directory contains the HarmonyOS 7 client application and its DevEco/Hvigor build configuration. Open `apps/harmonyos7/` as the HarmonyOS project root in DevEco Studio/DevEco Code.  
本目录包含 HarmonyOS 7 客户端应用及其 DevEco/Hvigor 构建配置。请在 DevEco Studio/DevEco Code 中将 `apps/harmonyos7/` 作为 HarmonyOS 工程根目录打开。

## Project contents / 工程内容

- `entry/`: ArkTS + ArkUI application module. / ArkTS + ArkUI 应用模块。
- `build-profile.json5`, `hvigorfile.ts`, `oh-package.json5`: HarmonyOS build configuration. / HarmonyOS 构建配置。

Shared backend APIs and product/architecture specifications are maintained at the repository root in `../../backend/` and `../../docs/`.  
共享后端 API 与产品/架构规范统一维护在仓库根目录的 `../../backend/` 和 `../../docs/` 中。

Shared technology-neutral contracts and protocols are maintained in `../../packages/`.  
与技术栈无关的共享契约和协议统一维护在 `../../packages/`。

Do not place macOS-specific application code here. Keep platform-specific dependencies and build settings inside this directory.  
不要在此目录放置 macOS 专属应用代码。平台专属依赖和构建设置应留在本目录内。
