use std::ffi::{CStr, CString};
use std::fs;
use std::path::Path;
use std::ptr;
use std::sync::atomic::Ordering;

use aes::cipher::{BlockEncryptMut, KeyIvInit, StreamCipher};
use aes::Aes128;
use block_padding::NoPadding;
use decryptor_core::crypto::{
    extra_keyslot_index, gen_cia_iv, new_aes128_ctr, scramble_key, sha256_bytes, COMMON_KEYS,
    KEY_SLOTS_X, KEY_X_0X2C,
};
use decryptor_core::error::{CORE_ERR_CANCELLED, CORE_ERR_UNSUPPORTED, CORE_OK};
use decryptor_core::job::JobHandle;
use decryptor_core::ncch::{ncch_aes_counter, NcchSection};
use decryptor_core::probe::{align64, NcchHeader};
use decryptor_core::{
    core_free, core_job_cancel, core_job_create, core_job_destroy, core_job_progress,
    core_job_result, core_job_run, core_probe,
};
use sha2::{Digest, Sha256};
use tempfile::TempDir;

type Aes128CbcEnc = cbc::Encryptor<Aes128>;

fn cbc_encrypt_in_place(key: &[u8; 16], iv: &[u8; 16], data: &mut [u8]) {
    Aes128CbcEnc::new_from_slices(key, iv)
        .unwrap()
        .encrypt_padded_mut::<NoPadding>(data, data.len())
        .unwrap();
}

struct PlainNcchFixture {
    ncch_bytes: Vec<u8>,
    exhdr: Vec<u8>,
    exefs_icon: Vec<u8>,
    exefs_code: Vec<u8>,
    romfs: Vec<u8>,
}

