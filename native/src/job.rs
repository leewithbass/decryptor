use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::Mutex;

use serde::{Deserialize, Serialize};

use crate::error::{CoreError, CORE_OK};
use crate::ncch::ProgressContext;
use crate::probe::probe_file;
use crate::seed::SeedResolver;
use crate::writer::{
    convert_cia_to_cia, convert_cia_to_cci, convert_ncsd_to_cci, verify_output_structure,
};

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct JobRequest {
    pub input_path: String,
    pub output_directory: String,
    #[serde(default = "default_output_format")]
    pub output_format: String, // "auto" | "cci" | "cia"
    #[serde(default = "default_true")]
    pub verify_output: bool,
    #[serde(default)]
    pub organize_by_kind: bool,
    pub seeddb_path: Option<String>,
    #[serde(default = "default_true")]
    pub allow_online_seed: bool,
}

fn default_output_format() -> String {
    "auto".to_string()
}

fn default_true() -> bool {
    true
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct JobResult {
    pub code: i32,
    pub status: String, // "completed" | "skipped" | "cancelled" | "failed"
    pub output_path: Option<String>,
    pub bytes_written: u64,
    pub verified: bool,
    pub message: String,
}

pub struct JobHandle {
    pub request: JobRequest,
    pub done_bytes: AtomicU64,
    pub total_bytes: AtomicU64,
    pub cancelled: AtomicBool,
    pub result: Mutex<Option<JobResult>>,
}

impl JobHandle {
    pub fn new(request: JobRequest) -> Self {
        Self {
            request,
            done_bytes: AtomicU64::new(0),
            total_bytes: AtomicU64::new(0),
            cancelled: AtomicBool::new(false),
            result: Mutex::new(None),
        }
    }

    pub fn run(&self) -> i32 {
        let outcome = self.execute_inner();
        let (code, result_obj) = match outcome {
            Ok(res) => (res.code, res),
            Err(err) => {
                let code = err.code();
                let status = if matches!(err, CoreError::Cancelled) {
                    "cancelled"
                } else {
                    "failed"
                };
                (
                    code,
                    JobResult {
                        code,
                        status: status.to_string(),
                        output_path: None,
                        bytes_written: 0,
                        verified: false,
                        message: err.message(),
                    },
                )
            }
        };

        if let Ok(mut guard) = self.result.lock() {
            *guard = Some(result_obj);
        }
        code
    }

    fn execute_inner(&self) -> Result<JobResult, CoreError> {
        let input_path = Path::new(&self.request.input_path);
        if !input_path.is_file() {
            return Err(CoreError::Io(format!(
                "输入文件不存在：{}",
                input_path.display()
            )));
        }

        let probe = probe_file(input_path);
        if !probe.is_valid {
            return Err(CoreError::Format(
                probe
                    .error_reason
                    .unwrap_or_else(|| "无效或损坏的输入文件".to_string()),
            ));
        }
        self.total_bytes
            .store(probe.size_bytes.max(1), Ordering::Release);

        let target_ext = resolve_target_extension(
            &probe.container_format,
            &probe.title_kind,
            &self.request.output_format,
        )?;

        if probe.encryption == "decrypted" {
            let matches_container = (probe.container_format == "ncsd" && target_ext == "cci")
                || (probe.container_format == "cia" && target_ext == "cia");
            if matches_container {
                self.done_bytes.store(probe.size_bytes, Ordering::Release);
                return Ok(JobResult {
                    code: CORE_OK,
                    status: "skipped".to_string(),
                    output_path: None,
                    bytes_written: 0,
                    verified: false,
                    message: "输入文件已经解密且目标格式一致，已跳过处理".to_string(),
                });
            }
        }

        let output_path = build_output_path(
            input_path,
            &self.request.output_directory,
            &probe.title_kind,
            target_ext,
            self.request.organize_by_kind,
        )?;

        if output_path.exists() {
            self.done_bytes.store(probe.size_bytes, Ordering::Release);
            return Ok(JobResult {
                code: CORE_OK,
                status: "skipped".to_string(),
                output_path: Some(output_path.to_string_lossy().into_owned()),
                bytes_written: 0,
                verified: false,
                message: format!(
                    "输出目录已存在同名文件，已跳过：{}",
                    output_path.display()
                ),
            });
        }

        let mut seed_resolver = SeedResolver::load(
            self.request.seeddb_path.as_deref(),
            self.request.allow_online_seed,
        );
        let progress = ProgressContext {
            done_bytes: &self.done_bytes,
            cancelled: &self.cancelled,
        };

        let (bytes_written, msg) = match (probe.container_format.as_str(), target_ext) {
            ("ncsd", "cci") => convert_ncsd_to_cci(
                input_path,
                &output_path,
                &mut seed_resolver,
                self.request.verify_output,
                &progress,
                &self.total_bytes,
            )?,
            ("cia", "cci") => convert_cia_to_cci(
                input_path,
                &output_path,
                &mut seed_resolver,
                self.request.verify_output,
                &progress,
                &self.total_bytes,
            )?,
            ("cia", "cia") => convert_cia_to_cia(
                input_path,
                &output_path,
                &mut seed_resolver,
                self.request.verify_output,
                &progress,
                &self.total_bytes,
            )?,
            _ => {
                return Err(CoreError::Unsupported(format!(
                    "不支持将 {}（{}）转换为 .{}",
                    probe.container_format, probe.title_kind, target_ext
                )));
            }
        };

        if self.cancelled.load(Ordering::Acquire) {
            let _ = std::fs::remove_file(&output_path);
            return Err(CoreError::Cancelled);
        }

        let mut verified = false;
        if self.request.verify_output {
            if let Err(err) = verify_output_structure(&output_path) {
                let _ = std::fs::remove_file(&output_path);
                return Err(err);
            }
            verified = true;
        }

        let total = self.total_bytes.load(Ordering::Acquire);
        self.done_bytes.store(total, Ordering::Release);

        Ok(JobResult {
            code: CORE_OK,
            status: "completed".to_string(),
            output_path: Some(output_path.to_string_lossy().into_owned()),
            bytes_written,
            verified,
            message: msg,
        })
    }
}

fn resolve_target_extension(
    container_format: &str,
    title_kind: &str,
    output_format: &str,
) -> Result<&'static str, CoreError> {
    match output_format {
        "auto" => match (container_format, title_kind) {
            ("ncsd", _) => Ok("cci"),
            ("cia", "base") => Ok("cci"),
            ("cia", _) => Ok("cia"),
            _ => Err(CoreError::Unsupported(format!(
                "暂不支持直接转换容器格式：{container_format}"
            ))),
        },
        "cci" => match (container_format, title_kind) {
            ("ncsd", _) => Ok("cci"),
            ("cia", "base") => Ok("cci"),
            ("cia", "update") | ("cia", "dlc") => Err(CoreError::Unsupported(
                "更新包与 DLC 无法转换为独立 CCI 格式，请选择「自动识别」或「解密 CIA」".to_string(),
            )),
            ("cia", "unknown") => Err(CoreError::Unsupported(
                "未知类型 CIA 无法自动转换为 CCI，请选择「自动识别」或「解密 CIA」".to_string(),
            )),
            _ => Err(CoreError::Unsupported(format!(
                "暂不支持转换容器格式：{container_format}"
            ))),
        },
        "cia" => match container_format {
            "cia" => Ok("cia"),
            "ncsd" => Err(CoreError::Unsupported(
                "原工具不支持将 3DS / CCI 转为 CIA，请选择「自动识别」或「解密 CCI」".to_string(),
            )),
            _ => Err(CoreError::Unsupported(format!(
                "暂不支持转换容器格式：{container_format}"
            ))),
        },
        other => Err(CoreError::InvalidArg(format!("无效的输出格式参数：{other}"))),
    }
}

fn build_output_path(
    input_path: &Path,
    output_directory: &str,
    title_kind: &str,
    target_ext: &str,
    organize_by_kind: bool,
) -> Result<PathBuf, CoreError> {
    let dir_trimmed = output_directory.trim();
    if dir_trimmed.is_empty() {
        return Err(CoreError::InvalidArg("输出目录不能为空".to_string()));
    }

    let mut base_dir = PathBuf::from(dir_trimmed);
    if organize_by_kind {
        let sub = match title_kind {
            "base" => "本体",
            "update" => "更新",
            "dlc" => "DLC",
            _ => "其他",
        };
        base_dir = base_dir.join(sub);
    }

    let stem = input_path
        .file_stem()
        .and_then(|s| s.to_str())
        .ok_or_else(|| CoreError::InvalidArg("无法解析输入文件名".to_string()))?;

    let suffix = match (title_kind, target_ext) {
        ("update", "cia") => " (Update)-decrypted",
        ("dlc", "cia") => " (DLC)-decrypted",
        _ => "-decrypted",
    };

    Ok(base_dir.join(format!("{stem}{suffix}.{target_ext}")))
}
