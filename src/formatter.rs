/// Split a reply into UTF-8 byte-bounded LoRa packets on clean word boundaries.
pub fn split_lora_reply(text: &str, max_bytes: usize, max_chunks: usize) -> Vec<String> {
    let clean: String = text
        .replace("\r\n", "\n")
        .replace('\r', "\n")
        .split('\n')
        .map(|line| line.split_whitespace().collect::<Vec<_>>().join(" "))
        .filter(|line| !line.is_empty())
        .collect::<Vec<_>>()
        .join(" · ");

    if clean.is_empty() || max_chunks == 0 || max_bytes < 8 {
        return Vec::new();
    }
    if clean.len() <= max_bytes {
        return vec![clean];
    }

    let mut chunks: Vec<String> = Vec::new();
    let mut current = String::new();
    let mut truncated = false;

    for word in clean.split(' ') {
        let needed = if current.is_empty() {
            word.len()
        } else {
            current.len() + 1 + word.len()
        };
        if needed <= max_bytes {
            if !current.is_empty() {
                current.push(' ');
            }
            current.push_str(word);
            continue;
        }
        if !current.is_empty() {
            chunks.push(std::mem::take(&mut current));
            if chunks.len() >= max_chunks {
                truncated = true;
                break;
            }
        }
        if word.len() <= max_bytes {
            current.push_str(word);
        } else {
            let mut trimmed = String::new();
            for ch in word.chars() {
                if trimmed.len() + ch.len_utf8() > max_bytes.saturating_sub(3) {
                    break;
                }
                trimmed.push(ch);
            }
            trimmed.push_str("...");
            chunks.push(trimmed);
            truncated = true;
            if chunks.len() >= max_chunks {
                break;
            }
        }
    }

    if !current.is_empty() && chunks.len() < max_chunks {
        chunks.push(current);
    } else if !current.is_empty() {
        truncated = true;
    }

    if truncated {
        if let Some(last) = chunks.last_mut() {
            if !last.ends_with("...") {
                while last.len() + 3 > max_bytes && !last.is_empty() {
                    last.pop();
                }
                while last.ends_with(' ') {
                    last.pop();
                }
                last.push_str("...");
            }
        }
    }

    chunks
}

pub fn fmt_bytes_gib(bytes: f64) -> String {
    if !bytes.is_finite() || bytes < 0.0 {
        return "?".into();
    }
    let gib = bytes / (1024.0 * 1024.0 * 1024.0);
    if gib >= 10.0 {
        format!("{:.0}G", gib)
    } else {
        format!("{:.1}G", gib)
    }
}

pub fn fmt_uptime(secs: u64) -> String {
    let d = secs / 86_400;
    let h = (secs % 86_400) / 3600;
    let m = (secs % 3600) / 60;
    if d > 0 {
        format!("{}d{}h", d, h)
    } else if h > 0 {
        format!("{}h{}m", h, m)
    } else {
        format!("{}m", m)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn enforces_utf8_byte_limit_and_chunk_count() {
        let long = format!(
            "MODC status: {}",
            (0..40).map(|i| format!("app{}(running)", i)).collect::<Vec<_>>().join(" ")
        );
        let chunks = split_lora_reply(&long, 154, 2);
        assert_eq!(chunks.len(), 2);
        for c in &chunks {
            assert!(c.len() <= 154, "chunk len {} > 154", c.len());
        }
        assert!(chunks[1].ends_with("..."));
    }
}