fn build_encrypted_ncch(
    title_id_be: [u8; 8],
    extra_crypto_flag3: u8,
    seed: Option<[u8; 16]>,
    encrypted: bool,
) -> PlainNcchFixture {
    let mut tid_le = title_id_be;
    tid_le.reverse();

    let exhdr_size: u32 = 0x400; // ExHeader + AccessDesc = 0x800
    let mut exhdr = vec![0u8; (exhdr_size as usize) * 2];
    for (i, b) in exhdr.iter_mut().enumerate() {
        *b = ((i * 7 + 13) & 0xFF) as u8;
    }

    // ExeFS: 512B header + 512B icon + 512B .code = 1536 bytes (3 media units)
    let exefs_units: u32 = 3;
    let mut exefs = vec![0u8; (exefs_units as usize) * 512];
    // Slot 0: "icon" at off=0, size=512
    exefs[0..4].copy_from_slice(b"icon");
    exefs[8..12].copy_from_slice(&0u32.to_le_bytes());
    exefs[12..16].copy_from_slice(&512u32.to_le_bytes());
    // Slot 1: ".code" at off=512, size=512
    exefs[16..21].copy_from_slice(b".code");
    exefs[24..28].copy_from_slice(&512u32.to_le_bytes());
    exefs[28..32].copy_from_slice(&512u32.to_le_bytes());

    let mut exefs_icon = vec![0xA5u8; 512];
    for (i, b) in exefs_icon.iter_mut().enumerate() {
        *b ^= (i & 0x3F) as u8;
    }
    let mut exefs_code = vec![0x5Au8; 512];
    for (i, b) in exefs_code.iter_mut().enumerate() {
        *b ^= ((i * 3) & 0x7F) as u8;
    }
    exefs[512..1024].copy_from_slice(&exefs_icon);
    exefs[1024..1536].copy_from_slice(&exefs_code);

    // RomFS: 2048 bytes (4 media units)
    let romfs_units: u32 = 4;
    let mut romfs = vec![0u8; (romfs_units as usize) * 512];
    for (i, b) in romfs.iter_mut().enumerate() {
        *b = ((i * 17 + 5) & 0xFF) as u8;
    }

    let exhdr_hash = sha256_bytes(&exhdr[..exhdr_size as usize]);
    let exefs_hash = sha256_bytes(&exefs[..512]);
    let romfs_hash = sha256_bytes(&romfs[..512]);

    // Assemble NCCH header
    let exhdr_units = (exhdr.len() / 512) as u32; // 4
    let exefs_offset_units = 1 + exhdr_units; // 5
    let romfs_offset_units = exefs_offset_units + exefs_units; // 8
    let total_units = romfs_offset_units + romfs_units; // 12

    let mut raw_hdr = [0u8; 512];
    for i in 0..16 {
        raw_hdr[i] = (0x10 + i) as u8; // keyY in signature[0..16]
    }
    raw_hdr[0x100..0x104].copy_from_slice(b"NCCH");
    raw_hdr[0x104..0x108].copy_from_slice(&total_units.to_le_bytes());
    raw_hdr[0x108..0x110].copy_from_slice(&tid_le);
    raw_hdr[0x112] = 2; // format version 2

    if let Some(s) = seed {
        let mut h = Sha256::new();
        h.update(s);
        h.update(tid_le);
        let digest = h.finalize();
        raw_hdr[0x114..0x118].copy_from_slice(&digest[0..4]);
    }

    raw_hdr[0x118..0x120].copy_from_slice(&tid_le);
    raw_hdr[0x160..0x180].copy_from_slice(&exhdr_hash);
    raw_hdr[0x180..0x184].copy_from_slice(&exhdr_size.to_le_bytes());
    raw_hdr[0x18B] = extra_crypto_flag3;
    raw_hdr[0x18F] = if !encrypted {
        0x04
    } else if seed.is_some() {
        0x20
    } else {
        0x00
    };
    raw_hdr[0x1A0..0x1A4].copy_from_slice(&exefs_offset_units.to_le_bytes());
    raw_hdr[0x1A4..0x1A8].copy_from_slice(&exefs_units.to_le_bytes());
    raw_hdr[0x1A8..0x1AC].copy_from_slice(&1u32.to_le_bytes());
    raw_hdr[0x1B0..0x1B4].copy_from_slice(&romfs_offset_units.to_le_bytes());
    raw_hdr[0x1B4..0x1B8].copy_from_slice(&romfs_units.to_le_bytes());
    raw_hdr[0x1B8..0x1BC].copy_from_slice(&1u32.to_le_bytes());
    raw_hdr[0x1C0..0x1E0].copy_from_slice(&exefs_hash);
    raw_hdr[0x1E0..0x200].copy_from_slice(&romfs_hash);

    let parsed = NcchHeader::parse(raw_hdr).unwrap();
    let mut enc_exhdr = exhdr.clone();
    let mut enc_exefs = exefs.clone();
    let mut enc_romfs = romfs.clone();

    if encrypted {
        let key_y_orig = parsed.key_y_orig();
        let key_y_sec = if let Some(s) = seed {
            let mut h = Sha256::new();
            h.update(key_y_orig.to_be_bytes());
            h.update(s);
            let d = h.finalize();
            let mut kb = [0u8; 16];
            kb.copy_from_slice(&d[0..16]);
            u128::from_be_bytes(kb)
        } else {
            key_y_orig
        };

        let key_0x2c = scramble_key(KEY_X_0X2C, key_y_orig).to_be_bytes();
        let key_sec = scramble_key(KEY_SLOTS_X[extra_keyslot_index(extra_crypto_flag3)], key_y_sec)
            .to_be_bytes();

        let ctr_exhdr = ncch_aes_counter(&parsed, NcchSection::ExHeader);
        new_aes128_ctr(&key_0x2c, &ctr_exhdr)
            .unwrap()
            .apply_keystream(&mut enc_exhdr);

        let ctr_exefs = ncch_aes_counter(&parsed, NcchSection::ExeFs);
        let mut exefs_key1 = enc_exefs.clone();
        new_aes128_ctr(&key_0x2c, &ctr_exefs)
            .unwrap()
            .apply_keystream(&mut exefs_key1);
        let mut exefs_key2 = enc_exefs.clone();
        new_aes128_ctr(&key_sec, &ctr_exefs)
            .unwrap()
            .apply_keystream(&mut exefs_key2);
        // Header + icon encrypted with key_0x2c, .code encrypted with key_sec
        enc_exefs[..1024].copy_from_slice(&exefs_key1[..1024]);
        enc_exefs[1024..1536].copy_from_slice(&exefs_key2[1024..1536]);

        let ctr_romfs = ncch_aes_counter(&parsed, NcchSection::RomFs);
        new_aes128_ctr(&key_sec, &ctr_romfs)
            .unwrap()
            .apply_keystream(&mut enc_romfs);
    }

    let mut ncch_bytes = Vec::with_capacity((total_units as usize) * 512);
    ncch_bytes.extend_from_slice(&raw_hdr);
    ncch_bytes.extend_from_slice(&enc_exhdr);
    ncch_bytes.extend_from_slice(&enc_exefs);
    ncch_bytes.extend_from_slice(&enc_romfs);

    PlainNcchFixture {
        ncch_bytes,
        exhdr,
        exefs_icon,
        exefs_code,
        romfs,
    }
}

