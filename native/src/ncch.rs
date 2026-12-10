use std::fs::File;
use std::io::{Read, Seek, SeekFrom, Write};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};

use aes::cipher::StreamCipher;
use sha2::{Digest, Sha256};

use crate::crypto::{
    aes128_cbc_decrypt_in_place, apply_ctr, extra_keyslot_index, gen_cia_iv, new_aes128_ctr,
    scramble_key, sha256_bytes, FIXED_SYSTEM_KEY, KEY_SLOTS_X, KEY_X_0X2C,
};
use crate::error::CoreError;
use crate::probe::{read_u32_le, NcchHeader, MEDIA_UNIT_SIZE};
use crate::seed::SeedResolver;

pub const CHUNK_SIZE: usize = 4 * 1024 * 1024; // 4 MiB

#[derive(Clone, Copy)]
pub enum NcchSection {
    ExHeader = 1,
    ExeFs = 2,
    RomFs = 3,
}

pub trait NcchByteSource {
    fn seek_rel(&mut self, offset: u64) -> Result<(), CoreError>;
    fn read_exact_rel(&mut self, buf: &mut [u8]) -> Result<(), CoreError>;
}

pub struct PlainSliceSource<'a> {
    file: &'a mut File,
    base_offset: u64,
    pos: u64,
}

impl<'a> PlainSliceSource<'a> {
    pub fn new(file: &'a mut File, base_offset: u64) -> Self {
        Self {
            file,
            base_offset,
            pos: 0,
        }
    }
}

impl<'a> NcchByteSource for PlainSliceSource<'a> {
    fn seek_rel(&mut self, offset: u64) -> Result<(), CoreError> {
        self.file
            .seek(SeekFrom::Start(self.base_offset + offset))?;
        self.pos = offset;
        Ok(())
    }

    fn read_exact_rel(&mut self, buf: &mut [u8]) -> Result<(), CoreError> {
        self.file.read_exact(buf)?;
        self.pos += buf.len() as u64;
        Ok(())
    }
}

pub struct CiaContentSource<'a> {
    file: &'a mut File,
    base_offset: u64,
    cidx: u16,
    encrypted: bool,
    title_key: [u8; 16],
    iv: [u8; 16],
    pos: u64,
}

impl<'a> CiaContentSource<'a> {
    pub fn new(
        file: &'a mut File,
        base_offset: u64,
        cidx: u16,
        encrypted: bool,
        title_key: [u8; 16],
    ) -> Self {
        Self {
            file,
            base_offset,
            cidx,
            encrypted,
            title_key,
            iv: gen_cia_iv(cidx),
            pos: 0,
        }
    }
}

impl<'a> NcchByteSource for CiaContentSource<'a> {
    fn seek_rel(&mut self, offset: u64) -> Result<(), CoreError> {
        if !self.encrypted {
            self.file
                .seek(SeekFrom::Start(self.base_offset + offset))?;
            self.pos = offset;
            return Ok(());
        }

        if offset == 0 {
            self.file.seek(SeekFrom::Start(self.base_offset))?;
            self.iv = gen_cia_iv(self.cidx);
            self.pos = 0;
            return Ok(());
        }

        if offset % 16 != 0 {
            return Err(CoreError::Format(format!(
                "加密 CIA 内容偏移未按 16 字节对齐：{offset}"
            )));
        }
        self.file
            .seek(SeekFrom::Start(self.base_offset + offset - 16))?;
        self.file.read_exact(&mut self.iv)?;
        self.pos = offset;
        Ok(())
    }

    fn read_exact_rel(&mut self, buf: &mut [u8]) -> Result<(), CoreError> {
        self.file.read_exact(buf)?;
        self.pos += buf.len() as u64;
        if self.encrypted && !buf.is_empty() {
            if buf.len() < 16 || buf.len() % 16 != 0 {
                return Err(CoreError::Format(format!(
                    "加密 CIA 读取块长度无效：{}",
                    buf.len()
                )));
            }
            let mut next_iv = [0u8; 16];
            next_iv.copy_from_slice(&buf[buf.len() - 16..]);
            aes128_cbc_decrypt_in_place(&self.title_key, &self.iv, buf)?;
            self.iv = next_iv;
        }
        Ok(())
    }
}

pub struct DecryptedNcchInfo {
    pub bytes_written: u64,
    pub sha256: [u8; 32],
    pub title_id_le: [u8; 8],
}

