//! Signs finished versions of the app:  release <key file> <file>...
//!
//! Writes `<file>.sig` next to each file. The key is made at the first start.

use std::path::{Path, PathBuf};

use husnexa_engine::{is_signed, load_key_file, sign};

fn main() -> anyhow::Result<()> {
    let mut arguments = std::env::args_os().skip(1).map(PathBuf::from);
    let place = arguments.next().expect("key file");
    // A damaged key must be restored from the copy, not silently replaced: no installed app would know a new one.
    anyhow::ensure!(!place.exists() || std::fs::read(&place)?.len() == 32, "the key file is damaged");
    let key = load_key_file(&place)?;
    println!("public key {}", key.public());
    for file in arguments {
        let signature = sign(&key, &file)?;
        anyhow::ensure!(is_signed(&file, &signature)?, "the app does not know this key");
        let mut name = file.into_os_string();
        name.push(".sig");
        std::fs::write(&name, signature)?;
        println!("signed {}", Path::new(&name).display());
    }
    Ok(())
}
