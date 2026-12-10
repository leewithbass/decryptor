use std::fs::{self, File};
use std::io::{Read, Seek, SeekFrom, Write};
use std::path::{Path, PathBuf};
use std::sync::atomic::Ordering;

use crate::crypto::{aes128_cbc_decrypt_in_place, sha256_bytes, COMMON_KEYS};
use crate::error::CoreError;
use crate::ncch::{
    stream_decrypt_ncch, CiaContentSource, PlainSliceSource, ProgressContext, CHUNK_SIZE,
};
use crate::probe::{
    align64, read_u16_be, CiaContentChunk, CiaHeader, NcsdHeader, MEDIA_UNIT_SIZE,
};
use crate::seed::SeedResolver;

const NCSD_DATA_OFFSET: u64 = 0x4000; // 16 KiB header matching makerom -f cci

pub struct TempOutputGuard {
    temp_path: PathBuf,
    committed: bool,
}

impl TempOutputGuard {
    pub fn new(target_path: &Path) -> Result<Self, CoreError> {
        let parent = target_path
            .parent()
            .ok_or_else(|| CoreError::InvalidArg("无效的输出文件路径".to_string()))?;
        if !parent.exists() {
            fs::create_dir_all(parent)?;
        }
        let file_name = target_path
            .file_name()
            .and_then(|s| s.to_str())
            .ok_or_else(|| CoreError::InvalidArg("无效的输出文件名".to_string()))?;
        let nonce = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map(|d| d.as_nanos())
            .unwrap_or(0);
        let temp_name = format!(".{file_name}.tmp.{}.{nonce}", std::process::id());
        Ok(Self {
            temp_path: parent.join(temp_name),
            committed: false,
        })
    }

    pub fn temp_path(&self) -> &Path {
        &self.temp_path
    }

    pub fn commit(mut self, target_path: &Path) -> Result<(), CoreError> {
        if target_path.exists() {
            return Err(CoreError::OutputExists(format!(
                "输出文件已存在，未覆盖：{}",
                target_path.display()
            )));
        }
        fs::rename(&self.temp_path, target_path)?;
        self.committed = true;
        Ok(())
    }
}

impl Drop for TempOutputGuard {
    fn drop(&mut self) {
        if !self.committed && self.temp_path.exists() {
            let _ = fs::remove_file(&self.temp_path);
        }
    }
}

pub fn convert_ncsd_to_cci(
    input_path: &Path,
    output_path: &Path,
    seed_resolver: &mut SeedResolver,
    verify_hashes: bool,
    progress: &ProgressContext<'_>,
    total_work_bytes: &std::sync::atomic::AtomicU64,
) -> Result<(u64, String), CoreError> {
    let mut in_file = File::open(input_path)?;
    let mut head = [0u8; 512];
    in_file.read_exact(&mut head)?;
    let ncsd = NcsdHeader::parse(&head)?;

    let total_input_bytes: u64 = ncsd
        .partitions
        .iter()
        .map(|p| (p.size_units as u64) * MEDIA_UNIT_SIZE)
        .sum();
    total_work_bytes.store(total_input_bytes.max(1), Ordering::Release);

    let guard = TempOutputGuard::new(output_path)?;
    let mut out_file = File::create(guard.temp_path())?;
    out_file.write_all(&vec![0u8; NCSD_DATA_OFFSET as usize])?;

    let mut out_entries = [(0u32, 0u32, [0u8; 8]); 8];
    let mut current_offset = NCSD_DATA_OFFSET;
    let fallback_tid = Some(ncsd.title_id_be());

    for (idx, part) in ncsd.partitions.iter().enumerate() {
        if part.offset_units == 0 || part.size_units == 0 {
            continue;
        }
        let part_offset = (part.offset_units as u64) * MEDIA_UNIT_SIZE;
        let mut source = PlainSliceSource::new(&mut in_file, part_offset);
        let info = stream_decrypt_ncch(
            &mut source,
            &mut out_file,
            seed_resolver,
            fallback_tid,
            verify_hashes,
            progress,
        )?;
        let pad = align_up_diff(info.bytes_written, MEDIA_UNIT_SIZE);
        if pad > 0 {
            out_file.write_all(&vec![0u8; pad as usize])?;
        }
        let total_part_bytes = info.bytes_written + pad;
        out_entries[idx] = (
            (current_offset / MEDIA_UNIT_SIZE) as u32,
            (total_part_bytes / MEDIA_UNIT_SIZE) as u32,
            info.title_id_le,
        );
        current_offset += total_part_bytes;
    }

    write_ncsd_header(
        &mut out_file,
        current_offset,
        ncsd.title_id_le,
        ncsd.flags,
        &out_entries,
    )?;
    out_file.sync_all()?;
    drop(out_file);

    guard.commit(output_path)?;
    Ok((current_offset, format!("已写入解密 CCI（{} 字节）", current_offset)))
}

