//! The phone's page is plain HTTP, because no browser trusts a certificate that a TV made itself. Nothing secret is
//! therefore ever sent: both sides prove that they know the code on the screen, and each command is encrypted,
//! authenticated and numbered. Only HMAC-SHA256 is used, as browsers offer no WebCrypto on plain HTTP pages and
//! web/crypto.js has to do the same by hand.
use hmac::{Hmac, Mac};
use sha2::Sha256;

pub type Key = [u8; 32];

fn hmac(key: &[u8], parts: &[&str]) -> Hmac<Sha256> {
    let mut m = Hmac::<Sha256>::new_from_slice(key).expect("any key length works");
    m.update(parts.join("|").as_bytes());
    m
}

/// Parts are joined with `|`; only the last one may contain it.
pub fn mac(key: &[u8], parts: &[&str]) -> Key {
    hmac(key, parts).finalize().into_bytes().into()
}

/// Compares in constant time.
pub fn verify(key: &[u8], parts: &[&str], tag: &str) -> bool {
    unhex(tag).is_some_and(|t| hmac(key, parts).verify_slice(&t).is_ok())
}

/// Encrypts or decrypts: HMAC in counter mode. A key must never see the same number twice.
pub fn stream(key: &Key, number: u64, data: &mut [u8]) {
    for (i, block) in data.chunks_mut(32).enumerate() {
        let pad = mac(key, &["block", &number.to_string(), &i.to_string()]);
        block.iter_mut().zip(pad).for_each(|(b, p)| *b ^= p);
    }
}

pub fn random<const N: usize>() -> [u8; N] {
    let mut b = [0; N];
    getrandom::getrandom(&mut b).expect("the kernel has random numbers");
    b
}

pub fn hex(b: &[u8]) -> String {
    b.iter().map(|x| format!("{x:02x}")).collect()
}

pub fn unhex(s: &str) -> Option<Vec<u8>> {
    if s.len() % 2 != 0 || !s.bytes().all(|c| c.is_ascii_hexdigit()) {
        return None;
    }
    (0..s.len()).step_by(2).map(|i| u8::from_str_radix(&s[i..i + 2], 16).ok()).collect()
}

/// 80 random bits as 16 letters and digits that cannot be confused with each other. Long, because whoever records the
/// network traffic during pairing can try codes at leisure; most people scan it and never type it.
pub fn code() -> String {
    const ALPHABET: &[u8; 32] = b"0123456789ABCDEFGHJKMNPQRSTVWXYZ";
    random::<16>().iter().map(|b| ALPHABET[(b & 31) as usize] as char).collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn known_answer_and_round_trip() {
        // RFC 4231, test case 2.
        assert_eq!(hex(&mac(b"Jefe", &["what do ya want for nothing?"])), "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843");
        let (k, mut d) = ([7; 32], *b"a text that is longer than one block of it");
        stream(&k, 1, &mut d);
        assert_ne!(&d[..6], b"a text");
        stream(&k, 1, &mut d);
        assert_eq!(&d[..6], b"a text");
        assert!(unhex("zz").is_none() && unhex("abc").is_none() && unhex("é").is_none());
        assert!(!verify(&k, &["a"], "") && !verify(&k, &["a"], &hex(&mac(&k, &["a"])[..16])));
        assert_eq!(code().len(), 16);
    }
}
