use hmac::{Hmac, Mac};
use qrcode::{render::unicode, QrCode};
use rand::{rngs::OsRng, RngCore};
use sha1::Sha1;
use subtle::ConstantTimeEq;
use zeroize::Zeroizing;

type HmacSha1 = Hmac<Sha1>;

const B32: &[u8; 32] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZ234567";

pub fn base32_encode(bytes: &[u8]) -> String {
    let mut bits: u32 = 0;
    let mut value: u32 = 0;
    let mut out = String::new();
    for &b in bytes {
        value = (value << 8) | (b as u32);
        bits += 8;
        while bits >= 5 {
            out.push(B32[((value >> (bits - 5)) & 31) as usize] as char);
            bits -= 5;
        }
    }
    if bits > 0 {
        out.push(B32[((value << (5 - bits)) & 31) as usize] as char);
    }
    out
}

pub fn base32_decode(text: &str) -> Option<Zeroizing<Vec<u8>>> {
    let clean: String = text
        .chars()
        .filter(|c| !matches!(c, '=' | ' ' | '-' | '\t' | '\n' | '\r'))
        .map(|c| c.to_ascii_uppercase())
        .collect();
    if clean.len() < 16 || clean.len() > 128 {
        return None;
    }
    let mut bits: u32 = 0;
    let mut value: u32 = 0;
    let mut out = Vec::with_capacity(clean.len() * 5 / 8);
    for ch in clean.bytes() {
        let idx = B32.iter().position(|&b| b == ch)? as u32;
        value = (value << 5) | idx;
        bits += 5;
        if bits >= 8 {
            out.push(((value >> (bits - 8)) & 0xff) as u8);
            bits -= 8;
        }
    }
    Some(Zeroizing::new(out))
}

pub fn generate_totp_secret() -> Zeroizing<String> {
    let mut buf = Zeroizing::new([0u8; 20]);
    OsRng.fill_bytes(&mut *buf);
    Zeroizing::new(base32_encode(&*buf))
}

pub fn totp_code_raw(key: &[u8], now_ms: u64, step_offset: i64) -> (String, i64) {
    let step = (now_ms / 30_000) as i64 + step_offset;
    let mut mac = HmacSha1::new_from_slice(key).expect("HMAC accepts any key length");
    mac.update(&step.to_be_bytes());
    let digest = mac.finalize().into_bytes();
    let offset = (digest[digest.len() - 1] & 0x0f) as usize;
    let binary = (((digest[offset] & 0x7f) as u32) << 24)
        | ((digest[offset + 1] as u32) << 16)
        | ((digest[offset + 2] as u32) << 8)
        | (digest[offset + 3] as u32);
    let code = format!("{:06}", binary % 1_000_000);
    (code, step)
}

pub fn totp_code(secret_b32: &str, now_ms: u64, step_offset: i64) -> Option<(String, i64)> {
    let key = base32_decode(secret_b32)?;
    if key.len() < 10 {
        return None;
    }
    Some(totp_code_raw(&key, now_ms, step_offset))
}

/// Verify a 6-digit TOTP token within +/- window_steps using constant-time comparison.
pub fn verify_totp_step(secret_b32: &str, token: &str, now_ms: u64, window_steps: i64) -> Option<i64> {
    let clean = token.trim();
    if clean.len() != 6 || !clean.bytes().all(|b| b.is_ascii_digit()) {
        return None;
    }
    let key = base32_decode(secret_b32)?;
    if key.len() < 10 {
        return None;
    }
    let mut matched = None;
    for offset in -window_steps..=window_steps {
        let (code, step) = totp_code_raw(&key, now_ms, offset);
        if bool::from(code.as_bytes().ct_eq(clean.as_bytes())) {
            matched = Some(step);
        }
    }
    matched
}

fn pct_encode(s: &str) -> String {
    let mut out = String::new();
    for b in s.bytes() {
        if b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_' | b'.' | b'~') {
            out.push(b as char);
        } else {
            out.push_str(&format!("%{:02X}", b));
        }
    }
    out
}

pub fn build_totp_uri(secret: &str, account: &str, issuer: &str) -> String {
    let label = pct_encode(&format!("{}:{}", issuer, account));
    format!(
        "otpauth://totp/{}?secret={}&issuer={}&algorithm=SHA1&digits=6&period=30",
        label,
        pct_encode(secret),
        pct_encode(issuer)
    )
}

pub fn render_terminal_qr(uri: &str) -> Option<String> {
    let code = QrCode::new(uri.as_bytes()).ok()?;
    Some(
        code.render::<unicode::Dense1x2>()
            .quiet_zone(true)
            .build(),
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn rfc6238_sha1_vector_matches() {
        // RFC 6238 test key "12345678901234567890" at T = 59s -> 94287082 -> last 6 = 287082
        let key = b"12345678901234567890";
        let (code, step) = totp_code_raw(key, 59_000, 0);
        assert_eq!(code, "287082");
        assert_eq!(step, 1);

        let b32 = base32_encode(key);
        assert_eq!(verify_totp_step(&b32, "287082", 59_000, 0), Some(1));
        assert_eq!(verify_totp_step(&b32, "000000", 59_000, 0), None);
    }

    #[test]
    fn base32_round_trip() {
        let secret = generate_totp_secret();
        let decoded = base32_decode(&secret).unwrap();
        assert_eq!(base32_encode(&decoded), *secret);
    }
}
