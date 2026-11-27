//! 岛仔 macOS 版逻辑核心。
//!
//! 业务逻辑尽量原样复用岛仔 Windows 版的 Rust 源码；本文件只提供给 Swift 调用的 C 接口。
//! 约定：返回 `*mut c_char` 的函数，结果都要用 [`daozai_string_free`] 释放；返回 NULL 表示无结果。

mod lunar_calendar;
mod mail_format;
pub mod otp;

use chrono::NaiveDate;
use std::ffi::{c_char, CStr, CString};
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::ptr;

fn into_c(text: String) -> *mut c_char {
    CString::new(text).map(CString::into_raw).unwrap_or(ptr::null_mut())
}

/// # Safety
/// `text` 为 NULL 或指向以 NUL 结尾的字符串。
unsafe fn from_c<'a>(text: *const c_char) -> &'a str {
    if text.is_null() {
        return "";
    }
    // SAFETY: 调用方保证指针有效且以 NUL 结尾。
    unsafe { CStr::from_ptr(text) }.to_str().unwrap_or("")
}

/// 任何 panic 都不能越过 C 边界。
fn guarded(f: impl FnOnce() -> *mut c_char) -> *mut c_char {
    catch_unwind(AssertUnwindSafe(f)).unwrap_or(ptr::null_mut())
}

/// 核心库版本，静态字符串，无需释放。
#[no_mangle]
pub extern "C" fn daozai_core_version() -> *const c_char {
    concat!(env!("CARGO_PKG_VERSION"), "\0").as_ptr().cast()
}

/// 农历日期，例如「十月十四」「闰六月初一」。公历 1901–2100 年以外或日期无效时返回 NULL。
#[no_mangle]
pub extern "C" fn daozai_lunar_label(year: i32, month: u32, day: u32) -> *mut c_char {
    guarded(|| {
        NaiveDate::from_ymd_opt(year, month, day)
            .and_then(lunar_calendar::for_date)
            .map(|lunar| into_c(lunar.label))
            .unwrap_or(ptr::null_mut())
    })
}

/// 当天的节气，例如「小雪」；当天不是节气时返回 NULL。
#[no_mangle]
pub extern "C" fn daozai_solar_term(year: i32, month: u32, day: u32) -> *mut c_char {
    guarded(|| {
        NaiveDate::from_ymd_opt(year, month, day)
            .and_then(lunar_calendar::for_date)
            .and_then(|lunar| lunar.solar_term)
            .map(|term| into_c(term.to_string()))
            .unwrap_or(ptr::null_mut())
    })
}

/// 从邮件主题与正文里提取验证码（岛仔的加权打分算法，门槛 65 分）。
/// 找到时返回验证码并把分数写入 `out_score`（可为 NULL）；找不到返回 NULL。
///
/// # Safety
/// `subject`、`body` 为 NULL 或以 NUL 结尾的 UTF-8 字符串；`out_score` 为 NULL 或可写。
#[no_mangle]
pub unsafe extern "C" fn daozai_otp_extract(
    subject: *const c_char,
    body: *const c_char,
    out_score: *mut i32,
) -> *mut c_char {
    guarded(|| {
        // SAFETY: 见函数文档。
        let (subject, body) = unsafe { (from_c(subject), from_c(body)) };
        match otp::extract(subject, body, &[]) {
            Some(code) => {
                if !out_score.is_null() {
                    // SAFETY: 调用方保证 out_score 可写。
                    unsafe { *out_score = code.score };
                }
                into_c(code.text)
            }
            None => ptr::null_mut(),
        }
    })
}

/// 释放本库返回的字符串。传入 NULL 时什么也不做。
///
/// # Safety
/// `text` 必须是本库返回且尚未释放的指针。
#[no_mangle]
pub unsafe extern "C" fn daozai_string_free(text: *mut c_char) {
    if !text.is_null() {
        // SAFETY: 指针来自 CString::into_raw。
        drop(unsafe { CString::from_raw(text) });
    }
}

#[cfg(test)]
mod ffi_tests {
    use super::*;

    fn take(text: *mut c_char) -> Option<String> {
        if text.is_null() {
            return None;
        }
        let value = unsafe { CStr::from_ptr(text) }.to_str().unwrap().to_owned();
        unsafe { daozai_string_free(text) };
        Some(value)
    }

    #[test]
    fn lunar_label_and_solar_term_cross_the_c_boundary() {
        assert_eq!(take(daozai_lunar_label(2026, 11, 22)).as_deref(), Some("十月十四"));
        assert_eq!(take(daozai_solar_term(2026, 11, 22)).as_deref(), Some("小雪"));
        assert_eq!(take(daozai_solar_term(2026, 11, 23)), None);
        assert_eq!(take(daozai_lunar_label(2025, 7, 25)).as_deref(), Some("闰六月初一"));
    }

    #[test]
    fn invalid_or_unsupported_dates_return_null() {
        assert!(daozai_lunar_label(2026, 2, 30).is_null());
        assert!(daozai_lunar_label(1800, 1, 1).is_null());
        assert!(daozai_solar_term(2026, 13, 1).is_null());
    }

    #[test]
    fn otp_extract_returns_code_and_score() {
        let subject = CString::new("【某某】验证码").unwrap();
        let body = CString::new("您的验证码是：834921，10分钟内有效。").unwrap();
        let mut score = 0;
        let code = take(unsafe { daozai_otp_extract(subject.as_ptr(), body.as_ptr(), &mut score) });
        assert_eq!(code.as_deref(), Some("834921"));
        assert!(score >= otp::THRESHOLD);
    }

    #[test]
    fn otp_extract_accepts_null_inputs() {
        assert!(unsafe { daozai_otp_extract(ptr::null(), ptr::null(), ptr::null_mut()) }.is_null());
    }

    #[test]
    fn version_is_a_valid_c_string() {
        let version = unsafe { CStr::from_ptr(daozai_core_version()) }.to_str().unwrap();
        assert_eq!(version, env!("CARGO_PKG_VERSION"));
    }
}