pub fn convert_cia_to_cci(
    input_path: &Path,
    output_path: &Path,
    seed_resolver: &mut SeedResolver,
    verify_hashes: bool,
    progress: &ProgressContext<'_>,
    total_work_bytes: &std::sync::atomic::AtomicU64,
) -> Result<(u64, String), CoreError> {
    let mut in_file = File::open(input_path)?;
    let (cia_hdr, _cert, tik, tmd, _meta) = read_cia_metadata(&mut in_file)?;
    let (title_id_be, title_key) = extract_cia_title_key(&tik)?;
    let chunks = parse_tmd_chunks(&tmd)?;

    let total_input_bytes: u64 = chunks.iter().map(|c| c.size).sum();
    total_work_bytes.store(total_input_bytes.max(1), Ordering::Release);

    let guard = TempOutputGuard::new(output_path)?;
    let mut out_file = File::create(guard.temp_path())?;
    out_file.write_all(&vec![0u8; NCSD_DATA_OFFSET as usize])?;

    let mut out_entries = [(0u32, 0u32, [0u8; 8]); 8];
    let mut current_offset = NCSD_DATA_OFFSET;
    let mut next_content_off = cia_hdr.content_offset();
    let mut ncsd_title_id_le = title_id_be;
    ncsd_title_id_le.reverse();

    for (idx, chunk) in chunks.iter().enumerate() {
        let aligned_len = align64(chunk.size);
        if idx < 8 {
            let mut source = CiaContentSource::new(
                &mut in_file,
                next_content_off,
                chunk.index,
                chunk.is_encrypted(),
                title_key,
            );
            let info = stream_decrypt_ncch(
                &mut source,
                &mut out_file,
                seed_resolver,
                Some(title_id_be),
                verify_hashes,
                progress,
            )?;
            let pad = align_up_diff(info.bytes_written, MEDIA_UNIT_SIZE);
            if pad > 0 {
                out_file.write_all(&vec![0u8; pad as usize])?;
            }
            let total_part_bytes = info.bytes_written + pad;
            out_entries[idx] = (
                (current_offset / MEDIA_UNIT_SIZE) as u32,
                (total_part_bytes / MEDIA_UNIT_SIZE) as u32,
                info.title_id_le,
            );
            current_offset += total_part_bytes;
        }
        next_content_off += aligned_len;
    }

    let default_flags = [0x00, 0x00, 0x00, 0x02, 0x01, 0x01, 0x00, 0x00];
    write_ncsd_header(
        &mut out_file,
        current_offset,
        ncsd_title_id_le,
        default_flags,
        &out_entries,
    )?;
    out_file.sync_all()?;
    drop(out_file);

    guard.commit(output_path)?;
    Ok((
        current_offset,
        format!("已将 CIA 本体转换为解密 CCI（{} 字节）", current_offset),
    ))
}

