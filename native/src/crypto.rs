use aes::cipher::{BlockDecryptMut, KeyIvInit, StreamCipher};
use aes::Aes128;
use block_padding::NoPadding;
use sha2::{Digest, Sha256};

use crate::error::CoreError;

pub type Aes128Cbc = cbc::Decryptor<Aes128>;
pub type Aes128Ctr = ctr::Ctr128BE<Aes128>;

pub const COMMON_KEYS: [[u8; 16]; 6] = [
    [
        0x64, 0xc5, 0xfd, 0x55, 0xdd, 0x3a, 0xd9, 0x88, 0x32, 0x5b, 0xaa, 0xec, 0x52, 0x43, 0xdb,
        0x98,
    ],
    [
        0x4a, 0xaa, 0x3d, 0x0e, 0x27, 0xd4, 0xd7, 0x28, 0xd0, 0xb1, 0xb4, 0x33, 0xf0, 0xf9, 0xcb,
        0xc8,
    ],
    [
        0xfb, 0xb0, 0xef, 0x8c, 0xdb, 0xb0, 0xd8, 0xe4, 0x53, 0xcd, 0x99, 0x34, 0x43, 0x71, 0x69,
        0x7f,
    ],
    [
        0x25, 0x95, 0x9b, 0x7a, 0xd0, 0x40, 0x9f, 0x72, 0x68, 0x41, 0x98, 0xba, 0x2e, 0xcd, 0x7d,
        0xc6,
    ],
    [
        0x7a, 0xda, 0x22, 0xca, 0xff, 0xc4, 0x76, 0xcc, 0x82, 0x97, 0xa0, 0xc7, 0xce, 0xee, 0xeb,
        0xe0 ^ 0x5e, // 0xbe
    ],
    [
        0xa5, 0x05, 0x1c, 0xa1, 0xb3, 0x7d, 0xcf, 0x3a, 0xfb, 0xcf, 0x8c, 0xc1, 0xed, 0xd9, 0xce,
        0x02,
    ],
];

// Hardware/retail keyslots documented on 3dbrew.
pub const KEY_X_0X2C: u128 = 0xB98E95CECA3E4D171F76A94DE934C053;
pub const KEY_X_0X25: u128 = 0xCEE7D8AB30C00DAE850EF5E382AC5AF3;
pub const KEY_X_0X18: u128 = 0x82E9C9BEBFB8BDB875ECC0A07D474374;
pub const KEY_X_0X1B: u128 = 0x45AD04953992C7C893724A9A7BCE6182;
pub const FIXED_SYSTEM_KEY: u128 = 0x527CE630A9CA305F3696F3CDE954194B;
const SCRAMBLE_CONST: u128 = 0x1FF9E9AAC5FE0408024591DC5D52768A;

pub const KEY_SLOTS_X: [u128; 4] = [KEY_X_0X2C, KEY_X_0X25, KEY_X_0X18, KEY_X_0X1B];

pub fn extra_keyslot_index(flag3: u8) -> usize {
    match flag3 {
        0 => 0,
        1 => 1,
        10 => 2,
        11 => 3,
        _ => 0,
    }
}

pub fn scramble_key(key_x: u128, key_y: u128) -> u128 {
    let x_rot = key_x.rotate_left(2);
    let added = (x_rot ^ key_y).wrapping_add(SCRAMBLE_CONST);
    added.rotate_left(87)
}

pub fn gen_cia_iv(cidx: u16) -> [u8; 16] {
    let mut iv = [0u8; 16];
    iv[0..2].copy_from_slice(&cidx.to_be_bytes());
    iv
}

pub fn aes128_cbc_decrypt_in_place(
    key: &[u8; 16],
    iv: &[u8; 16],
    data: &mut [u8],
) -> Result<(), CoreError> {
    if data.is_empty() {
        return Ok(());
    }
    if data.len() % 16 != 0 {
        return Err(CoreError::Crypto(format!(
            "AES-CBC 解密数据长度不是 16 字节对齐（{} bytes）",
            data.len()
        )));
    }
    let dec = Aes128Cbc::new_from_slices(key, iv)
        .map_err(|e| CoreError::Crypto(format!("初始化 AES-CBC 解密器失败：{e}")))?;
    dec.decrypt_padded_mut::<NoPadding>(data)
        .map_err(|e| CoreError::Crypto(format!("AES-CBC 解密失败：{e}")))?;
    Ok(())
}

pub fn new_aes128_ctr(key: &[u8; 16], ctr: &[u8; 16]) -> Result<Aes128Ctr, CoreError> {
    Aes128Ctr::new_from_slices(key, ctr)
        .map_err(|e| CoreError::Crypto(format!("初始化 AES-CTR 解密器失败：{e}")))
}

pub fn apply_ctr(key: &[u8; 16], ctr: &[u8; 16], data: &mut [u8]) -> Result<(), CoreError> {
    let mut cipher = new_aes128_ctr(key, ctr)?;
    cipher.apply_keystream(data);
    Ok(())
}

pub fn sha256_bytes(data: &[u8]) -> [u8; 32] {
    let mut hasher = Sha256::new();
    hasher.update(data);
    hasher.finalize().into()
}

pub fn hex_encode_upper(bytes: &[u8]) -> String {
    const HEX: &[u8; 16] = b"0123456789ABCDEF";
    let mut out = String::with_capacity(bytes.len() * 2);
    for &b in bytes {
        out.push(HEX[(b >> 4) as usize] as char);
        out.push(HEX[(b & 0x0F) as usize] as char);
    }
    out
}

pub fn hex_encode_lower(bytes: &[u8]) -> String {
    const HEX: &[u8; 16] = b"0123456789abcdef";
    let mut out = String::with_capacity(bytes.len() * 2);
    for &b in bytes {
        out.push(HEX[(b >> 4) as usize] as char);
        out.push(HEX[(b & 0x0F) as usize] as char);
    }
    out
}
