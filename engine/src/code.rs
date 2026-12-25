//! The short code for sending far away: four groups of four letters, such as `K7QM-2XRA-9PTD-WH4C`.
//!
//! The code is a random seed. Both devices make the same key pair from it, so the receiver knows which address to look
//! for and no server has to remember anything. The last letter is a check against typing mistakes.

use iroh::SecretKey;

/// Without letters that look alike: 0 and O, 1, I and L, U and V.
const LETTERS: &[u8; 29] = b"23456789ABCDEFGHJKMNPQRSTWXYZ";
/// 29^15 is about 2^72: nobody can try them all.
const SEED_LETTERS: usize = 15;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Code(String);

fn check_letter(seed: &str) -> char {
    let hash = blake3::derive_key("husnexa send 2026 code check", seed.as_bytes());
    LETTERS[hash[0] as usize % LETTERS.len()] as char
}

/// Random letters, each equally likely.
pub fn random_letters(count: usize) -> String {
    let mut text = String::new();
    while text.len() < count {
        if let Some(letter) = LETTERS.get((rand::random::<u8>() & 31) as usize) {
            text.push(*letter as char);
        }
    }
    text
}

impl Code {
    pub fn random() -> Self {
        let mut seed = random_letters(SEED_LETTERS);
        seed.push(check_letter(&seed));
        Self(seed)
    }

    /// Finds the code in what the user typed or pasted, for example a whole chat message.
    pub fn find(text: &str) -> Option<Self> {
        let clean = |s: &str| -> String {
            s.chars()
                .filter(|c| !matches!(c, '-' | ' ' | '\u{2010}'..='\u{2015}'))
                .collect::<String>()
                .to_ascii_uppercase()
        };
        let valid = |s: &str| {
            s.len() == SEED_LETTERS + 1
                && s.bytes().all(|b| LETTERS.contains(&b))
                && s.ends_with(check_letter(&s[..SEED_LETTERS]))
        };
        let whole = clean(text.trim());
        if valid(&whole) {
            return Some(Self(whole));
        }
        text.split(|c: char| c.is_whitespace() || matches!(c, ':' | '/' | ',' | '.' | '"' | '='))
            .map(clean)
            .find(|word| valid(word))
            .map(Self)
    }

    pub fn key(&self) -> SecretKey {
        SecretKey::from_bytes(&blake3::derive_key(
            "husnexa send 2026 far key",
            self.0.as_bytes(),
        ))
    }
}

/// Shows that a device knows the code without sending it. `session` is unique to one connection.
pub fn proof(code: &Code, session: &[u8]) -> String {
    let key = blake3::derive_key("husnexa send 2026 far proof", code.0.as_bytes());
    blake3::keyed_hash(&key, session).to_hex().to_string()
}

impl std::fmt::Display for Code {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        let s = &self.0;
        write!(f, "{}-{}-{}-{}", &s[..4], &s[4..8], &s[8..12], &s[12..])
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_code_survives_chat_and_typing() {
        for _ in 0..200 {
            let code = Code::random();
            let text = code.to_string();
            assert_eq!(text.len(), 19);
            assert_eq!(Code::find(&text), Some(code.clone()));
            assert_eq!(Code::find(&text.to_lowercase()), Some(code.clone()));
            assert_eq!(Code::find(&text.replace('-', " ")), Some(code.clone()));
            let message = format!("Yeh lo code: {text}\nJaldi karna.");
            assert_eq!(Code::find(&message), Some(code));
        }
    }

    #[test]
    fn a_typing_mistake_is_noticed() {
        assert_eq!(Code::find(""), None);
        assert_eq!(Code::find("hello world"), None);
        let mut missed = 0;
        for _ in 0..300 {
            let text = Code::random().to_string();
            let other = if text.starts_with('A') { "B" } else { "A" };
            missed += Code::find(&format!("{other}{}", &text[1..])).is_some() as u32;
        }
        assert!(missed < 40, "{missed}");
    }
}
