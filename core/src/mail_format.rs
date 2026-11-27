//! 岛仔 src/mail_format.rs 的子集：验证码提取用到的 HTML 实体解码与隐藏块过滤。
//! 两个函数原样复制自上游（v0.6.70）。邮件模块整体迁入时，用上游完整文件替换本文件。

pub(crate) fn decode(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    let mut rest = text;
    while let Some(index) = rest.find('&') {
        out.push_str(&rest[..index]);
        let tail = &rest[index..];
        let end = tail.as_bytes().iter().take(11).position(|&byte| byte == b';');
        let Some(end) = end else {
            out.push('&');
            rest = &tail[1..];
            continue;
        };
        let entity = &tail[1..end];
        let decoded = match entity {
            "nbsp" | "#160" | "ensp" | "emsp" | "thinsp" | "#8194" | "#8195" | "#8201" => Some(' '),
            "amp" => Some('&'),
            "lt" => Some('<'),
            "gt" => Some('>'),
            "quot" => Some('"'),
            "apos" | "#39" => Some('\''),
            "middot" | "#183" | "bull" | "#8226" => Some('·'),
            "mdash" => Some('—'),
            "ndash" => Some('–'),
            "hellip" => Some('…'),
            "copy" => Some('©'),
            "reg" => Some('®'),
            // 零宽字符与软连字符交给 `clean` 统一清除，这里先映射成实体本身。
            "zwnj" => Some('\u{200c}'),
            "zwj" => Some('\u{200d}'),
            "shy" => Some('\u{00ad}'),
            other => other
                .strip_prefix("#x")
                .or_else(|| other.strip_prefix("#X"))
                .and_then(|hex| u32::from_str_radix(hex, 16).ok())
                .or_else(|| other.strip_prefix('#').and_then(|dec| dec.parse::<u32>().ok()))
                .and_then(char::from_u32),
        };
        match decoded {
            Some(ch) => {
                out.push(ch);
                rest = &tail[end + 1..];
            }
            None => {
                out.push('&');
                rest = &tail[1..];
            }
        }
    }
    out.push_str(rest);
    out
}

/// 按元素层级跳过隐藏块，避免嵌套标签提前结束隐藏范围。
pub(crate) fn visible_html(html:&str)->String {
    use std::sync::OnceLock;
    static TAG:OnceLock<regex::Regex>=OnceLock::new();
    static HIDDEN:OnceLock<regex::Regex>=OnceLock::new();
    let tag=TAG.get_or_init(||regex::Regex::new(r#"(?is)<\s*(/?)\s*([a-z][a-z0-9:-]*)\b((?:"[^"]*"|'[^']*'|[^'">])*)>"#).unwrap());
    let hidden=HIDDEN.get_or_init(||regex::Regex::new(r#"(?is)(?:^|\s)hidden(?:\s|=|/|$)|\bstyle\s*=\s*["'][^"']*(?:display\s*:\s*none|mso-hide\s*:\s*all|visibility\s*:\s*hidden)[^"']*["']"#).unwrap());
    let mut out=String::with_capacity(html.len());let mut stack:Vec<String>=Vec::new();let mut cursor=0;
    for cap in tag.captures_iter(html){
        let hit=cap.get(0).unwrap();let name=cap[2].to_ascii_lowercase();let attrs=&cap[3];
        if stack.is_empty(){out.push_str(&html[cursor..hit.start()]);}
        if &cap[1]=="/" {
            if let Some(at)=stack.iter().rposition(|n|n==&name){stack.truncate(at);}
            else if stack.is_empty(){out.push_str(hit.as_str());}
        }else{
            let skip=!stack.is_empty()||hidden.is_match(attrs);
            if !skip{out.push_str(hit.as_str());}
            if skip&&!attrs.trim_end().ends_with('/')&&!matches!(name.as_str(),"area"|"base"|"br"|"col"|"embed"|"hr"|"img"|"input"|"link"|"meta"|"param"|"source"|"track"|"wbr"){stack.push(name);}
        }
        cursor=hit.end();
    }
    if stack.is_empty(){out.push_str(&html[cursor..]);}out
}
