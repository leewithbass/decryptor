# Batch CIA CCI Decryptor (GUI)

基于 Flutter（Windows 11 Fluent 风格）与 Rust 原生核心重写的 Nintendo 3DS `.cia` / `.cci` / `.3ds` 批量解密桌面工具，无需打开终端、运行批处理脚本或安装任何 SDK。

## 功能特性

- **零外部 CLI 依赖**：原生核心（`decryptor_core.dll`）按公开 3DS 格式规范洁净重写，流式分块读写，不调用 `.bat`、`cmd.exe` 或外部工具。
- **批量导入与文件头探测**：支持多选文件、递归导入目录、拖拽导入、自动去重与符号链接循环防护；基于文件头真实识别类型（本体 / 更新 / DLC）、Title ID、版本与加密状态。
- **格式转换规则**：
  - `.3ds` / `.cci` → 解密 `.cci`
  - 游戏本体 `.cia`（`00040000...`）→ 自动识别默认输出解密 `.cci`（可选输出解密 `.cia`）
  - 更新补丁 `.cia`（`0004000E...`）与 DLC `.cia`（`0004008C...`）→ 解密 `.cia`（不可转为独立 `.cci`）
  - 已解密且目标容器一致的文件自动跳过；默认保留原始文件，不覆盖已有输出。
- **SeedCrypto 支持**：优先加载随包或用户指定的本地 `seeddb.bin`，本地未命中时保留联网拉取作为兜底（未触发 SeedCrypto 时纯离线运行）。
- **任务管理与持久化**：支持 `schemaVersion=1` JSON 任务清单导入/导出（不含密钥）、本地历史批次记录持久化与日志导出、失败任务重新加入队列、运行中安全取消并清理临时文件。

## 使用说明（Windows x64 便携版）

1. 从 Releases 下载 `Batch-CIA-CCI-Decryptor-<version>-win-x64.zip` 并校验 `.sha256`。
2. 解压至任意本地目录，直接运行 `batch_cia_cci_decryptor.exe`。
3. 拖入或添加 `.cia` / `.cci` / `.3ds` 文件或目录，确认输出格式与输出目录后点击「开始批量处理」。

> **限制说明**：仅用于处理用户合法拥有的本地文件；不支持 DSiWare（`00048...`）CIA；暂不支持将 `.3ds` / `.cci` 转为 `.cia`。

## 本地开发与构建

前置环境：Windows 10/11（开启开发人员模式）、Flutter stable、Rust toolchain、Visual Studio 2022 Build Tools（含 MSVC C++ 桌面开发与 Windows SDK）。

```powershell
# 1. 运行原生核心测试与 Release 构建
cd native
cargo test
cargo build --release
cd ..

# 2. 运行 Flutter 静态检查与测试
flutter pub get
flutter analyze
flutter test

# 3. 构建 Windows Release 并打包便携 ZIP
flutter build windows --release
.\scripts\package_windows.ps1 -Version 0.3.0
```

## 许可证与致谢

- 本项目遵循 [MIT License](LICENSE)，第三方组件与依赖声明详见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
- 致谢原批处理与 3DS 工具生态：`rcyggdra/decryptor`、`matiffeder/3DS-stuff`、`3DSGuy/Project_CTR`、`shijimasoft/ctrdecrypt`、`R-YaTian`、`ihaveamac/3DS-rom-tools`。
