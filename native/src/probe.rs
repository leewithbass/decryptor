use std::fs::File;
use std::io::{Read, Seek, SeekFrom};
use std::path::Path;

use serde::Serialize;

use crate::crypto::hex_encode_upper;
use crate::error::CoreError;

pub const MEDIA_UNIT_SIZE: u64 = 512;

#[derive(Debug, Clone)]
pub struct NcchHeader {
    pub raw: [u8; 512],
    pub signature: [u8; 256],
    pub ncch_size_units: u32,
    pub title_id_le: [u8; 8],
    pub maker_code: u16,
    pub format_version: u8,
    pub seed_check: [u8; 4],
    pub program_id_le: [u8; 8],
    pub product_code: [u8; 16],
    pub exhdr_hash: [u8; 32],
    pub exhdr_size: u32,
    pub flags: [u8; 8],
    pub plain_offset_units: u32,
    pub plain_size_units: u32,
    pub logo_offset_units: u32,
    pub logo_size_units: u32,
    pub exefs_offset_units: u32,
    pub exefs_size_units: u32,
    pub exefs_hash_size_units: u32,
    pub romfs_offset_units: u32,
    pub romfs_size_units: u32,
    pub romfs_hash_size_units: u32,
    pub exefs_hash: [u8; 32],
    pub romfs_hash: [u8; 32],
}

impl NcchHeader {
    pub fn parse(raw: [u8; 512]) -> Result<Self, CoreError> {
        if &raw[0x100..0x104] != b"NCCH" {
            return Err(CoreError::Format("无效的 NCCH 头部魔数".to_string()));
        }
        let mut signature = [0u8; 256];
        signature.copy_from_slice(&raw[0x000..0x100]);
        let mut title_id_le = [0u8; 8];
        title_id_le.copy_from_slice(&raw[0x108..0x110]);
        let mut seed_check = [0u8; 4];
        seed_check.copy_from_slice(&raw[0x114..0x118]);
        let mut program_id_le = [0u8; 8];
        program_id_le.copy_from_slice(&raw[0x118..0x120]);
        let mut product_code = [0u8; 16];
        product_code.copy_from_slice(&raw[0x150..0x160]);
        let mut exhdr_hash = [0u8; 32];
        exhdr_hash.copy_from_slice(&raw[0x160..0x180]);
        let mut flags = [0u8; 8];
        flags.copy_from_slice(&raw[0x188..0x190]);
        let mut exefs_hash = [0u8; 32];
        exefs_hash.copy_from_slice(&raw[0x1C0..0x1E0]);
        let mut romfs_hash = [0u8; 32];
        romfs_hash.copy_from_slice(&raw[0x1E0..0x200]);

        Ok(Self {
            raw,
            signature,
            ncch_size_units: read_u32_le(&raw, 0x104),
            title_id_le,
            maker_code: read_u16_le(&raw, 0x110),
            format_version: raw[0x112],
            seed_check,
            program_id_le,
            product_code,
            exhdr_hash,
            exhdr_size: read_u32_le(&raw, 0x180),
            flags,
            plain_offset_units: read_u32_le(&raw, 0x190),
            plain_size_units: read_u32_le(&raw, 0x194),
            logo_offset_units: read_u32_le(&raw, 0x198),
            logo_size_units: read_u32_le(&raw, 0x19C),
            exefs_offset_units: read_u32_le(&raw, 0x1A0),
            exefs_size_units: read_u32_le(&raw, 0x1A4),
            exefs_hash_size_units: read_u32_le(&raw, 0x1A8),
            romfs_offset_units: read_u32_le(&raw, 0x1B0),
            romfs_size_units: read_u32_le(&raw, 0x1B4),
            romfs_hash_size_units: read_u32_le(&raw, 0x1B8),
            exefs_hash,
            romfs_hash,
        })
    }

    pub fn is_no_crypto(&self) -> bool {
        (self.flags[7] & 0x04) != 0
    }

    pub fn is_fixed_crypto(&self) -> bool {
        (self.flags[7] & 0x01) != 0
    }

    pub fn uses_seed_crypto(&self) -> bool {
        (self.flags[7] & 0x20) != 0
    }

    pub fn uses_extra_crypto(&self) -> u8 {
        self.flags[3]
    }

    pub fn key_y_orig(&self) -> u128 {
        let mut bytes = [0u8; 16];
        bytes.copy_from_slice(&self.signature[0..16]);
        u128::from_be_bytes(bytes)
    }

    pub fn title_id_be(&self) -> [u8; 8] {
        let mut out = self.title_id_le;
        out.reverse();
        out
    }

