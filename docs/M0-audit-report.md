# M0 阶段审计报告：上游基线、脚本调用链、功能矩阵、依赖许可证与库化可行性

版本：v0.1 | 状态：M0 审计完成 | 分支：`feat/gui` | 审计基线 commit：`9984cd001bcd249af04d19eb9d015fd2ab742d76`（`main`）

---

## 1. 仓库与上游基线确认

### 1.1 当前开发仓库

| 项目 | 值 |
| :--- | :--- |
| 仓库地址（`origin`） | `https://github.com/leewithbass/decryptor.git` |
| 基线分支 / Commit | `main` @ `9984cd001bcd249af04d19eb9d015fd2ab742d76`（`Revert "同步上游更新"`，`2026-02-24`） |
| 二次开发分支 | `feat/gui`（基于 `39cc57f5deafba49f22a7a492b7710c39c1e4651`） |
| 仓库根许可证 | MIT License（`Copyright (c) 2025 rcyggdra`，见 [LICENSE](../LICENSE)） |
| 历史来源 | `rcyggdra/decryptor`（改写自 `matiffeder/3DS-stuff` 的 `Batch CIA 3DS Decryptor`） |

> 注：仓内 [`.github/workflows/Build.yml`](../.github/workflows/Build.yml) 仅包含 `dlchelper` 与 `ctrdecrypt` 两个 Rust 子项目的 `cargo build --release` 工作流；`ctrtool.exe`、`makerom.exe` 与 `seeddb.bin` 以预编译/二进制文件形式直接存放在 [`bin/`](../bin/)。

### 1.2 上游组件溯源与二进制指纹

| 组件 | 仓内形态 | 宣称上游（[README.md](../README.md)） | 本地实测版本 / 指纹 | 上游 Commit 固定情况 |
| :--- | :--- | :--- | :--- | :--- |
| `ctrdecrypt` | 源码（Rust，`ctrdecrypt/`）+ 二进制（`bin/ctrdecrypt.exe`） | `shijimasoft/ctrdecrypt` & `R-YaTian/ctrdecrypt` | `v0.1.0`（Cargo.toml），`1,171,968` B，SHA-256 `18CEB5D6D50B836A2B1CFB9DE4646376EAF33F6F9DACCC6296FF374B71BEF611` | **未锁定**上游 commit；仓内源码已做本地修改（2025-03 seed crypto 修复，2026-02 回滚过图标提取同步） |
| `dlchelper` | 源码（Rust，`dlchelper/`）+ 二进制（`bin/dlchelper.exe`） | `R-YaTian/3DS-Converters/tree/master/dlchelper` | `v0.1.0`（Cargo.toml），`262,656` B，SHA-256 `E23AF60BC7A69A5F283DDA0A3494C72ADA4B86CAE114FB5FE48144FB4C838778` | **未锁定**上游 commit；源码仅 97 行且硬编码调用 `makerom.exe` |
| `ctrtool` | 仅二进制（`bin/ctrtool.exe`） | `3DSGuy/Project_CTR` | `CTRTool v1.2.1 (C) jakcron`（Built: `05:17:14 Dec 29 2024`），`938,496` B，SHA-256 `9CAAB3CC29604C278AC0D91EEF1662C5315C2DEBE9A0CFDAF0999B6BFEC6B6A0` | **缺源码**与上游 commit；需从 `3DSGuy/Project_CTR` 审计对应版本源码或替代实现 |
| `makerom` | 仅二进制（`bin/makerom.exe`） | `3DSGuy/Project_CTR` | `CTR MAKEROM v0.18.5 (C) 3DSGuy 2024`（Built: `05:15:38 Dec 29 2024`），`763,855` B，SHA-256 `0E3B8D888C2C63BAFF5DDE4196F9C4482C2D146E8F0238CE972575B67CB2B584` | **缺源码**与上游 commit；需从 `3DSGuy/Project_CTR` 审计对应版本源码或替代实现 |
| `seeddb.bin` | 仅数据文件（`bin/seeddb.bin`） | `ihaveamac/3DS-rom-tools/tree/master/seeddb` | `59,568` B，头计数 `1861` 条（`16 + 1861 * 32 = 59568`），SHA-256 `CCDCEA5E4465194158737462436EC10AE48669DD961902282AC2861E260D03C9` | **未锁定**上游 commit；涉及 `PLAN.md` 密钥/种子内置约束（见第 4、5 节） |

