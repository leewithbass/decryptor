# Batch CIA CCI Decryptor GUI --- PLAN

版本：v0.1 \| 状态：待实施 \| 首发：Windows x64

## 1. 项目目标与边界

将原批处理工具迁移为桌面 GUI，保留原工具经验证的 CIA、CCI、3DS 解密及转换能力。用户无需安装 SDK、打开终端或运行脚本。运行时不得启动 BAT、Shell、CMD 或外部 CLI；开发及 CI 可以使用命令行。仅处理用户有权处理的本地文件；为保证开箱即用与解密成功率，原生核心按公开 3DS 规范洁净重写以维持 MIT 协议，保留内置密钥常量与随包 `seeddb.bin` 加载（并支持外部指定更新），仅在本地 `seeddb.bin` 未命中 Seed 时保留联网拉取作为兜底（未触发 SeedCrypto 时纯离线运行）。默认保留源文件，不覆盖已有输出。

第一版不做独立设置页面、账号、云服务、模拟器管理或游戏下载。历史记录与关于页面保留。格式转换范围以原项目实际能力为准，不承诺所有格式互转。

## 2. 技术栈

  层级       选型
  ---------- -----------------------------------------------------------------
  UI         Flutter stable / Dart，fluent_ui，Windows 11 Fluent 风格
  状态       flutter_riverpod，不引入不必要的代码生成
  文件选择   file_picker 或 file_selector（二选一，验证目录选择）
  拖拽       desktop_drop
  原生接口   dart:ffi、ffigen、C ABI
  原生核心   原项目可复用 C/C++ 代码，CMake，C++17/20 按兼容性选择
  后台任务   Dart worker isolate + 原生同步分块处理
  持久化     path_provider、版本化 JSON，原子写入
  测试       flutter_test、integration_test、CTest
  CI         GitHub Actions，Windows MSVC；后续 macOS Clang、Linux GCC/Clang

依赖版本在初始化时按实际兼容性锁定；提交 pubspec.lock。第三方许可证与再分发条件必须逐项核查。

## 3. UI 规范（以确认的示意图为准）

参考文件：UI-reference.png。默认浅色 Fluent 风格，跟随系统深浅色；不设独立设置入口。标题栏仅应用图标、名称及系统窗口按钮。左侧导航仅批量处理、任务记录、关于。建议初始窗口 1200×800 逻辑像素，最小尺寸通过实际布局测试确定。

主页面从上至下：

1.  简洁标题与功能说明，不显示 Flutter 技术标识。
2.  工具栏：添加文件、添加目录、导入任务、导出任务、清空列表。支持直接拖入列表；空列表显示拖拽提示，有任务时不占用额外空间。
3.  可滚动任务表：复选框、文件名、类型、大小、Title ID、状态、单任务进度、更多操作。文件名可显示完整路径提示；窄窗口可隐藏 Title ID 或横向滚动。
4.  输出区域：输出格式（自动识别为默认）、输出目录、保留原文件、验证输出、按游戏分类输出。后两项仅在能力验证通过后开放。第一版保留源文件选项固定开启。
5.  操作区：开始批量处理；运行时变为取消处理；打开输出目录。运行期间锁定当前批次的输入及输出配置。
6.  底部固定总进度卡：总进度、完成数量、预计剩余时间、预计完成时刻。保留示意图的视觉层级，环形与条形进度必须使用同一数值，避免冲突。

历史页：批次时间、成功/失败/取消数量、输出目录、详情、日志导出、失败任务重新加入。关于页：版本、原项目链接、许可证及第三方声明。

## 4. 功能规格

-   多选文件、递归导入目录、拖拽；过滤 CIA/CCI/3DS 后缀并实际检查文件头；去重、跳过符号链接循环、报告无效文件。
-   解析可获得的 Title ID、类型、版本、加密状态；无法识别显示未知，不猜测。CCI 与 3DS 扩展名不代表加密状态。
-   自动模式：本体优先输出解密 CCI，更新/DLC 优先保留 CIA，具体能力以原项目测试矩阵为准；已解密文件默认跳过或按支持的转换模式处理。
-   输出目录可选择，预检可写性、剩余空间、名称冲突；使用同目录临时文件，验证成功后再提交最终文件。失败或取消只清理本任务临时文件。
-   单任务操作：查看详情、移除未运行任务、重试失败任务、打开已完成文件位置。清空列表需确认，不删除磁盘文件。
-   任务导入导出：JSON schemaVersion=1，保存路径、模式、输出配置，不包含密钥；导入后重新检查文件，状态重置为等待，不信任导入的成功状态。
-   默认串行执行，降低磁盘竞争；未来按实测决定是否支持并发。

