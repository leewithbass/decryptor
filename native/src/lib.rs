pub mod crypto;
pub mod error;
pub mod job;
pub mod ncch;
pub mod probe;
pub mod seed;
pub mod writer;

use std::ffi::{c_char, c_void, CStr, CString};
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::path::Path;
use std::sync::atomic::Ordering;

use crate::error::{CORE_ERR_INTERNAL, CORE_ERR_INVALID_ARG, CORE_OK};
use crate::job::{JobHandle, JobRequest};
use crate::probe::probe_file;

fn cstr_to_str<'a>(ptr: *const c_char) -> Result<&'a str, i32> {
    if ptr.is_null() {
        return Err(CORE_ERR_INVALID_ARG);
    }
    unsafe { CStr::from_ptr(ptr) }
        .to_str()
        .map_err(|_| CORE_ERR_INVALID_ARG)
}

fn write_cstring_out(out: *mut *mut c_char, value: &str) -> i32 {
    if out.is_null() {
        return CORE_ERR_INVALID_ARG;
    }
    let sanitized = value.replace('\0', "");
    match CString::new(sanitized) {
        Ok(cstr) => {
            unsafe { *out = cstr.into_raw() };
            CORE_OK
        }
        Err(_) => CORE_ERR_INTERNAL,
    }
}

#[no_mangle]
pub extern "C" fn core_probe(path: *const c_char, result_json: *mut *mut c_char) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        if result_json.is_null() {
            return CORE_ERR_INVALID_ARG;
        }
        unsafe { *result_json = std::ptr::null_mut() };

        let path_str = match cstr_to_str(path) {
            Ok(s) => s,
            Err(code) => return code,
        };
        let info = probe_file(Path::new(path_str));
        match serde_json::to_string(&info) {
            Ok(json) => write_cstring_out(result_json, &json),
            Err(_) => CORE_ERR_INTERNAL,
        }
    }))
    .unwrap_or(CORE_ERR_INTERNAL)
}

#[no_mangle]
pub extern "C" fn core_job_create(request_json: *const c_char, job: *mut *mut c_void) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        if job.is_null() {
            return CORE_ERR_INVALID_ARG;
        }
        unsafe { *job = std::ptr::null_mut() };

        let json_str = match cstr_to_str(request_json) {
            Ok(s) => s,
            Err(code) => return code,
        };
        let req: JobRequest = match serde_json::from_str(json_str) {
            Ok(r) => r,
            Err(_) => return CORE_ERR_INVALID_ARG,
        };
        let boxed = Box::new(JobHandle::new(req));
        unsafe { *job = Box::into_raw(boxed) as *mut c_void };
        CORE_OK
    }))
    .unwrap_or(CORE_ERR_INTERNAL)
}

#[no_mangle]
pub extern "C" fn core_job_run(job: *mut c_void) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        if job.is_null() {
            return CORE_ERR_INVALID_ARG;
        }
        let handle = unsafe { &*(job as *const JobHandle) };
        handle.run()
    }))
    .unwrap_or(CORE_ERR_INTERNAL)
}

#[no_mangle]
pub extern "C" fn core_job_progress(
    job: *mut c_void,
    done: *mut u64,
    total: *mut u64,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        if job.is_null() || done.is_null() || total.is_null() {
            return CORE_ERR_INVALID_ARG;
        }
        let handle = unsafe { &*(job as *const JobHandle) };
        unsafe {
            *done = handle.done_bytes.load(Ordering::Acquire);
            *total = handle.total_bytes.load(Ordering::Acquire);
        }
        CORE_OK
    }))
    .unwrap_or(CORE_ERR_INTERNAL)
}

#[no_mangle]
pub extern "C" fn core_job_result(job: *mut c_void, result_json: *mut *mut c_char) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        if job.is_null() || result_json.is_null() {
            return CORE_ERR_INVALID_ARG;
        }
        unsafe { *result_json = std::ptr::null_mut() };

        let handle = unsafe { &*(job as *const JobHandle) };
        let guard = match handle.result.lock() {
            Ok(g) => g,
            Err(_) => return CORE_ERR_INTERNAL,
        };
        let Some(ref res) = *guard else {
            return CORE_ERR_INVALID_ARG;
        };
        match serde_json::to_string(res) {
            Ok(json) => write_cstring_out(result_json, &json),
            Err(_) => CORE_ERR_INTERNAL,
        }
    }))
    .unwrap_or(CORE_ERR_INTERNAL)
}

#[no_mangle]
pub extern "C" fn core_job_cancel(job: *mut c_void) {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        if !job.is_null() {
            let handle = unsafe { &*(job as *const JobHandle) };
            handle.cancelled.store(true, Ordering::Release);
        }
    }));
}

#[no_mangle]
pub extern "C" fn core_job_destroy(job: *mut c_void) {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        if !job.is_null() {
            unsafe {
                drop(Box::from_raw(job as *mut JobHandle));
            }
        }
    }));
}

#[no_mangle]
pub extern "C" fn core_free(ptr: *mut c_void) {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        if !ptr.is_null() {
            unsafe {
                drop(CString::from_raw(ptr as *mut c_char));
            }
        }
    }));
}