pub struct ProgressContext<'a> {
    pub done_bytes: &'a AtomicU64,
    pub cancelled: &'a AtomicBool,
}

pub fn ncch_aes_counter(hdr: &NcchHeader, section: NcchSection) -> [u8; 16] {
    let mut counter = [0u8; 16];
    if hdr.format_version == 2 || hdr.format_version == 0 {
        let mut tid = hdr.title_id_le;
        tid.reverse();
        counter[0..8].copy_from_slice(&tid);
        counter[8] = section as u8;
    } else if hdr.format_version == 1 {
        let x: u32 = match section {
            NcchSection::ExHeader => 512,
            NcchSection::ExeFs => hdr.exefs_offset_units * (MEDIA_UNIT_SIZE as u32),
            NcchSection::RomFs => hdr.romfs_offset_units * (MEDIA_UNIT_SIZE as u32),
        };
        counter[0..8].copy_from_slice(&hdr.title_id_le);
        counter[12..16].copy_from_slice(&x.to_be_bytes());
    }
    counter
}

#[allow(clippy::too_many_arguments)]
pub fn stream_decrypt_ncch<S: NcchByteSource, W: Write>(
    source: &mut S,
    sink: &mut W,
    seed_resolver: &mut SeedResolver,
    fallback_title_id_be: Option<[u8; 8]>,
    verify_hashes: bool,
    progress: &ProgressContext<'_>,
) -> Result<DecryptedNcchInfo, CoreError> {
    check_cancelled(progress.cancelled)?;

    source.seek_rel(0)?;
    let mut raw_hdr = [0u8; 512];
    source.read_exact_rel(&mut raw_hdr)?;
    let hdr = NcchHeader::parse(raw_hdr)?;

    let mut title_id_be = fallback_title_id_be.unwrap_or([0u8; 8]);
    if title_id_be.iter().all(|&b| b == 0) {
        title_id_be = hdr.program_id_be();
        if title_id_be.iter().all(|&b| b == 0) {
            title_id_be = hdr.title_id_be();
        }
    }

    let orig_key_y = hdr.key_y_orig();
    let encrypted = !hdr.is_no_crypto();
    let fixed_key = if hdr.is_fixed_crypto() {
        let tid = hdr.title_id_be();
        if (tid[3] & 0x10) != 0 {
            Some(FIXED_SYSTEM_KEY.to_be_bytes())
        } else {
            Some([0u8; 16])
        }
    } else {
        None
    };

    let secondary_key_y = if encrypted && fixed_key.is_none() && hdr.uses_seed_crypto() {
        seed_resolver.resolve_seed_key_y(
            orig_key_y,
            &title_id_be,
            &hdr.seed_check,
            progress.cancelled,
        )?
    } else {
        orig_key_y
    };

    // Prepare output header with NoCrypto flag set and extra crypto cleared.
    let mut out_hdr = raw_hdr;
    out_hdr[0x18B] = 0; // flags[3]: extra crypto cleared
    out_hdr[0x18F] = (out_hdr[0x18F] & 0x02) | 0x04; // flags[7]: NoCrypto set

    let mut hasher = Sha256::new();
    let mut written: u64 = 0;
    write_and_hash(sink, &mut hasher, &mut written, &out_hdr)?;
    progress.done_bytes.fetch_add(512, Ordering::Relaxed);

    let key_0x2c = scramble_key(KEY_X_0X2C, orig_key_y).to_be_bytes();
    let extra_slot = KEY_SLOTS_X[extra_keyslot_index(hdr.uses_extra_crypto())];
    let key_secondary = scramble_key(extra_slot, secondary_key_y).to_be_bytes();

    let total_ncch_bytes = hdr.total_bytes();
    if total_ncch_bytes < 512 {
        return Err(CoreError::Format("NCCH 声明总大小小于 512 字节".to_string()));
    }

    // 1. ExHeader (offset 512, length exhdr_size * 2)
    if hdr.exhdr_size > 0 {
        check_cancelled(progress.cancelled)?;
        let exhdr_total = (hdr.exhdr_size as usize) * 2;
        if 512 + (exhdr_total as u64) > total_ncch_bytes {
            return Err(CoreError::Format("NCCH ExHeader 超出分区边界".to_string()));
        }
        let mut buf = vec![0u8; exhdr_total];
        source.read_exact_rel(&mut buf)?;
        if encrypted {
            let key = fixed_key.unwrap_or(key_0x2c);
            let ctr = ncch_aes_counter(&hdr, NcchSection::ExHeader);
            apply_ctr(&key, &ctr, &mut buf)?;
        }
        if verify_hashes && !is_all_zero(&hdr.exhdr_hash) {
            let check_len = (hdr.exhdr_size as usize).min(buf.len());
            if sha256_bytes(&buf[..check_len]) != hdr.exhdr_hash {
                return Err(CoreError::Verification(
                    "NCCH ExHeader SHA-256 校验不匹配（可能密钥或 Seed 不正确）".to_string(),
                ));
            }
        }
        write_and_hash(sink, &mut hasher, &mut written, &buf)?;
        progress
            .done_bytes
            .fetch_add(buf.len() as u64, Ordering::Relaxed);
    }

    // 2. ExeFS
    if hdr.exefs_size_units > 0 {
        let exefs_off = (hdr.exefs_offset_units as u64) * MEDIA_UNIT_SIZE;
        let exefs_bytes = (hdr.exefs_size_units as u64) * MEDIA_UNIT_SIZE;
        if exefs_off < written || exefs_off + exefs_bytes > total_ncch_bytes {
            return Err(CoreError::Format("NCCH ExeFS 偏移或大小超出边界".to_string()));
        }
        let gap = exefs_off - written;
        copy_plain_gap(
            source,
            sink,
            &mut hasher,
            &mut written,
            gap,
            progress,
        )?;

        check_cancelled(progress.cancelled)?;
        let exefs_len = exefs_bytes as usize;
        let mut exetmp = vec![0u8; exefs_len];
        source.read_exact_rel(&mut exetmp)?;

        if encrypted {
            let ctr = ncch_aes_counter(&hdr, NcchSection::ExeFs);
            let primary_key = fixed_key.unwrap_or(key_0x2c);
            let mut exetmp2 = if fixed_key.is_none()
                && (hdr.uses_extra_crypto() != 0 || hdr.uses_seed_crypto())
            {
                Some(exetmp.clone())
            } else {
                None
            };

            apply_ctr(&primary_key, &ctr, &mut exetmp)?;

            if let Some(ref mut sec_buf) = exetmp2 {
                apply_ctr(&key_secondary, &ctr, sec_buf)?;
                if exetmp.len() >= 512 {
                    for slot in 0..10 {
                        let base = slot * 16;
                        let fname = &exetmp[base..base + 8];
                        let off = read_u32_le(&exetmp, base + 8) as usize + 512;
                        let sz = read_u32_le(&exetmp, base + 12) as usize;
                        if sz == 0 || off.checked_add(sz).is_none_or(|end| end > exetmp.len()) {
                            continue;
                        }
                        let trimmed = trim_zero_right(fname);
                        if trimmed != b"icon" && trimmed != b"banner" {
                            exetmp[off..off + sz].copy_from_slice(&sec_buf[off..off + sz]);
                        }
                    }
                }
            }
        }

        if verify_hashes
            && hdr.exefs_hash_size_units > 0
            && !is_all_zero(&hdr.exefs_hash)
        {
            let hash_len = ((hdr.exefs_hash_size_units as usize) * (MEDIA_UNIT_SIZE as usize))
                .min(exetmp.len());
            if sha256_bytes(&exetmp[..hash_len]) != hdr.exefs_hash {
                return Err(CoreError::Verification(
                    "NCCH ExeFS 超级块 SHA-256 校验不匹配".to_string(),
                ));
            }
        }

        write_and_hash(sink, &mut hasher, &mut written, &exetmp)?;
        progress
            .done_bytes
            .fetch_add(exetmp.len() as u64, Ordering::Relaxed);
    }

    // 3. RomFS (streamed in 4 MiB chunks)
    if hdr.romfs_size_units > 0 {
        let romfs_off = (hdr.romfs_offset_units as u64) * MEDIA_UNIT_SIZE;
        let romfs_bytes = (hdr.romfs_size_units as u64) * MEDIA_UNIT_SIZE;
        if romfs_off < written || romfs_off + romfs_bytes > total_ncch_bytes {
            return Err(CoreError::Format("NCCH RomFS 偏移或大小超出边界".to_string()));
        }
        let gap = romfs_off - written;
        copy_plain_gap(
            source,
            sink,
            &mut hasher,
            &mut written,
            gap,
            progress,
        )?;

        let romfs_key = fixed_key.unwrap_or(key_secondary);
        let ctr = ncch_aes_counter(&hdr, NcchSection::RomFs);
        let mut romfs_cipher = if encrypted {
            Some(new_aes128_ctr(&romfs_key, &ctr)?)
        } else {
            None
        };

        let hash_check_len = (hdr.romfs_hash_size_units as u64) * MEDIA_UNIT_SIZE;
        let verify_romfs = verify_hashes && hash_check_len > 0 && !is_all_zero(&hdr.romfs_hash);
        let mut romfs_master_hasher = if verify_romfs {
            Some(Sha256::new())
        } else {
            None
        };
        let mut romfs_hashed: u64 = 0;

        let mut remaining = romfs_bytes;
        let mut buf = vec![0u8; CHUNK_SIZE];
        while remaining > 0 {
            check_cancelled(progress.cancelled)?;
            let take = remaining.min(CHUNK_SIZE as u64) as usize;
            let slice = &mut buf[..take];
            source.read_exact_rel(slice)?;
            if let Some(ref mut c) = romfs_cipher {
                c.apply_keystream(slice);
            }

            if let Some(ref mut r_hasher) = romfs_master_hasher {
                if romfs_hashed < hash_check_len {
                    let need = (hash_check_len - romfs_hashed).min(take as u64) as usize;
                    r_hasher.update(&slice[..need]);
                    romfs_hashed += need as u64;
                }
            }

            write_and_hash(sink, &mut hasher, &mut written, slice)?;
            progress.done_bytes.fetch_add(take as u64, Ordering::Relaxed);
            remaining -= take as u64;
        }

        if let Some(r_hasher) = romfs_master_hasher {
            let computed: [u8; 32] = r_hasher.finalize().into();
            if computed != hdr.romfs_hash {
                return Err(CoreError::Verification(
                    "NCCH RomFS 主哈希校验不匹配".to_string(),
                ));
            }
        }
    }

    // 4. Trailing padding if total_ncch_bytes > written
    if total_ncch_bytes > written {
        let gap = total_ncch_bytes - written;
        copy_plain_gap(
            source,
            sink,
            &mut hasher,
            &mut written,
            gap,
            progress,
        )?;
    }

    let final_sha: [u8; 32] = hasher.finalize().into();
    Ok(DecryptedNcchInfo {
        bytes_written: written,
        sha256: final_sha,
        title_id_le: hdr.title_id_le,
    })
}