fn wrap_ncsd(title_id_be: [u8; 8], partitions: &[&[u8]]) -> Vec<u8> {
    let mut tid_le = title_id_be;
    tid_le.reverse();
    let header_size = 0x4000usize;
    let mut out = vec![0u8; header_size];
    out[0x000..0x100].fill(0xFF);
    out[0x100..0x104].copy_from_slice(b"NCSD");
    out[0x108..0x110].copy_from_slice(&tid_le);

    let mut cur_off = header_size;
    for (idx, part) in partitions.iter().enumerate() {
        let off_units = (cur_off / 512) as u32;
        let size_units = (part.len() / 512) as u32;
        out[0x120 + idx * 8..0x124 + idx * 8].copy_from_slice(&off_units.to_le_bytes());
        out[0x124 + idx * 8..0x128 + idx * 8].copy_from_slice(&size_units.to_le_bytes());
        out[0x190 + idx * 8..0x198 + idx * 8].copy_from_slice(&part[0x108..0x110]);
        out.extend_from_slice(part);
        cur_off += part.len();
    }
    let total_units = (out.len() / 512) as u32;
    out[0x104..0x108].copy_from_slice(&total_units.to_le_bytes());
    out
}

fn wrap_cia(
    title_id_be: [u8; 8],
    version: u16,
    contents: &[(u16, bool, &[u8])],
) -> Vec<u8> {
    let cert = vec![0x11u8; 0x40];
    let mut tik = vec![0u8; 0x200];
    let plain_title_key = [0x42u8; 16];
    let mut enc_title_key = plain_title_key;
    let mut tik_iv = [0u8; 16];
    tik_iv[0..8].copy_from_slice(&title_id_be);
    cbc_encrypt_in_place(&COMMON_KEYS[0], &tik_iv, &mut enc_title_key);
    tik[0x140 + 127..0x140 + 127 + 16].copy_from_slice(&enc_title_key);
    tik[0x140 + 156..0x140 + 156 + 8].copy_from_slice(&title_id_be);
    tik[0x140 + 177] = 0; // CommonKey 0

    let tmd_len = 0xB04 + contents.len() * 48;
    let mut tmd = vec![0u8; tmd_len];
    tmd[0x18C..0x194].copy_from_slice(&title_id_be);
    tmd[0x1DC..0x1DE].copy_from_slice(&version.to_be_bytes());
    tmd[0x1DE..0x1E0].copy_from_slice(&(contents.len() as u16).to_be_bytes());
    tmd[0x204..0x206].copy_from_slice(&0u16.to_be_bytes());
    tmd[0x206..0x208].copy_from_slice(&(contents.len() as u16).to_be_bytes());

    let mut content_blob = Vec::new();
    for (i, (cidx, cia_enc, plain_ncch)) in contents.iter().enumerate() {
        let rec = 0xB04 + i * 48;
        tmd[rec..rec + 4].copy_from_slice(&(i as u32).to_be_bytes());
        tmd[rec + 4..rec + 6].copy_from_slice(&cidx.to_be_bytes());
        let ctype: u16 = if *cia_enc { 1 } else { 0 };
        tmd[rec + 6..rec + 8].copy_from_slice(&ctype.to_be_bytes());
        tmd[rec + 8..rec + 16].copy_from_slice(&(plain_ncch.len() as u64).to_be_bytes());
        tmd[rec + 16..rec + 48].copy_from_slice(&sha256_bytes(plain_ncch));

        let mut chunk = plain_ncch.to_vec();
        if *cia_enc {
            let iv = gen_cia_iv(*cidx);
            cbc_encrypt_in_place(&plain_title_key, &iv, &mut chunk);
        }
        content_blob.extend_from_slice(&chunk);
    }

    let hdr_size = 32u32;
    let hdr_aligned = align64(hdr_size as u64) as usize;
    let cert_aligned = align64(cert.len() as u64) as usize;
    let tik_aligned = align64(tik.len() as u64) as usize;
    let tmd_aligned = align64(tmd.len() as u64) as usize;
    let total_header = hdr_aligned + cert_aligned + tik_aligned + tmd_aligned;

    let mut out = vec![0u8; total_header];
    out[0..4].copy_from_slice(&hdr_size.to_le_bytes());
    out[8..12].copy_from_slice(&(cert.len() as u32).to_le_bytes());
    out[12..16].copy_from_slice(&(tik.len() as u32).to_le_bytes());
    out[16..20].copy_from_slice(&(tmd.len() as u32).to_le_bytes());
    out[24..32].copy_from_slice(&(content_blob.len() as u64).to_le_bytes());

    out[hdr_aligned..hdr_aligned + cert.len()].copy_from_slice(&cert);
    out[hdr_aligned + cert_aligned..hdr_aligned + cert_aligned + tik.len()].copy_from_slice(&tik);
    out[hdr_aligned + cert_aligned + tik_aligned
        ..hdr_aligned + cert_aligned + tik_aligned + tmd.len()]
        .copy_from_slice(&tmd);
    out.extend_from_slice(&content_blob);
    out
}