---

## 2. 原批处理脚本与源码调用链审计

### 2.1 脚本执行链路对比

仓内共有两个批处理脚本：[`Batch CIA CCI Decryptor.bat`](../Batch%20CIA%20CCI%20Decryptor.bat) 与 [`Batch CIA CCI Decryptor [Debug].bat`](../Batch%20CIA%20CCI%20Decryptor%20%5BDebug%5D.bat)。

#### A. `.3ds` / `.cci` 处理链路

1. 扫描当前目录 `*.3ds *.cci`，若文件名（去扩展名）包含 `decrypted`（忽略大小写）则跳过。
2. 正式脚本调用 `bin\ctrtool --seeddb=bin\seeddb.bin "%%a" > content.txt`，检查是否命中正则 `"Crypto.*None"`；若命中则提示已解密并跳过（Debug 脚本**不做此检查**）。
3. 调用 `bin\ctrdecrypt "%%a" [--no-verbose]`，在**输入文件同目录**生成中间文件：`<stem>.<NCSD分区名>.<content_id_hex>.ncch`（如 `Game.Main.00000000.ncch`）。
4. 枚举 `!CUTN!.*.ncch` 并拼接参数 `-i "file:index:index"`，调用：
   `bin\makerom -f cci -ignoresign -target p -o "!CUTN!-decrypted.cci"!ARG!`
5. 末尾执行 `del content.txt` 和 `del /q *.ncch`。

#### B. `.cia` 处理链路

1. 扫描当前目录 `*.cia`，文件名含 `decrypted` 则跳过。
2. 调用 `bin\ctrtool --seeddb=bin\seeddb.bin "%%a" > content.txt`，正式脚本检查 `"Crypto.*None"`，命中则跳过（Debug 脚本跳过此检查）。
3. 调用 `bin\ctrdecrypt "%%a" [--no-verbose]`，在同目录生成中间文件：`<stem>.<cidx>.<cid_hex>.ncch`。
4. 枚举 `.ncch` 构造两组 `-i` 参数：`ARG`（`file:index:index`）与 `DLC`（`file:index:hex_id`），并从 `content.txt` 解析 `TitleVersion`（括号内数值 `VER`）。
5. 按 `content.txt` 中的 Title ID 前缀分流：
   - **`00040000`（游戏本体）**：`bin\makerom -f cia -ignoresign -target p -o "!CUTN!-decrypted.cia"!ARG! -ver !VER!`
   - **`0004000e`（更新补丁）**：`bin\makerom -f cia -ignoresign -target p -o "!CUTN! (Update)-decrypted.cia"!DLC! -ver !VER!`
   - **`0004008c`（DLC）**：
     - 正式脚本：一律调用 `bin\dlchelper "!CUTN!" !VER!`（内部再以 `Command::new("makerom.exe")` 拼接 `-f cia -dlc -ignoresign -target p -i ... -o "!CUTN! (DLC)-decrypted.cia" -ver !VER!`）。
     - Debug 脚本：仅对 `0004008c000afd00`（《Metal Max 4》）调用 `dlchelper`，其余 `0004008c` 直接调用 `makerom -f cia -dlc ...`（且当匹配 `0004008c000afd00` 时会同时命中 `^T.*d.*0004008c` 分支，导致执行两次打包）。

### 2.2 审计发现的关键缺陷与文档差异

