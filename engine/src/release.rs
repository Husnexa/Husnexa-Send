//! A new version of the app is only installed when it was signed with the key of its maker.

use std::io;
use std::path::Path;

use anyhow::{Context, Result};
use iroh::{PublicKey, SecretKey, Signature};

/// Belongs to the key in `husnexa-send-key/release.key`, which never leaves the maker's computer.
const MAKER: &str = "6530f9cda7065f5042de8cbf668d8c6eccf395365e4fc6686f13af1c6b5563cc";

fn statement(file: &Path) -> io::Result<Vec<u8>> {
    let mut hash = blake3::Hasher::new();
    io::copy(&mut std::fs::File::open(file)?, &mut hash)?;
    Ok(format!("husnexa send release {}", hash.finalize().to_hex()).into_bytes())
}

pub fn sign(key: &SecretKey, file: &Path) -> Result<String> {
    let bytes = key.sign(&statement(file)?).to_bytes();
    Ok(bytes.iter().map(|b| format!("{b:02x}")).collect())
}

pub fn is_signed(file: &Path, signature: &str) -> Result<bool> {
    let maker: PublicKey = MAKER.parse().context("bad_key")?;
    let digits = signature.trim().as_bytes();
    let bytes: Option<Vec<u8>> = digits
        .chunks(2)
        .map(|pair| u8::from_str_radix(std::str::from_utf8(pair).ok()?, 16).ok())
        .collect();
    let Some(bytes) = bytes.and_then(|b| <[u8; 64]>::try_from(b).ok()) else { return Ok(false) };
    Ok(maker.verify(&statement(file)?, &Signature::from_bytes(&bytes)).is_ok())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_the_maker_can_release() {
        let dir = tempfile::tempdir().unwrap();
        let file = dir.path().join("setup.exe");
        std::fs::write(&file, "new version").unwrap();
        let other = sign(&SecretKey::generate(), &file).unwrap();
        assert!(!is_signed(&file, &other).unwrap());
        assert!(!is_signed(&file, "").unwrap());
        assert!(!is_signed(&file, "not a signature").unwrap());
    }
}