    pub fn program_id_be(&self) -> [u8; 8] {
        let mut out = self.program_id_le;
        out.reverse();
        out
    }

    pub fn total_bytes(&self) -> u64 {
        (self.ncch_size_units as u64) * MEDIA_UNIT_SIZE
    }
}

#[derive(Debug, Clone, Copy)]
pub struct NcsdPartitionEntry {
    pub offset_units: u32,
    pub size_units: u32,
}

#[derive(Debug, Clone)]
pub struct NcsdHeader {
    pub media_size_units: u32,
    pub title_id_le: [u8; 8],
    pub partitions: [NcsdPartitionEntry; 8],
    pub flags: [u8; 8],
}

impl NcsdHeader {
    pub fn parse(raw: &[u8; 512]) -> Result<Self, CoreError> {
        if &raw[0x100..0x104] != b"NCSD" {
            return Err(CoreError::Format("无效的 NCSD 头部魔数".to_string()));
        }
        let mut title_id_le = [0u8; 8];
        title_id_le.copy_from_slice(&raw[0x108..0x110]);
        let mut partitions = [NcsdPartitionEntry {
            offset_units: 0,
            size_units: 0,
        }; 8];
        for (i, entry) in partitions.iter_mut().enumerate() {
            let base = 0x120 + i * 8;
            entry.offset_units = read_u32_le(raw, base);
            entry.size_units = read_u32_le(raw, base + 4);
        }
        let mut flags = [0u8; 8];
        flags.copy_from_slice(&raw[0x188..0x190]);

        Ok(Self {
            media_size_units: read_u32_le(raw, 0x104),
            title_id_le,
            partitions,
            flags,
        })
    }

    pub fn title_id_be(&self) -> [u8; 8] {
        let mut out = self.title_id_le;
        out.reverse();
        out
    }
}

#[derive(Debug, Clone)]
pub struct CiaHeader {
    pub header_size: u32,
    pub type_: u16,
    pub version: u16,
    pub cert_chain_size: u32,
    pub tik_size: u32,
    pub tmd_size: u32,
    pub meta_size: u32,
    pub content_size: u64,
}

impl CiaHeader {
    pub fn parse(raw: &[u8; 32]) -> Result<Self, CoreError> {
        let header_size = read_u32_le(raw, 0x00);
        let type_ = read_u16_le(raw, 0x04);
        let version = read_u16_le(raw, 0x06);
        if !(0x20..=0x10000).contains(&header_size) || version != 0 || (type_ != 0 && type_ != 0xFFFF)
        {
            return Err(CoreError::Format("无效的 CIA 文件头".to_string()));
        }
        Ok(Self {
            header_size,
            type_,
            version,
            cert_chain_size: read_u32_le(raw, 0x08),
            tik_size: read_u32_le(raw, 0x0C),
            tmd_size: read_u32_le(raw, 0x10),
            meta_size: read_u32_le(raw, 0x14),
            content_size: read_u64_le(raw, 0x18),
        })
    }

    pub fn cert_offset(&self) -> u64 {
        align64(self.header_size as u64)
    }

    pub fn tik_offset(&self) -> u64 {
        align64(self.cert_offset() + self.cert_chain_size as u64)
    }

    pub fn tmd_offset(&self) -> u64 {
        align64(self.tik_offset() + self.tik_size as u64)
    }

    pub fn content_offset(&self) -> u64 {
        align64(self.tmd_offset() + self.tmd_size as u64)
    }
}

#[derive(Debug, Clone)]
pub struct CiaContentChunk {
    pub content_id: u32,
    pub index: u16,
    pub ctype: u16,
    pub size: u64,
    pub sha256: [u8; 32],
}

impl CiaContentChunk {
    pub fn parse(raw: &[u8]) -> Result<Self, CoreError> {
        if raw.len() < 48 {
            return Err(CoreError::Format("TMD ContentChunk 记录长度不足".to_string()));
        }
        let mut sha256 = [0u8; 32];
        sha256.copy_from_slice(&raw[16..48]);
        Ok(Self {
            content_id: read_u32_be(raw, 0),
            index: read_u16_be(raw, 4),
            ctype: read_u16_be(raw, 6),
            size: read_u64_be(raw, 8),
            sha256,
        })
    }

