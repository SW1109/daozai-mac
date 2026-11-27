// 岛仔逻辑核心（Rust，core/）的 C 接口。与 core/src/lib.rs 保持一致。
#ifndef DAOZAI_CORE_H
#define DAOZAI_CORE_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// 核心库版本（静态字符串，无需释放）。
const char *daozai_core_version(void);

/// 农历日期，例如「十月十四」。超出 1901–2100 年或日期无效时返回 NULL。用 daozai_string_free 释放。
char *daozai_lunar_label(int32_t year, uint32_t month, uint32_t day);

/// 当天节气，例如「小雪」；不是节气返回 NULL。用 daozai_string_free 释放。
char *daozai_solar_term(int32_t year, uint32_t month, uint32_t day);

/// 从邮件主题和正文提取验证码；找不到返回 NULL。out_score 可为 NULL。用 daozai_string_free 释放。
char *daozai_otp_extract(const char *subject, const char *body, int32_t *out_score);

/// 释放本库返回的字符串。
void daozai_string_free(char *text);

#ifdef __cplusplus
}
#endif

#endif
