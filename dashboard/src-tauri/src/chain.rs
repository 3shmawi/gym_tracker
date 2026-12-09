//! The op hash chain (docs/designs/gym_desk.md §6.5) in Rust, byte-for-byte
//! the same as `supabase/functions/_shared/desk/{jcs,hash}.ts`. Used by the
//! smoke test; a unit test replays `vectors.json` from the TypeScript side.
//!
//! JCS here accepts what desk rows hold: null, bool, strings, arrays,
//! objects and integers within +-(2^53 - 1). Floats are refused. Object keys
//! are sorted by UTF-16 code units, as RFC 8785 asks.

use serde_json::{json, Value};
use sha2::{Digest, Sha256};

/// The `prev_hash` of every desk's seq 1.
pub const GENESIS: &str = "0000000000000000000000000000000000000000000000000000000000000000";

const MAX_SAFE: i64 = 9_007_199_254_740_991;

/// Canonical JSON text of `value`.
pub fn jcs(value: &Value) -> Result<String, String> {
    let mut out = String::new();
    write(value, &mut out)?;
    Ok(out)
}

fn write(value: &Value, out: &mut String) -> Result<(), String> {
    match value {
        Value::Null => out.push_str("null"),
        Value::Bool(b) => out.push_str(if *b { "true" } else { "false" }),
        Value::Number(n) => match n.as_i64() {
            Some(i) if (-MAX_SAFE..=MAX_SAFE).contains(&i) => out.push_str(&i.to_string()),
            _ => return Err("jcs: number".to_string()),
        },
        Value::String(s) => out.push_str(&serde_json::to_string(s).map_err(|_| "jcs: string")?),
        Value::Array(items) => {
            out.push('[');
            for (index, item) in items.iter().enumerate() {
                if index > 0 {
                    out.push(',');
                }
                write(item, out)?;
            }
            out.push(']');
        }
        Value::Object(map) => {
            let mut entries: Vec<_> = map.iter().collect();
            entries.sort_by(|a, b| a.0.encode_utf16().cmp(b.0.encode_utf16()));
            out.push('{');
            for (index, (key, item)) in entries.into_iter().enumerate() {
                if index > 0 {
                    out.push(',');
                }
                out.push_str(&serde_json::to_string(key).map_err(|_| "jcs: key")?);
                out.push(':');
                write(item, out)?;
            }
            out.push('}');
        }
    }
    Ok(())
}

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

fn unhex(text: &str) -> Result<Vec<u8>, String> {
    if text.len() != 64 || !text.bytes().all(|b| matches!(b, b'0'..=b'9' | b'a'..=b'f')) {
        return Err("prev_hash".to_string());
    }
    (0..32)
        .map(|i| {
            u8::from_str_radix(&text[i * 2..i * 2 + 2], 16).map_err(|_| "prev_hash".to_string())
        })
        .collect()
}

/// `SHA-256(prev_hash_bytes || JCS({tx_id, seq, table, action, row}))`, hex.
pub fn op_hash(
    prev_hash: &str,
    tx_id: &str,
    seq: i64,
    table: &str,
    action: &str,
    row: &Value,
) -> Result<String, String> {
    let body = jcs(&json!({
        "tx_id": tx_id,
        "seq": seq,
        "table": table,
        "action": action,
        "row": row,
    }))?;
    let mut hasher = Sha256::new();
    hasher.update(unhex(prev_hash)?);
    hasher.update(body.as_bytes());
    Ok(hex(&hasher.finalize()))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn jcs_sorts_keys_and_refuses_floats() {
        assert_eq!(
            jcs(&json!({"b": [1, null, true], "a": "x\n\u{1}é", "": -0})).unwrap(),
            "{\"\":0,\"a\":\"x\\n\\u0001é\",\"b\":[1,null,true]}"
        );
        assert!(jcs(&json!(1.5)).is_err());
        assert!(jcs(&json!(9_007_199_254_740_992_i64)).is_err());
    }

    #[test]
    fn keys_sort_by_utf16_code_units() {
        // U+1F600 is a surrogate pair (0xD83D...) and sorts before U+FF5E.
        let text = jcs(&json!({"\u{ff5e}": 1, "\u{1f600}": 2})).unwrap();
        assert!(text.find('\u{1f600}').unwrap() < text.find('\u{ff5e}').unwrap());
    }

    #[test]
    fn rejects_a_bad_prev_hash() {
        assert!(op_hash("abc", "t", 1, "customers", "insert", &json!({})).is_err());
    }

    #[test]
    fn reproduces_every_typescript_vector() {
        let file: Value = serde_json::from_str(include_str!(
            "../../../supabase/functions/_shared/desk/vectors.json"
        ))
        .unwrap();
        assert_eq!(file["genesis"], GENESIS);
        let mut checked = 0;
        for vector in file["vectors"].as_array().unwrap() {
            let tx_id = vector["tx"]["tx_id"].as_str().unwrap();
            let ops = vector["tx"]["ops"].as_array().unwrap();
            let expected = vector["ops"].as_array().unwrap();
            assert_eq!(ops.len(), expected.len());
            for (op, want) in ops.iter().zip(expected) {
                let hash = op_hash(
                    want["prev_hash"].as_str().unwrap(),
                    tx_id,
                    want["seq"].as_i64().unwrap(),
                    op["table"].as_str().unwrap(),
                    op["action"].as_str().unwrap(),
                    &op["row"],
                )
                .unwrap();
                assert_eq!(hash, want["hash"].as_str().unwrap(), "{}", vector["name"]);
                checked += 1;
            }
        }
        assert!(checked >= 4);
    }
}