pub fn convert_cia_to_cia(
    input_path: &Path,
    output_path: &Path,
    seed_resolver: &mut SeedResolver,
    verify_hashes: bool,
    progress: &ProgressContext<'_>,
    total_work_bytes: &std::sync::atomic::AtomicU64,
) -> Result<(u64, String), CoreError> {
    let mut in_file = File::open(input_path)?;
    let (cia_hdr, cert, tik, mut tmd, meta) = read_cia_metadata(&mut in_file)?;
    let (title_id_be, title_key) = extract_cia_title_key(&tik)?;
    let chunks = parse_tmd_chunks(&tmd)?;

    let total_input_bytes: u64 = chunks.iter().map(|c| c.size).sum();
    total_work_bytes.store(total_input_bytes.max(1), Ordering::Release);

    let guard = TempOutputGuard::new(output_path)?;
    let mut out_file = File::create(guard.temp_path())?;

    // Write CIA header + CertChain + Ticket + TMD placeholder
    let hdr_aligned = align64(cia_hdr.header_size as u64);
    let cert_aligned = align64(cert.len() as u64);
    let tik_aligned = align64(tik.len() as u64);
    let tmd_aligned = align64(tmd.len() as u64);

    let tmd_write_offset = hdr_aligned + cert_aligned + tik_aligned;
    let content_start_offset = tmd_write_offset + tmd_aligned;

    out_file.write_all(&vec![0u8; content_start_offset as usize])?;
    out_file.seek(SeekFrom::Start(hdr_aligned))?;
    out_file.write_all(&cert)?;
    out_file.seek(SeekFrom::Start(hdr_aligned + cert_aligned))?;
    out_file.write_all(&tik)?;
    out_file.seek(SeekFrom::Start(content_start_offset))?;

    let mut next_in_off = cia_hdr.content_offset();
    let mut total_out_content_size: u64 = 0;

    for (idx, chunk) in chunks.iter().enumerate() {
        let mut source = CiaContentSource::new(
            &mut in_file,
            next_in_off,
            chunk.index,
            chunk.is_encrypted(),
            title_key,
        );
        let info = stream_decrypt_ncch(
            &mut source,
            &mut out_file,
            seed_resolver,
            Some(title_id_be),
            verify_hashes,
            progress,
        )?;

        let pad = align_up_diff(info.bytes_written, 64);
        if pad > 0 {
            out_file.write_all(&vec![0u8; pad as usize])?;
        }
        total_out_content_size += info.bytes_written + pad;
        next_in_off += align64(chunk.size);

        // Update TMD ContentChunkRecord (clear encryption bit, update size & SHA-256)
        let rec_off = 0xB04 + idx * 48;
        let new_ctype = chunk.ctype & !0x0001;
        tmd[rec_off + 6..rec_off + 8].copy_from_slice(&new_ctype.to_be_bytes());
        tmd[rec_off + 8..rec_off + 16].copy_from_slice(&info.bytes_written.to_be_bytes());
        tmd[rec_off + 16..rec_off + 48].copy_from_slice(&info.sha256);
    }

    if !meta.is_empty() {
        out_file.write_all(&meta)?;
    }

    // Recompute TMD ContentInfoRecords & content_info_hash
    recompute_tmd_hashes(&mut tmd, chunks.len())?;

    // Write final CIA header (updated content_size) and TMD
    let mut final_hdr = [0u8; 32];
    final_hdr[0..4].copy_from_slice(&32u32.to_le_bytes());
    final_hdr[4..6].copy_from_slice(&cia_hdr.type_.to_le_bytes());
    final_hdr[6..8].copy_from_slice(&cia_hdr.version.to_le_bytes());
    final_hdr[8..12].copy_from_slice(&(cert.len() as u32).to_le_bytes());
    final_hdr[12..16].copy_from_slice(&(tik.len() as u32).to_le_bytes());
    final_hdr[16..20].copy_from_slice(&(tmd.len() as u32).to_le_bytes());
    final_hdr[20..24].copy_from_slice(&(meta.len() as u32).to_le_bytes());
    final_hdr[24..32].copy_from_slice(&total_out_content_size.to_le_bytes());

    out_file.seek(SeekFrom::Start(0))?;
    out_file.write_all(&final_hdr)?;
    out_file.seek(SeekFrom::Start(tmd_write_offset))?;
    out_file.write_all(&tmd)?;

    let final_size = out_file.seek(SeekFrom::End(0))?;
    out_file.sync_all()?;
    drop(out_file);

    guard.commit(output_path)?;
    Ok((final_size, format!("已写入解密 CIA（{} 字节）", final_size)))
}