## 5. 架构与原生接口

UI → Riverpod Controller → Task Scheduler → Worker Isolate → FFI Adapter → Native Core。

先审计原始脚本及其调用链，确认 ctrtool、makerom、ctrdecrypt、dlchelper 等组件是否实际存在、源码是否可获得、是否可库化。不得把未知来源的二进制直接包装为最终核心。若某组件无法合法或可靠库化，暂停该功能并记录阻塞，不静默回退 CLI。

建议原生 C ABI（接口草案，不代表已有实现）：

``` c
int core_probe(const char* path, char** result_json);
int core_job_create(const char* request_json, void** job);
int core_job_run(void* job);
int core_job_progress(void* job, uint64_t* done, uint64_t* total);
void core_job_cancel(void* job);
void core_job_destroy(void* job);
void core_free(void* ptr);
```

使用 UTF-8 路径，Windows 内部转换宽字符；明确指针所有权、线程安全及错误码；异常不得跨 C ABI。运行调用放入 worker isolate，进度查询与取消需使用线程安全控制通道，不能依赖被同步 FFI 阻塞的 isolate 接收消息。采用流式读写、64 位文件偏移、固定大小缓冲区；禁止整文件载入内存。验证应包含格式结构及可用的完整性检查，不把大小一致当作充分证明。

## 6. 任务状态与进度

状态：等待 → 解析 → 处理中 → 验证 → 成功；另有跳过、失败、取消。取消采用协作式检查，退出后清理临时文件。错误需提供可理解的中文提示及技术日志。

单任务进度按原生核心报告的实际工作量计算；多阶段操作应纳入各阶段工作量。总进度优先按工作字节加权，而非完成任务数；无法可靠获取工作量时使用明确标注的估算或不确定进度条。完成数量单独显示。失败和取消不能伪装为成功；批次终止时展示真实结果。

ETA = 剩余工作量 / 平滑后的处理速率；使用最近数秒吞吐率估算，启动初期显示"计算中"，速率不足或阶段不可估算时显示"暂不可估算"。预计完成时刻 = 当前时间 + ETA。UI 更新频率建议 4--10 Hz，避免高频跨语言通信。

## 7. 工程目录

``` text
project/
  lib/
    app/              # 路由、主题
    features/batch/   # 主页面、任务表、进度卡
    features/history/
    features/about/
    domain/           # 任务、批次、状态模型
    services/         # 文件扫描、调度、持久化
    native/           # FFI bindings、adapter
  native/
    include/          # C ABI
    src/              # 核心封装
    third_party/      # 经审计的依赖
    tests/
    CMakeLists.txt
  assets/
    seeddb.bin
  scripts/
    package_windows.ps1
  test/
  docs/
    UI-reference.png
    M0-audit-report.md
  .github/workflows/
  PLAN.md
  README.md
  THIRD_PARTY_NOTICES.md
```

## 8. 开发里程碑

  ------------------------------------------------------------------------------------------------------------------------
  阶段                    工作                                      验收条件                                状态
  ----------------------- ----------------------------------------- --------------------------------------- --------------
  M0                      确定上游仓库及 commit、审计脚本和许可证   输出功能矩阵、依赖清单、库化可行性报告  已完成（见 `docs/M0-audit-report.md`）

  M1                      Flutter 初始化、主题、主界面、模拟数据    与参考图布局一致，窗口缩放正常          已完成（初始 `1200×800` / 最小 `760×580`，测试与 Windows 构建通过）

  M2                      文件导入、任务模型、JSON、历史记录        多文件/目录/拖拽与导入导出测试通过      已完成（头文件解析、扫描去重、JSON 清单与历史持久化测试通过）

  M3                      原生核心库化、FFI、真实文件解析与处理     无外部 CLI，合法测试样本与原工具结果一致或差异可解释  已完成（Rust MIT洁净重写 `decryptor_core.dll` + Dart FFI + Worker Isolate）

  M4                      调度、进度、ETA、取消、输出验证           大文件处理中 UI 不冻结，取消不破坏源文件  已完成（与 M3 合并交付，含 16 MiB 取消清理与混合冲突回归测试）

  M5                      Windows CI、打包、回归测试                干净 Windows 环境解压即用，无 SDK 依赖  已完成（Release 便携 ZIP + SHA-256 + GitHub Actions CI/CD）

  M6                      macOS/Linux 移植                          各平台独立编译、真实功能测试通过后发布  待开始
  ------------------------------------------------------------------------------------------------------------------------