以下缺陷已在现有代码/脚本中直接观察到，必须在 GUI/原生核心实现时修正或规避：

1. **README 描述与批处理实现不一致**：
   - `README.md` 声称 `CIA Games > Decrypted CCI (NCSD)`，但两个 `.bat` 脚本实际上都将 `00040000` 的 `.cia` 输出为 `-decrypted.cia`，并未转为 `.cci`。
   - `README.md` 声称 `3DS Games > Decrypted and trimmed 3DS`，但脚本实际通过 `makerom -f cci` 输出 `-decrypted.cci`（后缀为 `.cci`，客观上达到裁剪效果）。
2. **`ctrdecrypt` 对 `.cci` 与大写扩展名直接 Panic**（[`ctrdecrypt/src/main.rs`](../ctrdecrypt/src/main.rs#L376-L380)）：
   - `parse_ncch` 硬编码 `file_name.strip_suffix(".3ds").unwrap()` 与 `file_name.strip_suffix(".cia").unwrap()`；输入 `.cci`、`.3DS`、`.CIA` 时 `unwrap()` 会直接崩溃。
   - `main()` 第 567 行 `args[1].ends_with(".cia")` 同样区分大小写。
3. **`ctrdecrypt` 违反离线与不内置/不联网获取密钥约束**（[`ctrdecrypt/src/main.rs`](../ctrdecrypt/src/main.rs#L12-L28), [`#L234-L298`](../ctrdecrypt/src/main.rs#L234-L298)）：
   - 源码硬编码了零售公共密钥与 keyslot 常量（`CMNKEYS`、`KEY_0X2C`、`KEY_0X25`、`KEY_0X18`、`KEY_0X1B`、`FIXED_SYS`）。
   - `get_new_key()` 默认仅查找当前工作目录的 `"seeddb.bin"`（批处理模式下实际位于 `bin\seeddb.bin`，导致 CWD 未命中），未命中时通过 `attohttpc` **联网请求** `https://kagiya-ctr.cdn.nintendo.net/title/0x{}/ext_key?country=...` 且设置 `danger_accept_invalid_certs(true)`。
   - 这与 `PLAN.md` 第 1 节“**离线桌面 GUI……不内置或联网获取密钥**”直接冲突，必须在 M3 前明确处理策略。
4. **`ctrdecrypt` 健壮性与 I/O 问题**：
   - 大量 `.unwrap()` 会在文件损坏、截断、权限不足或非预期格式时直接 panic 终止进程，不能直接跨 C ABI 暴露。
   - `parse_cia`（第 487 行）将 `next_content_offs += align(content.csize, 64)` 放在 `if utf8 == "NCCH"` 分支内部；若中间存在非 NCCH 内容块（或读取失败），后续内容偏移会错位。
   - `parse_ncch`（第 340 行）仅把 ExHeader 头部第 399 字节（`flags[7]`）在内存副本中按 `tmp[399] & 2 | 4` 修改为 NoCrypto，若遇 DSiWare（`00048...`）直接静默 `return`，无错误码反馈。
5. **批处理脚本 `ctrtool` 判定与临时文件脆弱性**：
   - `"Crypto.*None"` 为全文模糊文本匹配，若任意部分含此字样即整文件跳过。
   - `set /a index=!last_dot:~1!` 对 `00000008` 等含前导 `0` 的十进制/十六进制索引在 `cmd.exe` 中按八进制解析会出错。
   - `dlchelper.exe` 硬编码 `Command::new("makerom.exe")`，依赖 `makerom.exe` 位于工作目录或 `PATH`。
   - 中间 `.ncch` 文件直接在当前目录平铺输出并以 `del /q *.ncch` 清理，不支持同目录并发，也会误删用户原有 `.ncch` 文件。

---

## 3. 功能矩阵

| 功能项 | 原 `.bat` 实际行为 | `README.md` 描述 | `PLAN.md` GUI 目标规格 | M0 结论 / 差异说明 |
| :--- | :--- | :--- | :--- | :--- |
| `.3ds` -> 解密 `.cci` | 支持（`ctrdecrypt` + `makerom -f cci`） | 声称输出裁剪 `.3ds` | 支持（自动/指定输出 `.cci`） | 可行，需修复 `.cci`/大小写后缀 panic |
| `.cci` -> 解密 `.cci` | 脚本尝试调用，但 **`ctrdecrypt` 会因 `.3ds` 后缀硬编码而崩溃** | 标题提及 CCI，未实测 | 支持 | 必须修复 `ctrdecrypt` 扩展名处理 |
| `.cia`（本体 `00040000`）-> 解密 `.cia` | 支持（`makerom -f cia`） | 未如实标注（写了输出 CCI） | 支持 | 保留该能力 |
| `.cia`（本体 `00040000`）-> 解密 `.cci` | 原 `.bat` **未实现** | 声称支持 `CIA Games > Decrypted CCI (NCSD)` | 自动模式优先输出解密 `.cci` | 技术上可行（将解密 NCCH 以 NCSD/CCI 格式封装），需在 M3 用真实样本验证与 `makerom -f cci` 一致性 |
| `.cia`（更新 `0004000e`）-> 解密 `.cia` | 支持（`makerom -f cia -ver`） | 支持 | 更新优先保留 `.cia` | 支持；更新包不可转为独立 `.cci` |
| `.cia`（DLC `0004008c`）-> 解密 `.cia` | 支持（`dlchelper` / `makerom -f cia -dlc`） | 支持 | DLC 优先保留 `.cia` | 支持；原生库化后无需 `dlchelper` 子进程，DLC 不可转为独立 `.cci` |
| 单体 `.ncch` / `.cxi` | `ctrdecrypt` 代码有 `single_ncch` 分支，但 `.bat` 未扫描 | 未提及 | 不作为主输入保证 | 仅作探测识别，暂不承诺输出转换 |
| DSiWare (`00048...`) | `ctrdecrypt` 显式打印 `Unsupported CIA file` 并跳过 | 不支持 | 识别并标记不支持/未知 | 不支持 |
| Seed Crypto (9.6+) | 依赖 `seeddb.bin`（实际路径有误）或联网下载 | 未提及 | **离线**，禁止联网获取密钥 | 必须移除联网下载，改为可选用户本地 `seeddb.bin` |
| 已解密文件检测 | `ctrtool` 输出匹配 `Crypto.*None` | 自动跳过（Debug 版不跳过） | 解析 NCCH/CIA 加密标志 | 需在结构化探测中按分区判定真实加密状态 |
| 输出完整性校验 | 无（仅依赖退出码/文件生成） | 无 | 校验格式结构、大小及可用哈希 | 仅在 M3 实现结构/SHA-256 校验后才开放 UI“验证输出”选项 |
| 按游戏分类输出 | 无 | 无 | 按本体/更新/DLC 分类输出 | 属于上层路径规划，需在 M3/M4 能力就绪后开放 |

---

## 4. 依赖清单与许可证审计

### 4.1 仓内现有 Rust Crate 依赖（`ctrdecrypt` & `dlchelper`）

| 组件 | 依赖 Crate | 版本约束（Cargo.toml） | 许可证 | 评估结论 |
| :--- | :--- | :--- | :--- | :--- |
| `dlchelper` | 无外部依赖 | — | 仓内 MIT | **库化后废弃**：仅用于绕过 `.bat` 命令行长度限制调用 `makerom.exe` |
| `ctrdecrypt` | `hex` | `0.4.3` | MIT OR Apache-2.0 | 可保留 |
| `ctrdecrypt` | `hex-literal` | `0.3.3` | MIT OR Apache-2.0 | 可保留 |
| `ctrdecrypt` | `aes` | `0.8.4` | MIT OR Apache-2.0 | 可保留 |
| `ctrdecrypt` | `cbc` | `0.1.2` (`std`) | MIT OR Apache-2.0 | 可保留 |
| `ctrdecrypt` | `ctr` | `0.9.2` | MIT OR Apache-2.0 | 可保留 |
| `ctrdecrypt` | `block-padding` | `0.3.3` | MIT OR Apache-2.0 | 可保留 |
| `ctrdecrypt` | `sha256` | `1.4.0` | MIT OR Apache-2.0 | 可替换或保留（`sha2` 为纯 RustCrypto 生态，当前 `sha256` 亦为 MIT/Apache-2.0） |
| `ctrdecrypt` | `byteorder` | `1.5.0` | Unlicense OR MIT | 可保留 |
| `ctrdecrypt` | `log` / `env_logger` | `0.4.26` / `0.11.6` | MIT OR Apache-2.0 | 库化时由日志回调替代 `env_logger` |
| `ctrdecrypt` | `attohttpc` | `0.28.0` | MPL-2.0 | **必须移除**：引入联网行为且违背离线原则 |

### 4.2 关键第三方组件许可证风险评估

| 组件 | 上游许可证状况 | 风险等级 | 对项目的影响与处理建议 |
| :--- | :--- | :--- | :--- |
| `shijimasoft/ctrdecrypt` | **GPL-3.0**（但本仓库 `ctrdecrypt/` 未保留 GPL-3.0 声明，仅根路径挂 MIT `LICENSE`） | **高（传染性冲突）** | 若通过 C ABI/FFI 直接静态或动态链接源自 `shijimasoft/ctrdecrypt` 的代码，GPL-3.0 要求整个组合作品（含 Flutter 前端）以 GPL-3.0 兼容条款分发。<br>**可行路径**：(1) 整个 GUI 项目采用 GPL-3.0；或 (2) 在 M3 基于公开的 3DS NCSD/NCCH/CIA 格式规范（3dbrew 文档）以 MIT/Apache-2.0 洁净重写加解密逻辑，不直接包含 `shijimasoft/ctrdecrypt` 源码。 |
| `3DSGuy/Project_CTR`（`ctrtool` / `makerom`） | 上游 GitHub 仓库**无显式 `LICENSE` 文件**（Linux 发行版如 Arch/NixOS 按 MIT 打包，但严格意义上缺少上游授权文件） | **中高（授权不明确）** | (1) 本仓库不能直接包装未知源码的 `bin/*.exe`；(2) 若引入 `Project_CTR` C/C++ 源码，需核实作者授权状态并记录在 `THIRD_PARTY_NOTICES.md`；(3) 若在原生核心内自行实现轻量级探测 + 流式 NCSD/CIA 封装，则可完全摆脱对 `ctrtool`/`makerom` 源码与二进制的依赖。 |
| `ihaveamac/3DS-rom-tools`（`seeddb.bin`） | 上游仓库**无显式 `LICENSE` 文件**，且文件内容为提取的 3DS Seed 数据 | **高（合规与政策冲突）** | 直接违背 `PLAN.md` 第 1 节“不内置密钥”要求，且无明确再分发授权。**禁止打包进安装包/核心库**，改为支持用户自行在本地指定外部 `seeddb.bin`。 |
| 内置密钥常量（`CMNKEYS`、`KEY_0X2C` 等） | 源自硬件/零售系统密钥常数 | **高（法律/合规审慎项）** | `PLAN.md` 明确要求“不内置或联网获取密钥”。需在 M3 前由项目所有者决定：是从外部本地密钥文件/用户输入加载，还是保留社区工具常规兼容方案（调整 `PLAN.md` 边界声明）。 |

---

## 5. 库化可行性报告

### 5.1 现有组件逐项库化评估

| 组件 | 当前职责 | 可库化评估 | 结论 |
| :--- | :--- | :--- | :--- |
| **`ctrtool.exe`** | 仅用于输出文本报告，供 `.bat` 正则提取 `TitleId`、`TitleVersion`、`Crypto.*None` | **无需引入原版**。原 `ctrtool` 体积大且偏重解包 CLI。探测 CIA/NCSD/NCCH 头部仅需读取数百字节至数 KB 头部结构，完全可在原生核心直接实现，返回结构化 JSON（实现 `core_probe`）。 | **自研替代（推荐）** |
| **`ctrdecrypt`** | 解析 CIA/NCSD/NCCH，AES-CBC 解标题密钥与内容，AES-CTR 流式解密 ExHeader/ExeFS/RomFS，写入中间 `.ncch` | 逻辑清晰（约 700 行 Rust），已经实现 4 MiB 分块流式解密 RomFS。主要障碍：(1) GPL-3.0 许可证冲突；(2) `.unwrap()` panic 风险；(3) 联网获取 seed；(4) 强耦合输出磁盘 `.ncch` 临时文件而非直接流式喂给打包器；(5) 无进度/取消回调。 | **可库化（需重构/洁净重写 + 消除 panic 与联网）** |
| **`dlchelper`** | 枚举 `.ncch` 拼装 `makerom.exe` 参数，解决 Windows `cmd.exe` 命令行长度限制 | 通过 FFI 传入结构化参数后，命令行长度限制不复存在。 | **直接废弃** |
| **`makerom.exe`** | 将多个解密后的 `.ncch` 重新组装为 `.cci`（NCSD）或 `-ignoresign` 的 `.cia`（含 `-dlc` 与 `-ver`） | **直接库化原 C 代码难度较高**：`makerom` 为经典 CLI 程序，内部含全局状态、`fprintf`、`exit()` 及一次性内存/文件操作，改造成可重入、线程安全、支持协同取消与流式进度的 C 库成本较高，且存在 `Project_CTR` 无显式 LICENSE 问题。<br>**替代方案**：在原生核心中直接流式写入 NCSD(`.cci`) 与忽略签名 CIA(`.cia`) 容器（格式结构简单且可边解密边写盘，省去巨型 `.ncch` 临时文件及二次全盘复制，磁盘空间需求减半，速度翻倍）。需在 M3 以合法样本验证与 `makerom v0.18.5` 输出在 Azahar 等目标模拟器中的兼容性。 | **优先流式容器重实现；若遇到复杂 DLC/TMD 边界再评估静态裁剪 `makerom` 核心** |

### 5.2 原生核心语言与构建选型调整建议（对应 `PLAN.md` 第 10 节）

`PLAN.md` 原计划第 2、5 节预设原生核心为 `C/C++ + CMake`，并明确标注“本文未执行源码审计或构建验证……可在 M0 调整”。结合 M0 实测：

- 原仓库已有源码均为 **Rust**（`ctrdecrypt/` 与 `dlchelper/`），无任何 C/C++ 源码；
- 唯一涉及 C/C++ 的 `ctrtool`/`makerom` 均未在仓内包含源码，且其上游无明确开源许可证；
- Rust 原生支持编译为标准 C ABI 动态库（`crate-type = ["cdylib"]` + `extern "C"`），可直接与 Dart `dart:ffi` / `ffigen` 对接，天然拥有内存安全、交叉编译（MSVC / macOS / Linux）和完善的 `aes`/`cbc`/`ctr`/`sha2` 生态，并可消除 `Project_CTR` 的 C 内存安全与 `exit()` 风险。

**M0 推荐方案**：
1. 原生核心优先采用 **Rust (`cdylib` 导出 C ABI)** 编写（或保留 CMake 包装脚本以兼容 Flutter 构建集成），对外严格遵循 `PLAN.md` 第 5 节的 C ABI 草案（`core_probe`、`core_job_create`、`core_job_run`、`core_job_progress`、`core_job_cancel`、`core_job_destroy`、`core_free`）。
2. 为避免每次解密都额外占用一倍硬盘空间生成中间 `.ncch`，`core_job_run` 应采用**单遍/两遍流式管线**：直接从输入 CIA/NCSD 流式解密写入同目录临时 `.tmp` 文件（计算 SHA-256 供验证并更新 TMD 校验字段），完成后原子重命名为目标 `.cci` / `.cia`。
3. 关于密钥与许可证：在进入 M3 前需项目负责人拍板两项决策（见第 7 节阻塞/待确认项）。

---

## 6. M0 环境检查与构建基线记录

在 `D:\cia_cci\decryptor` 执行的工具链实测结果（2026-12-10）：

| 检查项 | 执行命令 / 检查对象 | 结果 | 说明 |
| :--- | :--- | :--- | :--- |
| Rust 工具链 | `rustc --version` / `cargo --version` | **通过** | `rustc 1.91.1 (ed61e7d7e 2025-11-07)`，`cargo 1.91.1 (ea2d97820 2025-10-10)` |
| `dlchelper` 检查 | `cargo check`（`dlchelper/`） | **通过** | `Finished dev profile ... in 1.44s` |
| `ctrdecrypt` 检查 | `cargo check`（`ctrdecrypt/`） | **失败（缺链接器）** | `error: linker link.exe not found`（本机未安装 Visual Studio Build Tools / MSVC C++ 工作负载） |
| C/C++ 与 Flutter 工具链 | `cmake`、`cl`、`clang`、`gcc`、`flutter`、`dart` | **未找到** | 均不在当前 `PATH` 中，也未检测到 VS 安装路径 |
| `ctrtool.exe` 验证 | `.\bin\ctrtool.exe --help` | **可执行** | `CTRTool v1.2.1 (C) jakcron`（Built `05:17:14 Dec 29 2024`） |
| `makerom.exe` 验证 | `.\bin\makerom.exe -help` | **可执行** | `CTR MAKEROM v0.18.5 (C) 3DSGuy 2024`（Built `05:15:38 Dec 29 2024`） |
| `seeddb.bin` 结构校验 | 读取头 4 字节计数与文件长度 | **格式有效** | 文件大小 `59,568` B，记录数 `1861`，精确匹配 `16 + 1861 * 32` |

---

## 7. 阻塞项与进入 M1/M3 前需确认事项

1. **【合规阻塞 - M3 前必须决策】许可证路线选择**：
   - `ctrdecrypt` 原作者 `shijimasoft/ctrdecrypt` 为 **GPL-3.0**。若直接改造复用其代码做 FFI 库，全项目须使用 GPL-3.0；若需维持仓库根目录的 **MIT** 协议，M3 必须按公开格式规范洁净重写，不得保留 GPL-3.0 代码。
2. **【合规阻塞 - M3 前必须决策】密钥与 `seeddb.bin` 策略**：
   - 确认：完全移除 `attohttpc` 联网请求（强制离线）及移除安装包内置 `seeddb.bin`（改为支持外部指定路径）；并确认原 `ctrdecrypt` 硬编码 key constants 的去留方案（外部 keyfile 加载 vs 工具兼容策略调整）。
3. **【环境准备 - M1/M3 前】本地开发工具链**：
   - 本机需安装 **Flutter SDK (stable)** 与 **Visual Studio 2022 Build Tools（含 MSVC C++ 桌面开发与 Windows 10/11 SDK、CMake）**，方可进行 M1 本地编译运行以及 Rust/C ABI 原生库链接测试。
4. **【能力确认】CIA 本体输出默认模式**：
   - 已明确原 `.bat` 将本体 `.cia` 输出为 `.cia`，而 `README.md` 与 `PLAN.md` 均预期“自动模式下本体 `.cia` 优先输出解密 `.cci`”。本报告建议保留“本体 `.cia` -> 解密 `.cci`（自动默认）与保留 `.cia`（可选输出格式）”两种模式，待 M3 真实样本测试通过后开放。