    pub fn is_encrypted(&self) -> bool {
        (self.ctype & 0x0001) != 0
    }
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ProbeInfo {
    pub is_valid: bool,
    pub container_format: String,
    pub title_kind: String,
    pub title_id: String,
    pub version: String,
    pub encryption: String,
    pub size_bytes: u64,
    pub partition_count: u32,
    pub uses_seed_crypto: bool,
    pub error_reason: Option<String>,
}

impl ProbeInfo {
    fn invalid(size_bytes: u64, container_format: &str, reason: impl Into<String>) -> Self {
        Self {
            is_valid: false,
            container_format: container_format.to_string(),
            title_kind: "unknown".to_string(),
            title_id: "未知".to_string(),
            version: "未知".to_string(),
            encryption: "unknown".to_string(),
            size_bytes,
            partition_count: 0,
            uses_seed_crypto: false,
            error_reason: Some(reason.into()),
        }
    }
}

pub fn probe_file(path: &Path) -> ProbeInfo {
    let mut file = match File::open(path) {
        Ok(f) => f,
        Err(e) => return ProbeInfo::invalid(0, "unknown", format!("无法打开文件：{e}")),
    };
    let size_bytes = match file.metadata() {
        Ok(m) => m.len(),
        Err(e) => return ProbeInfo::invalid(0, "unknown", format!("无法获取文件大小：{e}")),
    };
    if size_bytes < 32 {
        return ProbeInfo::invalid(size_bytes, "unknown", "文件过小或已截断（不足 32 字节）");
    }

    let mut head = [0u8; 512];
    let head_len = size_bytes.min(512) as usize;
    if let Err(e) = file.read_exact(&mut head[..head_len]) {
        return ProbeInfo::invalid(size_bytes, "unknown", format!("读取文件头失败：{e}"));
    }

    if head_len == 512 {
        if &head[0x100..0x104] == b"NCSD" {
            return probe_ncsd(&mut file, &head, size_bytes);
        }
        if &head[0x100..0x104] == b"NCCH" {
            return probe_single_ncch(&head, size_bytes);
        }
    }

    let mut hdr32 = [0u8; 32];
    hdr32.copy_from_slice(&head[0..32]);
    if let Ok(cia_hdr) = CiaHeader::parse(&hdr32) {
        return probe_cia(&mut file, &cia_hdr, size_bytes);
    }

    ProbeInfo::invalid(
        size_bytes,
        "unknown",
        "文件头无效或不是受支持的 CIA / NCSD / NCCH 格式",
    )
}

fn probe_ncsd(file: &mut File, head: &[u8; 512], size_bytes: u64) -> ProbeInfo {
    let ncsd = match NcsdHeader::parse(head) {
        Ok(h) => h,
        Err(e) => return ProbeInfo::invalid(size_bytes, "ncsd", e.message()),
    };

    let mut title_id_be = ncsd.title_id_be();
    let mut title_id = if title_id_be.iter().all(|&b| b == 0) {
        "未知".to_string()
    } else {
        hex_encode_upper(&title_id_be)
    };

    let p0 = ncsd.partitions[0];
    if p0.offset_units == 0 || p0.size_units == 0 {
        return ProbeInfo::invalid(size_bytes, "ncsd", "NCSD 主分区偏移无效或头部损坏");
    }

    let part0_offset = (p0.offset_units as u64) * MEDIA_UNIT_SIZE;
    let part0_end = part0_offset.saturating_add((p0.size_units as u64) * MEDIA_UNIT_SIZE);
    if part0_offset + 512 > size_bytes {
        return ProbeInfo::invalid(size_bytes, "ncsd", "NCSD 文件已截断（主分区超出文件末尾）");
    }

    let mut ncch_raw = [0u8; 512];
    if file.seek(SeekFrom::Start(part0_offset)).is_err() || file.read_exact(&mut ncch_raw).is_err() {
        return ProbeInfo::invalid(size_bytes, "ncsd", "读取 NCSD 主分区 NCCH 头部失败");
    }
    let ncch = match NcchHeader::parse(ncch_raw) {
        Ok(n) => n,
        Err(e) => return ProbeInfo::invalid(size_bytes, "ncsd", e.message()),
    };

    if title_id == "未知" {
        title_id_be = ncch.program_id_be();
        if !title_id_be.iter().all(|&b| b == 0) {
            title_id = hex_encode_upper(&title_id_be);
        }
    }

    let mut partition_count = 0u32;
    let mut any_encrypted = false;
    let mut any_seed = false;
    for entry in ncsd.partitions {
        if entry.offset_units == 0 || entry.size_units == 0 {
            continue;
        }
        let off = (entry.offset_units as u64) * MEDIA_UNIT_SIZE;
        let end = off.saturating_add((entry.size_units as u64) * MEDIA_UNIT_SIZE);
        if end > size_bytes {
            return ProbeInfo::invalid(size_bytes, "ncsd", "NCSD 分区数据不完整（文件可能截断）");
        }
        partition_count += 1;
        let mut p_raw = [0u8; 512];
        if file.seek(SeekFrom::Start(off)).is_ok() && file.read_exact(&mut p_raw).is_ok() {
            if let Ok(p_ncch) = NcchHeader::parse(p_raw) {
                if !p_ncch.is_no_crypto() {
                    any_encrypted = true;
                }
                if p_ncch.uses_seed_crypto() {
                    any_seed = true;
                }
            }
        }
    }

    if part0_end > size_bytes {
        return ProbeInfo::invalid(size_bytes, "ncsd", "NCSD 主分区数据不完整（文件可能截断）");
    }

    ProbeInfo {
        is_valid: true,
        container_format: "ncsd".to_string(),
        title_kind: classify_title_id(&title_id).to_string(),
        title_id,
        version: "v0".to_string(),
        encryption: if any_encrypted {
            "encrypted".to_string()
        } else {
            "decrypted".to_string()
        },
        size_bytes,
        partition_count,
        uses_seed_crypto: any_seed,
        error_reason: None,
    }
}

fn probe_single_ncch(head: &[u8; 512], size_bytes: u64) -> ProbeInfo {
    let ncch = match NcchHeader::parse(*head) {
        Ok(n) => n,
        Err(e) => return ProbeInfo::invalid(size_bytes, "ncch", e.message()),
    };
    let prog = ncch.program_id_be();
    let tid = ncch.title_id_be();
    let chosen = if !prog.iter().all(|&b| b == 0) { prog } else { tid };
    let title_id = if chosen.iter().all(|&b| b == 0) {
        "未知".to_string()
    } else {
        hex_encode_upper(&chosen)
    };

    if ncch.total_bytes() > 0 && size_bytes < ncch.total_bytes() {
        return ProbeInfo::invalid(size_bytes, "ncch", "NCCH 文件已截断");
    }

    ProbeInfo {
        is_valid: true,
        container_format: "ncch".to_string(),
        title_kind: classify_title_id(&title_id).to_string(),
        title_id,
        version: "v0".to_string(),
        encryption: if ncch.is_no_crypto() {
            "decrypted".to_string()
        } else {
            "encrypted".to_string()
        },
        size_bytes,
        partition_count: 1,
        uses_seed_crypto: ncch.uses_seed_crypto(),
        error_reason: None,
    }
}

fn probe_cia(file: &mut File, hdr: &CiaHeader, size_bytes: u64) -> ProbeInfo {
    let tik_off = hdr.tik_offset();
    let tmd_off = hdr.tmd_offset();
    let content_off = hdr.content_offset();

    if hdr.tmd_size < 0xB04 + 48 || content_off > size_bytes {
        return ProbeInfo::invalid(
            size_bytes,
            "cia",
            "CIA 头部或内容长度与文件大小不匹配（可能截断或损坏）",
        );
    }

    let mut title_id = "未知".to_string();
    if hdr.tik_size >= 0x1E4 {
        let mut tid_buf = [0u8; 8];
        if file.seek(SeekFrom::Start(tik_off + 0x140 + 0x9C)).is_ok()
            && file.read_exact(&mut tid_buf).is_ok()
            && !tid_buf.iter().all(|&b| b == 0)
        {
            title_id = hex_encode_upper(&tid_buf);
        }
    }

    let mut tmd_head = [0u8; 0x200];
    if file.seek(SeekFrom::Start(tmd_off)).is_err() || file.read_exact(&mut tmd_head).is_err() {
        return ProbeInfo::invalid(size_bytes, "cia", "读取 CIA TMD 头部失败");
    }
    if title_id == "未知" {
        let tmd_tid = &tmd_head[0x18C..0x194];
        if !tmd_tid.iter().all(|&b| b == 0) {
            title_id = hex_encode_upper(tmd_tid);
        }
    }

    let title_version = read_u16_be(&tmd_head, 0x1DC);
    let content_count = read_u16_be(&tmd_head, 0x1DE);
    let required_tmd = 0xB04u32.saturating_add((content_count as u32) * 48);
    if content_count == 0 || hdr.tmd_size < required_tmd {
        return ProbeInfo::invalid(size_bytes, "cia", "CIA TMD 内容表无效或截断");
    }

    let (encryption, uses_seed) = match inspect_cia_contents(file, hdr, size_bytes, content_count) {
        Ok(contents) => contents,
        Err(e) => return ProbeInfo::invalid(size_bytes, "cia", e.message()),
    };

    ProbeInfo {
        is_valid: true,
        container_format: "cia".to_string(),
        title_kind: classify_title_id(&title_id).to_string(),
        title_id,
        version: format!("v{title_version}"),
        encryption: encryption.to_string(),
        size_bytes,
        partition_count: content_count as u32,
        uses_seed_crypto: uses_seed,
        error_reason: None,
    }
}

fn inspect_cia_contents(
    file: &mut File,
    hdr: &CiaHeader,
    size_bytes: u64,
    content_count: u16,
) -> Result<(&'static str, bool), CoreError> {
    let mut bitmap = [0u8; 0x2000];
    if hdr.header_size >= 0x2020 {
        file.seek(SeekFrom::Start(0x20))?;
        file.read_exact(&mut bitmap)?;
    }
    let has_index = bitmap.iter().any(|&byte| byte != 0);

    let mut records = vec![0u8; usize::from(content_count) * 48];
    file.seek(SeekFrom::Start(hdr.tmd_offset() + 0xB04))?;
    file.read_exact(&mut records)?;

    let content_start = hdr.content_offset();
    let mut content_end = content_start;
    let mut next_offset = content_start;
    let mut present_count = 0;
    let mut encrypted = false;
    let mut unknown = false;
    let mut uses_seed = false;
    for raw in records.chunks_exact(48) {
        let chunk = CiaContentChunk::parse(raw)?;
        let index = usize::from(chunk.index);
        if has_index && bitmap[index / 8] & (0x80 >> (index % 8)) == 0 {
            continue;
        }
        content_end = next_offset
            .checked_add(chunk.size)
            .filter(|&end| end <= size_bytes)
            .ok_or_else(|| CoreError::Format(format!("CIA 内容分区 {} 超出文件末尾", chunk.index)))?;
        present_count += 1;
        if chunk.is_encrypted() {
            encrypted = true;
        } else if chunk.size >= 512 {
            let mut ncch_raw = [0u8; 512];
            file.seek(SeekFrom::Start(next_offset))?;
            file.read_exact(&mut ncch_raw)?;
            if let Ok(ncch) = NcchHeader::parse(ncch_raw) {
                encrypted |= !ncch.is_no_crypto();
                uses_seed |= ncch.uses_seed_crypto();
            } else {
                unknown = true;
            }
        } else {
            unknown = true;
        }
        next_offset = align64(content_end);
    }

    // Older packages can retain a stale aggregate length after replacing contents.
    if hdr.content_size > size_bytes - content_start {
        let ends_at_eof = if hdr.meta_size == 0 {
            content_end == size_bytes || next_offset == size_bytes
        } else {
            next_offset.checked_add(u64::from(hdr.meta_size)) == Some(size_bytes)
        };
        if present_count != content_count || content_end == content_start || !ends_at_eof {
            return Err(CoreError::Format("CIA 内容长度与文件大小不匹配（可能截断或损坏）".into()));
        }
    }

    let encryption = if encrypted {
        "encrypted"
    } else if unknown || present_count == 0 {
        "unknown"
    } else {
        "decrypted"
    };
    Ok((encryption, uses_seed))
}

pub fn classify_title_id(title_id: &str) -> &'static str {
    let upper = title_id.to_ascii_uppercase();
    if upper.starts_with("00040000") {
        "base"
    } else if upper.starts_with("0004000E") {
        "update"
    } else if upper.starts_with("0004008C") {
        "dlc"
    } else {
        "unknown"
    }
}

