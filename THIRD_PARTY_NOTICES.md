# Third-Party Notices

This project is being migrated from the original `Batch CIA CCI Decryptor` workflow to a native desktop GUI. Below is the M0 audit inventory of upstream repositories, bundled binaries, and third-party crates currently present or referenced in this repository.

> **Status**: Draft audit baseline (M0). Upstream commit SHAs and final redistribution choices for M3+ are still pending confirmation as noted in [`docs/M0-audit-report.md`](docs/M0-audit-report.md).

## 1. Upstream Tools & Data Referenced by the Original Project

| Component | Repository / Author | Current Repo Location | License Status | Notes |
| :--- | :--- | :--- | :--- | :--- |
| `Batch CIA CCI Decryptor` | `rcyggdra/decryptor` (forked in `leewithbass/decryptor`), based on `Batch CIA 3DS Decryptor` by `matiffeder` (`matiffeder/3DS-stuff`) | Root scripts & `LICENSE` | MIT License (`Copyright (c) 2025 rcyggdra`) | Original batch scripts audited in M0; will not be executed at runtime in the GUI release. |
| `ctrdecrypt` | `shijimasoft/ctrdecrypt` & `R-YaTian/ctrdecrypt` | `ctrdecrypt/`, `bin/ctrdecrypt.exe` | **GPL-3.0** (`shijimasoft/ctrdecrypt`) | Repo currently contains modified Rust source without upstream `LICENSE` notice. License compatibility (GPL-3.0 vs clean-room MIT rewrite) must be resolved before M3. |
| `dlchelper` | `R-YaTian/3DS-Converters` (`dlchelper`) | `dlchelper/`, `bin/dlchelper.exe` | MIT ecosystem (no explicit LICENSE file in subdir) | CLI wrapper around `makerom.exe`; obsolete once native core uses FFI. |
| `CTRTool` (`v1.2.1`) | `3DSGuy/Project_CTR` | `bin/ctrtool.exe` | **No explicit LICENSE file upstream** (commonly packaged as MIT by distributions) | Prebuilt binary only; no source in repo. Not to be redistributed as CLI wrapper in final GUI core. |
| `MakeROM` (`v0.18.5`) | `3DSGuy/Project_CTR` | `bin/makerom.exe` | **No explicit LICENSE file upstream** (commonly packaged as MIT by distributions) | Prebuilt binary only; no source in repo. Not to be redistributed as CLI wrapper in final GUI core. |
| `seeddb.bin` | `ihaveamac/3DS-rom-tools` (`seeddb`) | `bin/seeddb.bin` | **No explicit LICENSE file upstream** | Contains 3DS cryptographic seed data; excluded from final GUI distribution per `PLAN.md` offline/no-embedded-keys policy. |

## 2. Active GUI & Native Core (`native/Cargo.toml`, Clean-Room MIT)

`native/` (`decryptor_core`) is a clean-room MIT reimplementation of 3DS NCSD/NCCH/CIA probing, streaming decryption, and container assembly without GPL-3.0 `ctrdecrypt` code or `Project_CTR` CLI binaries:

- `aes` `0.8.4` — MIT OR Apache-2.0
- `cbc` `0.1.2` — MIT OR Apache-2.0
- `ctr` `0.9.2` — MIT OR Apache-2.0
- `cipher` `0.4.4` — MIT OR Apache-2.0
- `block-padding` `0.3.3` — MIT OR Apache-2.0
- `sha2` `0.10.9` — MIT OR Apache-2.0
- `serde` / `serde_json` `1.0` — MIT OR Apache-2.0
- `ureq` `2.12` — MIT OR Apache-2.0
- `native-tls` `0.2` — MIT OR Apache-2.0

## 3. Legacy Reference Crates (`ctrdecrypt/Cargo.toml`)

- `hex` `0.4.3` — MIT OR Apache-2.0
- `hex-literal` `0.3.3` — MIT OR Apache-2.0
- `aes` `0.8.4` — MIT OR Apache-2.0
- `cbc` `0.1.2` — MIT OR Apache-2.0
- `ctr` `0.9.2` — MIT OR Apache-2.0
- `block-padding` `0.3.3` — MIT OR Apache-2.0
- `sha256` `1.4.0` — MIT OR Apache-2.0
- `byteorder` `1.5.0` — Unlicense OR MIT
- `log` `0.4.26` — MIT OR Apache-2.0
- `env_logger` `0.11.6` — MIT OR Apache-2.0
- `attohttpc` `0.28.0` — MPL-2.0 *(flagged for removal in M3 to enforce offline-only operation)*