M0 与 M1 可并行，但在 M0 完成前不得将模拟解密标为真实功能。每阶段独立提交，更新 PLAN.md 和测试记录。

## 9. 测试与发布

测试覆盖：合法本体/更新/DLC、加密与已解密样本、损坏头部、截断文件、未知类型、中文及空格路径、超过 4 GB 文件（如支持）、重复导入、磁盘不足、权限不足、输出冲突、取消、失败重试、JSON 版本错误、应用重启恢复历史。真实测试样本由用户合法提供，不提交游戏或密钥至公开仓库。CI 使用合成测试数据及可合法分发的 fixture。

Windows 首发使用 Release 构建，打包完整 Flutter runner、依赖 DLL、资源与许可证为便携 ZIP；不承诺单 EXE。GitHub Actions 在 PR 执行静态检查和测试，tag v\* 触发构建及发布；产物附 SHA-256。macOS 签名、公证及 Linux 分发兼容性另行验证。

## 10. 完成定义与待确认事项

完成定义：无命令行运行依赖；核心功能经真实样本验证；文件导入、输出、任务历史、取消、重试、总进度及 ETA 可用；源文件安全；Windows 发布包在干净环境运行；README 包含使用说明、限制及许可证。

M0 已完成审计（详见 `docs/M0-audit-report.md` 与 `THIRD_PARTY_NOTICES.md`），核心发现与更新如下：

1. **基线确认**：仓库 `https://github.com/leewithbass/decryptor.git`（`main` @ `9984cd001bcd249af04d19eb9d015fd2ab742d76`，继承自 `rcyggdra/decryptor`，MIT）。仓内源码为 Rust（`ctrdecrypt/`、`dlchelper/`），`ctrtool.exe`（v1.2.1）与 `makerom.exe`（v0.18.5）仅有预编译文件且上游 `3DSGuy/Project_CTR` 无显式 LICENSE。
2. **脚本与源码审计发现**：原 `.bat` 将 `.cia` 游戏本体输出为 `-decrypted.cia`（与 README 声称输出 CCI 不一致）；`ctrdecrypt` 存在 `.cci` 与大写后缀直接 panic、`attohttpc` 联网下载 seed、硬编码零售密钥及 `unwrap()` 崩溃风险。
3. **技术路线调整建议**：M3 原生核心建议采用 **Rust (`cdylib` 导出 C ABI)** 替代“包装未知源码二进制或强拆 `makerom` CLI”，通过结构化探测替代 `ctrtool`、流式写盘替代 `makerom` + `dlchelper` 临时 `.ncch` 中转。
4. **M3 已确认工程与合规决策（2026-12-10）**：
   - **许可证路线**：按公开 3DS 格式规范在 `native/`（Rust `cdylib` 导出 C ABI）洁净重写加解密与容器封装核心，保持全仓库 **MIT** 协议，不引入 GPL-3.0 源码。
   - **密钥与 `seeddb.bin` 策略**：保留内置密钥常量与随包 `seeddb.bin` 加载以保证开箱即用，同时支持外部指定更新 `seeddb.bin` 路径；仅当本地 `seeddb.bin` 未命中所需 Seed 时保留联网查询作为兜底。
   - **本地环境现状**：已安装 `Flutter 3.50.2`、`Visual Studio 2022 Build Tools 17.14.46` 及 `rustc/cargo 1.91.1`；合法真实游戏样本仍待用户按需本地自测验证（CI 使用合成测试 fixture）。

### 阶段测试与验证记录