pub fn align64(x: u64) -> u64 {
    (x + 63) & !63
}

pub fn read_u16_le(b: &[u8], off: usize) -> u16 {
    u16::from_le_bytes([b[off], b[off + 1]])
}

pub fn read_u32_le(b: &[u8], off: usize) -> u32 {
    u32::from_le_bytes([b[off], b[off + 1], b[off + 2], b[off + 3]])
}

pub fn read_u64_le(b: &[u8], off: usize) -> u64 {
    u64::from_le_bytes([
        b[off],
        b[off + 1],
        b[off + 2],
        b[off + 3],
        b[off + 4],
        b[off + 5],
        b[off + 6],
        b[off + 7],
    ])
}

pub fn read_u16_be(b: &[u8], off: usize) -> u16 {
    u16::from_be_bytes([b[off], b[off + 1]])
}

pub fn read_u32_be(b: &[u8], off: usize) -> u32 {
    u32::from_be_bytes([b[off], b[off + 1], b[off + 2], b[off + 3]])
}

pub fn read_u64_be(b: &[u8], off: usize) -> u64 {
    u64::from_be_bytes([
        b[off],
        b[off + 1],
        b[off + 2],
        b[off + 3],
        b[off + 4],
        b[off + 5],
        b[off + 6],
        b[off + 7],
    ])
}