fn call_probe(path: &Path) -> serde_json::Value {
    let c_path = CString::new(path.to_string_lossy().as_ref()).unwrap();
    let mut out_ptr = ptr::null_mut();
    let rc = core_probe(c_path.as_ptr(), &mut out_ptr);
    assert_eq!(rc, CORE_OK);
    let json_str = unsafe { CStr::from_ptr(out_ptr) }.to_str().unwrap().to_owned();
    core_free(out_ptr.cast());
    serde_json::from_str(&json_str).unwrap()
}

fn run_job_via_ffi(request: serde_json::Value) -> (i32, serde_json::Value) {
    let req_c = CString::new(request.to_string()).unwrap();
    let mut job_ptr = ptr::null_mut();
    assert_eq!(core_job_create(req_c.as_ptr(), &mut job_ptr), CORE_OK);

    let rc = core_job_run(job_ptr);

    let mut done = 0u64;
    let mut total = 0u64;
    assert_eq!(
        core_job_progress(job_ptr, &mut done, &mut total),
        CORE_OK
    );

    let mut res_ptr = ptr::null_mut();
    assert_eq!(core_job_result(job_ptr, &mut res_ptr), CORE_OK);
    let res_str = unsafe { CStr::from_ptr(res_ptr) }.to_str().unwrap().to_owned();
    core_free(res_ptr.cast());
    core_job_destroy(job_ptr);

    (rc, serde_json::from_str(&res_str).unwrap())
}

fn assert_ncch_matches_fixture(ncch_slice: &[u8], fixture: &PlainNcchFixture) {
    let parsed = NcchHeader::parse(ncch_slice[..512].try_into().unwrap()).unwrap();
    assert!(parsed.is_no_crypto());
    assert_eq!(&ncch_slice[512..512 + fixture.exhdr.len()], &fixture.exhdr[..]);
    let exefs_off = (parsed.exefs_offset_units as usize) * 512;
    assert_eq!(
        &ncch_slice[exefs_off + 512..exefs_off + 1024],
        &fixture.exefs_icon[..]
    );
    assert_eq!(
        &ncch_slice[exefs_off + 1024..exefs_off + 1536],
        &fixture.exefs_code[..]
    );
    let romfs_off = (parsed.romfs_offset_units as usize) * 512;
    assert_eq!(
        &ncch_slice[romfs_off..romfs_off + fixture.romfs.len()],
        &fixture.romfs[..]
    );
}

