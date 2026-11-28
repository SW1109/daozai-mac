# 第三方组件

| 组件 | 用途 | 许可 | 位置 |
|---|---|---|---|
| [岛仔 Daozai](https://github.com/Renly1994/xiaotang-daozai) | 本项目的基础：农历、验证码（Rust 原样复用），岛体轮廓、动效参数、歌词查找与匹配规则、验证码识别、邮箱预设与指引、天气解析与城市搜索（移植），岛仔十二组表情序列图素材（原样使用） | MIT | `core/src/`、`Sources/Daozai/Lyrics/`、`Sources/Daozai/Codes/`、`Sources/Daozai/Mail/`、`Sources/Daozai/Weather/`、`Sources/Daozai/Assets/PetExpressions/` |
| [mediaremote-adapter](https://github.com/ungive/mediaremote-adapter) | 读取任意播放器的「正在播放」 | BSD 3-Clause | `vendor/mediaremote-adapter/`（许可全文见其 `LICENSE`） |
| pulse-mail | 验证码打分词表的参考来源（经岛仔引入） | MIT | `Sources/Daozai/Codes/OTP.swift` |
| [lunar-javascript](https://github.com/6tail/lunar-javascript) | 农历年度数据（经岛仔引入） | MIT | `core/src/lunar_calendar.rs` 文件头 |

天气数据来自 [Open-Meteo](https://open-meteo.com/)（CC BY 4.0），城市搜索使用 Open-Meteo Geocoding（数据来自 GeoNames，CC BY 4.0），自动定位使用 ipwho.is 与 freeipapi.com。

歌词来自网易云音乐、QQ 音乐和 [LRCLIB](https://lrclib.net) 的公开接口，版权归原作者与平台所有，仅缓存在本机用于显示。
