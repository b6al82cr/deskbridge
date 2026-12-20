//! Dedicated password for exiting privacy mode locally (Ctrl+P on the
//! controlled computer). Stored as a salted SHA-256 hash in a synced option,
//! completely independent from the remote-control permanent password.

use hbb_common::{
    config::{compute_permanent_password_h1, Config},
    rand::{rngs::OsRng, RngCore},
};

/// Option key storing the salted hash of the local privacy-mode exit password.
pub const OPTION_KEY: &str = "deskbridge-privacy-exit-password";

const SALT_LEN: usize = 16;
const H1_LEN: usize = 32;
const MAX_PASSWORD_LEN: usize = 128;

fn hex_encode(bytes: &[u8]) -> String {
    let mut out = String::with_capacity(bytes.len() * 2);
    for byte in bytes {
        out.push_str(&format!("{:02x}", byte));
    }
    out
}

fn hex_decode(text: &str) -> Option<Vec<u8>> {
    if text.len() % 2 != 0 {
        return None;
    }
    (0..text.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(&text[i..i + 2], 16).ok())
        .collect()
}

/// Encodes a new password into the stored format. An empty password clears it.
pub fn encode_password(password: &str) -> Result<String, String> {
    if password.is_empty() {
        return Ok(String::new());
    }
    if password.len() > MAX_PASSWORD_LEN {
        return Err("password too long".to_owned());
    }
    let mut salt = [0u8; SALT_LEN];
    let mut rng = OsRng;
    rng.fill_bytes(&mut salt);
    let salt_hex = hex_encode(&salt);
    let h1 = compute_permanent_password_h1(password, &salt_hex);
    Ok(format!("v1:{}:{}", salt_hex, hex_encode(&h1)))
}

fn decode_storage(storage: &str) -> Option<(String, Vec<u8>)> {
    let rest = storage.strip_prefix("v1:")?;
    let (salt, h1) = rest.split_once(':')?;
    if salt.len() != SALT_LEN * 2 {
        return None;
    }
    let h1 = hex_decode(h1)?;
    if h1.len() != H1_LEN {
        return None;
    }
    Some((salt.to_owned(), h1))
}

fn constant_time_eq(a: &[u8], b: &[u8]) -> bool {
    if a.len() != b.len() {
        return false;
    }
    let mut diff = 0u8;
    for (x, y) in a.iter().zip(b.iter()) {
        diff |= x ^ y;
    }
    diff == 0
}

/// Whether a privacy-mode exit password has been configured.
pub fn is_configured() -> bool {
    decode_storage(&Config::get_option(OPTION_KEY)).is_some()
}

/// Verifies `input` against the stored privacy password.
/// Returns `None` when no privacy password is configured.
pub fn verify(input: &str) -> Option<bool> {
    let storage = Config::get_option(OPTION_KEY);
    let (salt, stored) = decode_storage(&storage)?;
    if input.is_empty() {
        return Some(false);
    }
    let h1 = compute_permanent_password_h1(input, &salt);
    Some(constant_time_eq(&h1, &stored))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn encode_and_decode_round_trip() {
        let encoded = encode_password("Abcd1234").unwrap();
        let (salt, h1) = decode_storage(&encoded).unwrap();
        assert_eq!(salt.len(), SALT_LEN * 2);
        let expected = compute_permanent_password_h1("Abcd1234", &salt);
        assert!(constant_time_eq(&expected, &h1));
        let wrong = compute_permanent_password_h1("Abcd12345", &salt);
        assert!(!constant_time_eq(&wrong, &h1));
    }

    #[test]
    fn empty_password_clears() {
        assert_eq!(encode_password("").unwrap(), "");
        assert!(decode_storage("").is_none());
        assert!(decode_storage("v1:zz:zz").is_none());
    }
}
