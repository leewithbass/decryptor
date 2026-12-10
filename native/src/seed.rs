use std::collections::HashMap;
use std::fs::File;
use std::io::{Read, Seek, SeekFrom};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::Duration;

use sha2::{Digest, Sha256};

use crate::crypto::hex_encode_lower;
use crate::error::CoreError;

const SEED_COUNTRIES: [&str; 7] = ["JP", "US", "GB", "KR", "TW", "AU", "NZ"];

pub struct SeedResolver {
    seeds: HashMap<[u8; 8], [u8; 16]>,
    allow_online_fallback: bool,
}

impl SeedResolver {
    pub fn load(explicit_seeddb: Option<&str>, allow_online_fallback: bool) -> Self {
        let mut seeds = HashMap::new();
        for candidate in candidate_seeddb_paths(explicit_seeddb) {
            if candidate.is_file() {
                if let Ok(loaded) = parse_seeddb_file(&candidate) {
                    if !loaded.is_empty() {
                        seeds = loaded;
                        break;
                    }
                }
            }
        }
        Self {
            seeds,
            allow_online_fallback,
        }
    }

    pub fn resolve_seed_key_y(
        &mut self,
        orig_key_y: u128,
        title_id_be: &[u8; 8],
        seed_check: &[u8; 4],
        cancelled: &AtomicBool,
    ) -> Result<u128, CoreError> {
        if let Some(seed) = self.seeds.get(title_id_be).copied() {
            if verify_seed(title_id_be, &seed, seed_check) {
                return Ok(derive_seed_key_y(orig_key_y, &seed));
            }
        }

        if self.allow_online_fallback {
            if let Some(seed) = fetch_seed_online(title_id_be, cancelled)? {
                if verify_seed(title_id_be, &seed, seed_check) {
                    self.seeds.insert(*title_id_be, seed);
                    return Ok(derive_seed_key_y(orig_key_y, &seed));
                }
            }
        }

        Err(CoreError::Crypto(format!(
            "未找到 Title {} 匹配的 Seed（SeedCrypto 校验失败）",
            hex_encode_lower(title_id_be).to_uppercase()
        )))
    }
}

fn candidate_seeddb_paths(explicit_seeddb: Option<&str>) -> Vec<PathBuf> {
    let mut out = Vec::new();
    if let Some(path) = explicit_seeddb.map(str::trim).filter(|s| !s.is_empty()) {
        out.push(PathBuf::from(path));
    }

    if let Ok(exe) = std::env::current_exe() {
        if let Some(dir) = exe.parent() {
            out.push(dir.join("seeddb.bin"));
            out.push(dir.join("assets").join("seeddb.bin"));
            out.push(dir.join("data").join("seeddb.bin"));
        }
    }

    if let Ok(cwd) = std::env::current_dir() {
        out.push(cwd.join("seeddb.bin"));
        out.push(cwd.join("assets").join("seeddb.bin"));
    }

    out
}

fn parse_seeddb_file(path: &Path) -> Result<HashMap<[u8; 8], [u8; 16]>, CoreError> {
    let mut file = File::open(path)?;
    let file_len = file.metadata()?.len();
    if file_len < 16 {
        return Err(CoreError::Format("seeddb.bin 文件头不完整".to_string()));
    }

    let mut count_buf = [0u8; 4];
    file.read_exact(&mut count_buf)?;
    let count = u32::from_le_bytes(count_buf) as u64;

    let required_bytes = 16u64
        .checked_add(count.saturating_mul(32))
        .ok_or_else(|| CoreError::Format("seeddb.bin 记录数溢出".to_string()))?;
    if file_len < required_bytes {
        return Err(CoreError::Format("seeddb.bin 文件长度与头计数不匹配".to_string()));
    }

    file.seek(SeekFrom::Start(16))?;
    let mut map = HashMap::with_capacity(count as usize);
    let mut entry_buf = [0u8; 32];
    for _ in 0..count {
        file.read_exact(&mut entry_buf)?;
        let mut tid_be = [0u8; 8];
        for i in 0..8 {
            tid_be[i] = entry_buf[7 - i];
        }
        let mut seed = [0u8; 16];
        seed.copy_from_slice(&entry_buf[8..24]);
        map.insert(tid_be, seed);
    }
    Ok(map)
}

fn verify_seed(title_id_be: &[u8; 8], seed: &[u8; 16], seed_check: &[u8; 4]) -> bool {
    let mut tid_le = *title_id_be;
    tid_le.reverse();
    let mut hasher = Sha256::new();
    hasher.update(seed);
    hasher.update(tid_le);
    let digest = hasher.finalize();
    digest[0..4] == seed_check[..]
}

fn derive_seed_key_y(orig_key_y: u128, seed: &[u8; 16]) -> u128 {
    let mut hasher = Sha256::new();
    hasher.update(orig_key_y.to_be_bytes());
    hasher.update(seed);
    let digest = hasher.finalize();
    let mut key_bytes = [0u8; 16];
    key_bytes.copy_from_slice(&digest[0..16]);
    u128::from_be_bytes(key_bytes)
}

fn fetch_seed_online(
    title_id_be: &[u8; 8],
    cancelled: &AtomicBool,
) -> Result<Option<[u8; 16]>, CoreError> {
    let tls = native_tls::TlsConnector::builder()
        .danger_accept_invalid_certs(true)
        .build()
        .map_err(|e| CoreError::Crypto(format!("TLS 初始化失败：{e}")))?;
    let agent = ureq::AgentBuilder::new()
        .timeout(Duration::from_secs(6))
        .tls_connector(std::sync::Arc::new(tls))
        .build();

    let tid_hex = hex_encode_lower(title_id_be);
    for country in SEED_COUNTRIES {
        if cancelled.load(Ordering::Acquire) {
            return Err(CoreError::Cancelled);
        }
        let url = format!(
            "https://kagiya-ctr.cdn.nintendo.net/title/0x{tid_hex}/ext_key?country={country}"
        );
        if let Ok(resp) = agent.get(&url).call() {
            if resp.status() == 200 {
                let mut buf = [0u8; 16];
                if resp.into_reader().read_exact(&mut buf).is_ok() {
                    return Ok(Some(buf));
                }
            }
        }
    }
    Ok(None)
}