#[test]
fn decrypts_encrypted_3ds_and_cci_and_verifies_plaintext() {
    let dir = TempDir::new().unwrap();
    let tid = [0x00, 0x04, 0x00, 0x00, 0x00, 0x05, 0x5E, 0x00];
    let fixture = build_encrypted_ncch(tid, 1, None, true);
    let ncsd = wrap_ncsd(tid, &[&fixture.ncch_bytes]);

    let cci_in = dir.path().join("中文 测试.cci");
    let out_dir = dir.path().join("输出 目录");
    fs::write(&cci_in, &ncsd).unwrap();

    let probe = call_probe(&cci_in);
    assert_eq!(probe["isValid"], true);
    assert_eq!(probe["encryption"], "encrypted");
    assert_eq!(probe["titleKind"], "base");
    assert_eq!(probe["titleId"], "0004000000055E00");

    let (rc, res) = run_job_via_ffi(serde_json::json!({
        "inputPath": cci_in.to_string_lossy(),
        "outputDirectory": out_dir.to_string_lossy(),
        "outputFormat": "auto",
        "verifyOutput": true,
        "allowOnlineSeed": false
    }));
    assert_eq!(rc, CORE_OK);
    assert_eq!(res["status"], "completed");
    assert_eq!(res["verified"], true);

    let out_path = Path::new(res["outputPath"].as_str().unwrap());
    assert!(out_path.exists());
    let out_probe = call_probe(out_path);
    assert_eq!(out_probe["isValid"], true);
    assert_eq!(out_probe["encryption"], "decrypted");

    let out_bytes = fs::read(out_path).unwrap();
    assert_ncch_matches_fixture(&out_bytes[0x4000..], &fixture);
}

#[test]
fn decrypts_cia_base_to_cci_and_multi_content_dlc_to_cia() {
    let dir = TempDir::new().unwrap();
    let out_dir = dir.path().join("out");

    // 1. Base CIA -> auto outputs CCI
    let base_tid = [0x00, 0x04, 0x00, 0x00, 0x00, 0x19, 0x71, 0x00];
    let base_fix = build_encrypted_ncch(base_tid, 1, None, true);
    let base_cia = wrap_cia(base_tid, 1024, &[(0, true, &base_fix.ncch_bytes)]);
    let base_path = dir.path().join("MHXX.cia");
    fs::write(&base_path, &base_cia).unwrap();

    let (rc, res) = run_job_via_ffi(serde_json::json!({
        "inputPath": base_path.to_string_lossy(),
        "outputDirectory": out_dir.to_string_lossy(),
        "outputFormat": "auto",
        "verifyOutput": true,
        "allowOnlineSeed": false
    }));
    assert_eq!(rc, CORE_OK);
    let base_out = Path::new(res["outputPath"].as_str().unwrap());
    assert_eq!(base_out.extension().unwrap(), "cci");
    let base_out_bytes = fs::read(base_out).unwrap();
    assert_ncch_matches_fixture(&base_out_bytes[0x4000..], &base_fix);

    // 2. Multi-content DLC CIA (cidx=0 and cidx=1) -> auto outputs (DLC)-decrypted.cia
    let dlc_tid = [0x00, 0x04, 0x00, 0x8C, 0x00, 0x0A, 0xFD, 0x00];
    let dlc_fix0 = build_encrypted_ncch(dlc_tid, 0, None, true);
    let dlc_fix1 = build_encrypted_ncch(dlc_tid, 1, None, true);
    let mut dlc_cia = wrap_cia(
        dlc_tid,
        2048,
        &[
            (0, true, &dlc_fix0.ncch_bytes),
            (1, true, &dlc_fix1.ncch_bytes),
        ],
    );
    // A full CIA header includes an 8 KiB bitmap for content indices 0 and 1.
    let mut content_index = [0u8; 0x2000];
    content_index[0] = 0xC0;
    dlc_cia.splice(0x20..0x20, content_index);
    dlc_cia[..4].copy_from_slice(&0x2020u32.to_le_bytes());
    let dlc_path = dir.path().join("MetalMax4_DLC.cia");
    fs::write(&dlc_path, &dlc_cia).unwrap();

    let (rc_dlc, res_dlc) = run_job_via_ffi(serde_json::json!({
        "inputPath": dlc_path.to_string_lossy(),
        "outputDirectory": out_dir.to_string_lossy(),
        "outputFormat": "auto",
        "verifyOutput": true,
        "allowOnlineSeed": false
    }));
    assert_eq!(rc_dlc, CORE_OK, "{res_dlc}");
    let dlc_out = Path::new(res_dlc["outputPath"].as_str().unwrap());
    assert!(dlc_out.to_string_lossy().ends_with(" (DLC)-decrypted.cia"));
    let dlc_out_bytes = fs::read(dlc_out).unwrap();
    assert_eq!(&dlc_out_bytes[..0x2020], &dlc_cia[..0x2020]);
    let dlc_probe = call_probe(dlc_out);
    assert_eq!(dlc_probe["isValid"], true);
    assert_eq!(dlc_probe["encryption"], "decrypted");
    assert_eq!(dlc_probe["partitionCount"], 2);
}