pub fn verify_output_structure(path: &Path) -> Result<(), CoreError> {
    let info = crate::probe::probe_file(path);
    if !info.is_valid {
        return Err(CoreError::Verification(
            info.error_reason
                .unwrap_or_else(|| "输出文件结构校验失败".to_string()),
        ));
    }
    if info.encryption != "decrypted" {
        return Err(CoreError::Verification("输出文件仍被识别为加密状态".to_string()));
    }
    Ok(())
}

fn write_ncsd_header(
    out_file: &mut File,
    total_file_bytes: u64,
    title_id_le: [u8; 8],
    flags: [u8; 8],
    entries: &[(u32, u32, [u8; 8]); 8],
) -> Result<(), CoreError> {
    let mut header = vec![0u8; NCSD_DATA_OFFSET as usize];
    header[0x000..0x100].fill(0xFF); // ignoresign placeholder matching makerom
    header[0x100..0x104].copy_from_slice(b"NCSD");

    let used_units = (total_file_bytes / MEDIA_UNIT_SIZE) as u32;
    let media_units = used_units.max(0x40000); // minimum 128 MB cartridge media size field
    header[0x104..0x108].copy_from_slice(&media_units.to_le_bytes());
    header[0x108..0x110].copy_from_slice(&title_id_le);

    for (i, (off_u, size_u, part_tid_le)) in entries.iter().enumerate() {
        let base = 0x120 + i * 8;
        header[base..base + 4].copy_from_slice(&off_u.to_le_bytes());
        header[base + 4..base + 8].copy_from_slice(&size_u.to_le_bytes());
        let tid_base = 0x190 + i * 8;
        if *size_u > 0 {
            header[tid_base..tid_base + 8].copy_from_slice(part_tid_le);
        }
    }

    header[0x188..0x190].copy_from_slice(&flags);
    header[0x18D] = 0x01; // media unit size = 512 bytes (1 << 9)
    header[0x200..0x204].copy_from_slice(&[0xFF, 0xFF, 0xFF, 0xFF]);

    out_file.seek(SeekFrom::Start(0))?;
    out_file.write_all(&header)?;
    Ok(())
}

fn read_cia_metadata(
    file: &mut File,
) -> Result<(CiaHeader, Vec<u8>, Vec<u8>, Vec<u8>, Vec<u8>), CoreError> {
    file.seek(SeekFrom::Start(0))?;
    let mut hdr_raw = [0u8; 32];
    file.read_exact(&mut hdr_raw)?;
    let hdr = CiaHeader::parse(&hdr_raw)?;

    let mut cert = vec![0u8; hdr.cert_chain_size as usize];
    file.seek(SeekFrom::Start(hdr.cert_offset()))?;
    file.read_exact(&mut cert)?;

    let mut tik = vec![0u8; hdr.tik_size as usize];
    file.seek(SeekFrom::Start(hdr.tik_offset()))?;
    file.read_exact(&mut tik)?;

    let mut tmd = vec![0u8; hdr.tmd_size as usize];
    file.seek(SeekFrom::Start(hdr.tmd_offset()))?;
    file.read_exact(&mut tmd)?;

    let mut meta = Vec::new();
    if hdr.meta_size > 0 {
        let meta_off = hdr.content_offset() + align64(hdr.content_size);
        let file_len = file.metadata()?.len();
        if meta_off + (hdr.meta_size as u64) <= file_len {
            meta.resize(hdr.meta_size as usize, 0);
            file.seek(SeekFrom::Start(meta_off))?;
            file.read_exact(&mut meta)?;
        }
    }

    Ok((hdr, cert, tik, tmd, meta))
}