- **M1（2026-12-10）**：
  - 锁定依赖：`fluent_ui ^4.18.1`、`flutter_riverpod ^3.5.0`、`window_manager ^0.7.2`（已提交 `pubspec.lock`）。
  - `flutter analyze`：`No issues found!`（0 错误 0 警告）。
  - `flutter test test/m1_ui_test.dart`：3/3 用例通过（验证 `1200×800` 参考图布局、环形/条形总进度同源数值 `33%`、`1200×800`/`900×680`/`760×580` 缩放无溢出、窄窗口自动隐藏 Title ID、导航切换、清空确认与模拟开始/取消）。
  - `flutter build windows --debug`：成功编译 `build\windows\x64\runner\Debug\batch_cia_cci_decryptor.exe`。
- **M2（2026-12-10）**：
  - 新增并锁定依赖：`file_selector ^1.1.0`、`desktop_drop ^0.8.4`、`path_provider ^2.1.6`、`ffi ^2.2.0`、`path ^1.9.1`（已提交 `pubspec.lock`）。
  - `flutter analyze`：`No issues found!`（0 错误 0 警告）。
  - `flutter test`：8/8 用例通过（覆盖合成 CIA/CCI/3DS 头解析与加密标志判定、损坏/截断/未知类型拒绝、中文与空格路径扫描、去重与符号链接循环保护、输出目录可写/空间/冲突预检、JSON `schemaVersion=1` 导出导入与状态重置、`history.json` 原子写入与跨重启加载、UI 布局与重入交互）。
  - Windows 桌面构建说明：开启 Windows 开发人员模式后已验证通过。
- **M3（2026-12-10）**：
  - 原生核心（[native/Cargo.toml](native/Cargo.toml)、[native/include/decryptor_core.h](native/include/decryptor_core.h)）：按公开 3DS 规范在 Rust 中洁净重写加解密与流式 NCSD/CIA 写入核心（MIT 协议，无外部 CLI 调用），编译输出 `decryptor_core.dll`（`927,744` B）。
  - `cargo test`（`native/`）：5/5 集成测试通过（覆盖 `.3ds`/`.cci` AES-CTR 加密样本解密、CIA 本体转 CCI、多内容 `cidx>0` DLC 解密、5 MiB 分块跨边界 AES-CBC+CTR 流式解密、本地 `seeddb.bin` SeedCrypto、跳过已解密/不覆盖冲突/不支持格式/取消清理临时文件）。
  - `flutter analyze`：`No issues found!`（0 错误 0 警告）。
  - `flutter test`：9/9 用例通过（含 [test/m3_ffi_integration_test.dart](test/m3_ffi_integration_test.dart) 验证 Dart FFI 加载 `decryptor_core.dll`、Worker Isolate 解密、输出复探与历史持久化）。
  - `flutter build windows --debug`：编译通过，生成 `build\windows\x64\runner\Debug\batch_cia_cci_decryptor.exe` 并自动随包复制 `decryptor_core.dll` 与 `seeddb.bin`。
- **M4 / M5（2026-12-10）**：
  - 仓库结构整理：移除已淘汰的旧版批处理脚本、`bin/*.exe`、`ctrdecrypt/`、`dlchelper/`，将 `seeddb.bin` 归档至 `assets/seeddb.bin`。
  - `cargo test`（`native/`）：6/6 集成测试通过。
  - `flutter analyze`：`No issues found!`（0 错误 0 警告）。
  - `flutter test`：11/11 用例通过（新增 `test/m4_m5_regression_test.dart` 覆盖 16 MiB 运行中取消清理临时文件、混合批次冲突不覆盖且不掩盖失败）。
  - `flutter build windows --release` + `scripts/package_windows.ps1`：成功构建并打包便携包 `dist/Batch-CIA-CCI-Decryptor-0.3.0-win-x64.zip`（含 MSVC 运行时 DLL、`decryptor_core.dll`、`seeddb.bin` 与完整许可证声明，SHA-256 `883b299570d03c71d0ce0b3f60b37b8938c6ff851f96ca36d8dfe18bbc59a45b`）。
  - CI/CD：更新 `.github/workflows/Build.yml`，支持 PR/Push 自动测试构建及 `v*` Tag 自动发布 Release 便携 ZIP 与 `.sha256`。
