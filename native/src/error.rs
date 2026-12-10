use std::fmt;
use std::io;

pub const CORE_OK: i32 = 0;
pub const CORE_ERR_INVALID_ARG: i32 = -1;
pub const CORE_ERR_IO: i32 = -2;
pub const CORE_ERR_FORMAT: i32 = -3;
pub const CORE_ERR_CRYPTO: i32 = -4;
pub const CORE_ERR_UNSUPPORTED: i32 = -5;
pub const CORE_ERR_CANCELLED: i32 = -6;
pub const CORE_ERR_OUTPUT_EXISTS: i32 = -7;
pub const CORE_ERR_VERIFICATION: i32 = -8;
pub const CORE_ERR_INTERNAL: i32 = -99;

#[derive(Debug)]
pub enum CoreError {
    InvalidArg(String),
    Io(String),
    Format(String),
    Crypto(String),
    Unsupported(String),
    Cancelled,
    OutputExists(String),
    Verification(String),
}

impl CoreError {
    pub fn code(&self) -> i32 {
        match self {
            CoreError::InvalidArg(_) => CORE_ERR_INVALID_ARG,
            CoreError::Io(_) => CORE_ERR_IO,
            CoreError::Format(_) => CORE_ERR_FORMAT,
            CoreError::Crypto(_) => CORE_ERR_CRYPTO,
            CoreError::Unsupported(_) => CORE_ERR_UNSUPPORTED,
            CoreError::Cancelled => CORE_ERR_CANCELLED,
            CoreError::OutputExists(_) => CORE_ERR_OUTPUT_EXISTS,
            CoreError::Verification(_) => CORE_ERR_VERIFICATION,
        }
    }

    pub fn message(&self) -> String {
        match self {
            CoreError::InvalidArg(m)
            | CoreError::Io(m)
            | CoreError::Format(m)
            | CoreError::Crypto(m)
            | CoreError::Unsupported(m)
            | CoreError::OutputExists(m)
            | CoreError::Verification(m) => m.clone(),
            CoreError::Cancelled => "任务已取消".to_string(),
        }
    }
}

impl fmt::Display for CoreError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(&self.message())
    }
}

impl From<io::Error> for CoreError {
    fn from(err: io::Error) -> Self {
        CoreError::Io(format!("文件读写错误：{err}"))
    }
}