fn extract_cia_title_key(tik: &[u8]) -> Result<([u8; 8], [u8; 16]), CoreError> {
    if tik.len() < 0x1F2 {
        return Err(CoreError::Format("CIA Ticket 长度不足".to_string()));
    }
    let mut title_key = [0u8; 16];
    title_key.copy_from_slice(&tik[0x140 + 127..0x140 + 127 + 16]);

    let mut tid_be = [0u8; 8];
    tid_be.copy_from_slice(&tik[0x140 + 156..0x140 + 156 + 8]);

    if tid_be[0] == 0x00 && tid_be[1] == 0x04 && (tid_be[2] & 0xF0) == 0x80 {
        return Err(CoreError::Unsupported(
            "不支持 DSiWare (00048...) 格式 CIA".to_string(),
        ));
    }

    let cmn_idx = tik[0x140 + 177] as usize;
    if cmn_idx >= COMMON_KEYS.len() {
        return Err(CoreError::Crypto(format!(
            "Ticket CommonKey 索引越界：{cmn_idx}"
        )));
    }

    let mut iv = [0u8; 16];
    iv[0..8].copy_from_slice(&tid_be);
    aes128_cbc_decrypt_in_place(&COMMON_KEYS[cmn_idx], &iv, &mut title_key)?;
    Ok((tid_be, title_key))
}

fn parse_tmd_chunks(tmd: &[u8]) -> Result<Vec<CiaContentChunk>, CoreError> {
    if tmd.len() < 0xB04 {
        return Err(CoreError::Format("CIA TMD 头部长度不足".to_string()));
    }
    let content_count = read_u16_be(tmd, 0x1DE) as usize;
    if content_count == 0 || tmd.len() < 0xB04 + content_count * 48 {
        return Err(CoreError::Format("CIA TMD 内容记录表长度不足".to_string()));
    }
    let mut chunks = Vec::with_capacity(content_count);
    for i in 0..content_count {
        let start = 0xB04 + i * 48;
        chunks.push(CiaContentChunk::parse(&tmd[start..start + 48])?);
    }
    Ok(chunks)
}

fn recompute_tmd_hashes(tmd: &mut [u8], content_count: usize) -> Result<(), CoreError> {
    // Each ContentInfoRecord is 36 bytes at 0x204..0xB04 (64 slots):
    // [0..2] index_offset, [2..4] command_count, [4..36] sha256 over chunk records
    for slot in 0..64 {
        let off = 0x204 + slot * 36;
        let start_idx = read_u16_be(tmd, off) as usize;
        let count = read_u16_be(tmd, off + 2) as usize;
        if count == 0 {
            continue;
        }
        if start_idx + count > content_count {
            return Err(CoreError::Format("TMD ContentInfoRecord 索引超出范围".to_string()));
        }
        let rec_start = 0xB04 + start_idx * 48;
        let rec_end = 0xB04 + (start_idx + count) * 48;
        let digest = sha256_bytes(&tmd[rec_start..rec_end]);
        tmd[off + 4..off + 36].copy_from_slice(&digest);
    }

    let info_digest = sha256_bytes(&tmd[0x204..0xB04]);
    tmd[0x1E4..0x204].copy_from_slice(&info_digest);
    Ok(())
}

fn align_up_diff(len: u64, align: u64) -> u64 {
    let rem = len % align;
    if rem == 0 {
        0
    } else {
        align - rem
    }
}

/// Helper for streaming copy in tests / diagnostics without large buffers.
#[allow(dead_code)]
pub fn copy_stream_chunked(src: &mut File, dst: &mut File, len: u64) -> Result<(), CoreError> {
    let mut rem = len;
    let mut buf = vec![0u8; CHUNK_SIZE.min(len as usize).max(1)];
    while rem > 0 {
        let take = rem.min(buf.len() as u64) as usize;
        src.read_exact(&mut buf[..take])?;
        dst.write_all(&buf[..take])?;
        rem -= take as u64;
    }
    Ok(())
}