#[test]
fn probes_overstated_cia_content_size_and_detects_encrypted_later_chunk() {
    let dir = TempDir::new().unwrap();
    let tid = [0x00, 0x04, 0x00, 0x00, 0x00, 0x05, 0x5E, 0x00];
    let first = build_encrypted_ncch(tid, 0, None, false);
    let second = build_encrypted_ncch(tid, 0, None, true);
    let mut cia = wrap_cia(
        tid,
        0,
        &[(0, false, &first.ncch_bytes), (1, false, &second.ncch_bytes)],
    );
    let mut content_index = [0u8; 0x2000];
    content_index[0] = 0xC0;
    cia.splice(0x20..0x20, content_index);
    cia[..4].copy_from_slice(&0x2020u32.to_le_bytes());
    let declared = (first.ncch_bytes.len() + second.ncch_bytes.len() + 0x1234) as u64;
    cia[24..32].copy_from_slice(&declared.to_le_bytes());
    let path = dir.path().join("Overstated.cia");
    fs::write(&path, &cia).unwrap();

    let probe = call_probe(&path);
    assert_eq!(probe["isValid"], true, "{probe}");
    assert_eq!(probe["encryption"], "encrypted");
    assert_eq!(probe["partitionCount"], 2);

    let meta = b"synthetic CIA footer";
    cia[20..24].copy_from_slice(&(meta.len() as u32).to_le_bytes());
    cia.extend_from_slice(meta);
    fs::write(&path, &cia).unwrap();
    let (rc, result) = run_job_via_ffi(serde_json::json!({
        "inputPath": path.to_string_lossy(),
        "outputDirectory": dir.path().join("out").to_string_lossy(),
        "outputFormat": "cia",
        "verifyOutput": true,
        "allowOnlineSeed": false
    }));
    assert_eq!(rc, CORE_OK, "{result}");
    assert_eq!(result["status"], "completed");
    assert_eq!(result["verified"], true);
    let output = fs::read(result["outputPath"].as_str().unwrap()).unwrap();
    assert!(output.ends_with(meta));

    cia.truncate(cia.len() - meta.len() - 1);
    fs::write(&path, &cia).unwrap();
    assert_eq!(call_probe(&path)["isValid"], false);
}

#[test]
fn decrypts_seed_crypto_using_local_seeddb() {
    let dir = TempDir::new().unwrap();
    let tid_be = [0x00, 0x04, 0x00, 0x00, 0x00, 0x1B, 0x50, 0x00];
    let mut tid_le = tid_be;
    tid_le.reverse();
    let seed = [0x77u8; 16];

    // Write local seeddb.bin (16B header + 32B entry)
    let mut seeddb = vec![0u8; 48];
    seeddb[0..4].copy_from_slice(&1u32.to_le_bytes());
    seeddb[16..24].copy_from_slice(&tid_le);
    seeddb[24..40].copy_from_slice(&seed);
    let seeddb_path = dir.path().join("seeddb.bin");
    fs::write(&seeddb_path, &seeddb).unwrap();

    let fixture = build_encrypted_ncch(tid_be, 10, Some(seed), true);
    let ncsd = wrap_ncsd(tid_be, &[&fixture.ncch_bytes]);
    let in_path = dir.path().join("SeedGame.3ds");
    let out_dir = dir.path().join("out");
    fs::write(&in_path, &ncsd).unwrap();

    let (rc, res) = run_job_via_ffi(serde_json::json!({
        "inputPath": in_path.to_string_lossy(),
        "outputDirectory": out_dir.to_string_lossy(),
        "outputFormat": "auto",
        "verifyOutput": true,
        "seeddbPath": seeddb_path.to_string_lossy(),
        "allowOnlineSeed": false
    }));
    assert_eq!(rc, CORE_OK);
    let out_bytes = fs::read(res["outputPath"].as_str().unwrap()).unwrap();
    assert_ncch_matches_fixture(&out_bytes[0x4000..], &fixture);
}