fn copy_plain_gap<S: NcchByteSource, W: Write>(
    source: &mut S,
    sink: &mut W,
    hasher: &mut Sha256,
    written: &mut u64,
    mut gap: u64,
    progress: &ProgressContext<'_>,
) -> Result<(), CoreError> {
    if gap == 0 {
        return Ok(());
    }
    let mut buf = vec![0u8; CHUNK_SIZE.min(gap as usize)];
    while gap > 0 {
        check_cancelled(progress.cancelled)?;
        let take = gap.min(buf.len() as u64) as usize;
        let slice = &mut buf[..take];
        source.read_exact_rel(slice)?;
        if *written == 512 && take > 1 {
            // Preserve NCCH ExHeader first-block layout consistency.
        }
        write_and_hash(sink, hasher, written, slice)?;
        progress.done_bytes.fetch_add(take as u64, Ordering::Relaxed);
        gap -= take as u64;
    }
    Ok(())
}

fn write_and_hash<W: Write>(
    sink: &mut W,
    hasher: &mut Sha256,
    written: &mut u64,
    data: &[u8],
) -> Result<(), CoreError> {
    sink.write_all(data)?;
    hasher.update(data);
    *written += data.len() as u64;
    Ok(())
}

fn check_cancelled(cancelled: &AtomicBool) -> Result<(), CoreError> {
    if cancelled.load(Ordering::Acquire) {
        Err(CoreError::Cancelled)
    } else {
        Ok(())
    }
}

fn trim_zero_right(bytes: &[u8]) -> &[u8] {
    let mut end = bytes.len();
    while end > 0 && bytes[end - 1] == 0 {
        end -= 1;
    }
    &bytes[..end]
}

fn is_all_zero(bytes: &[u8]) -> bool {
    bytes.iter().all(|&b| b == 0)
}