#[test]
fn handles_skip_conflict_unsupported_and_cancel_without_clobbering() {
    let dir = TempDir::new().unwrap();
    let out_dir = dir.path().join("out");
    fs::create_dir_all(&out_dir).unwrap();

    // Already decrypted NCSD -> skipped
    let tid = [0x00, 0x04, 0x00, 0x00, 0x00, 0x05, 0x5E, 0x00];
    let dec_fix = build_encrypted_ncch(tid, 0, None, false);
    let dec_ncsd = wrap_ncsd(tid, &[&dec_fix.ncch_bytes]);
    let dec_path = dir.path().join("AlreadyDec.3ds");
    fs::write(&dec_path, &dec_ncsd).unwrap();

    let (rc_skip, res_skip) = run_job_via_ffi(serde_json::json!({
        "inputPath": dec_path.to_string_lossy(),
        "outputDirectory": out_dir.to_string_lossy(),
        "outputFormat": "auto",
        "allowOnlineSeed": false
    }));
    assert_eq!(rc_skip, CORE_OK);
    assert_eq!(res_skip["status"], "skipped");

    // Unsupported conversion: .3ds -> .cia
    let (rc_unsup, _) = run_job_via_ffi(serde_json::json!({
        "inputPath": dec_path.to_string_lossy(),
        "outputDirectory": out_dir.to_string_lossy(),
        "outputFormat": "cia",
        "allowOnlineSeed": false
    }));
    assert_eq!(rc_unsup, CORE_ERR_UNSUPPORTED);

    // Output already exists -> skipped without overwriting
    let enc_fix = build_encrypted_ncch(tid, 0, None, true);
    let enc_ncsd = wrap_ncsd(tid, &[&enc_fix.ncch_bytes]);
    let enc_path = dir.path().join("ConflictGame.3ds");
    fs::write(&enc_path, &enc_ncsd).unwrap();
    let existing_out = out_dir.join("ConflictGame-decrypted.cci");
    fs::write(&existing_out, b"KEEP_EXISTING").unwrap();

    let (rc_conflict, res_conflict) = run_job_via_ffi(serde_json::json!({
        "inputPath": enc_path.to_string_lossy(),
        "outputDirectory": out_dir.to_string_lossy(),
        "outputFormat": "auto",
        "allowOnlineSeed": false
    }));
    assert_eq!(rc_conflict, CORE_OK);
    assert_eq!(res_conflict["status"], "skipped");
    assert_eq!(
        res_conflict["outputPath"].as_str(),
        Some(existing_out.to_string_lossy().as_ref())
    );
    assert_eq!(fs::read(&existing_out).unwrap(), b"KEEP_EXISTING");

    // Cooperative cancel cleans up temp files and leaves no partial output
    let cancel_path = dir.path().join("CancelGame.3ds");
    fs::write(&cancel_path, &enc_ncsd).unwrap();
    let req_c = CString::new(
        serde_json::json!({
            "inputPath": cancel_path.to_string_lossy(),
            "outputDirectory": out_dir.to_string_lossy(),
            "outputFormat": "auto",
            "allowOnlineSeed": false
        })
        .to_string(),
    )
    .unwrap();
    let mut job_ptr = ptr::null_mut();
    assert_eq!(core_job_create(req_c.as_ptr(), &mut job_ptr), CORE_OK);
    core_job_cancel(job_ptr);
    let handle_ref = unsafe { &*(job_ptr as *const JobHandle) };
    assert!(handle_ref.cancelled.load(Ordering::Acquire));
    let rc_cancel = core_job_run(job_ptr);
    assert_eq!(rc_cancel, CORE_ERR_CANCELLED);
    core_job_destroy(job_ptr);
    assert!(!out_dir.join("CancelGame-decrypted.cci").exists());
}

#[test]
fn decrypts_multi_chunk_5mb_cia_content_with_cidx_nonzero() {
    let dir = TempDir::new().unwrap();
    let out_dir = dir.path().join("out");
    let tid = [0x00, 0x04, 0x00, 0x0E, 0x00, 0x05, 0x5E, 0x00];

    // Build an NCCH with 5 MiB RomFS (> 4 MiB CHUNK_SIZE) to test multi-chunk CTR & CBC chaining
    let mut fix0 = build_encrypted_ncch(tid, 0, None, true);
    let mut fix1 = build_encrypted_ncch(tid, 1, None, true);
    // Expand fix1 RomFS to 5 MiB (10240 media units)
    let romfs_units: u32 = 10240;
    let mut big_romfs = vec![0u8; (romfs_units as usize) * 512];
    for (i, b) in big_romfs.iter_mut().enumerate() {
        *b = ((i * 31 + 7) & 0xFF) as u8;
    }
    let romfs_hash = sha256_bytes(&big_romfs[..512]);
    let mut hdr = [0u8; 512];
    hdr.copy_from_slice(&fix1.ncch_bytes[..512]);
    let romfs_off_units = u32::from_le_bytes(hdr[0x1B0..0x1B4].try_into().unwrap());
    let total_units = romfs_off_units + romfs_units;
    hdr[0x104..0x108].copy_from_slice(&total_units.to_le_bytes());
    hdr[0x1B4..0x1B8].copy_from_slice(&romfs_units.to_le_bytes());
    hdr[0x1E0..0x200].copy_from_slice(&romfs_hash);

    let parsed = NcchHeader::parse(hdr).unwrap();
    let key_y = parsed.key_y_orig();
    let key_sec = scramble_key(KEY_SLOTS_X[extra_keyslot_index(1)], key_y).to_be_bytes();
    let ctr_romfs = ncch_aes_counter(&parsed, NcchSection::RomFs);
    let mut enc_big_romfs = big_romfs.clone();
    new_aes128_ctr(&key_sec, &ctr_romfs)
        .unwrap()
        .apply_keystream(&mut enc_big_romfs);

    let exefs_end = (romfs_off_units as usize) * 512;
    let mut big_ncch = Vec::with_capacity((total_units as usize) * 512);
    big_ncch.extend_from_slice(&hdr);
    big_ncch.extend_from_slice(&fix1.ncch_bytes[512..exefs_end]);
    big_ncch.extend_from_slice(&enc_big_romfs);
    fix1.ncch_bytes = big_ncch;
    fix1.romfs = big_romfs;

    let upd_cia = wrap_cia(
        tid,
        5120,
        &[
            (0, true, &fix0.ncch_bytes),
            (1, true, &fix1.ncch_bytes),
        ],
    );
    let in_path = dir.path().join("BigUpdate.cia");
    fs::write(&in_path, &upd_cia).unwrap();

    let (rc, res) = run_job_via_ffi(serde_json::json!({
        "inputPath": in_path.to_string_lossy(),
        "outputDirectory": out_dir.to_string_lossy(),
        "outputFormat": "auto",
        "verifyOutput": true,
        "allowOnlineSeed": false
    }));
    assert_eq!(rc, CORE_OK);
    let out_path = Path::new(res["outputPath"].as_str().unwrap());
    assert!(out_path.to_string_lossy().ends_with(" (Update)-decrypted.cia"));

    // Verify content 1 (cidx=1) decrypted bytes match 5 MiB plaintext exactly
    let out_bytes = fs::read(out_path).unwrap();
    let hdr_aligned = 64usize;
    let cert_aligned = 64usize;
    let tik_aligned = 0x200usize;
    let tmd_len = 0xB04 + 2 * 48;
    let tmd_aligned = align64(tmd_len as u64) as usize;
    let c0_off = hdr_aligned + cert_aligned + tik_aligned + tmd_aligned;
    let c1_off = c0_off + (align64(fix0.ncch_bytes.len() as u64) as usize);
    assert_ncch_matches_fixture(&out_bytes[c0_off..c0_off + fix0.ncch_bytes.len()], &fix0);
    assert_ncch_matches_fixture(&out_bytes[c1_off..c1_off + fix1.ncch_bytes.len()], &fix1);
    let _ = &mut fix0;
}
