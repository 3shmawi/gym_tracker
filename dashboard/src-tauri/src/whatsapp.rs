//! `open_whatsapp`: opens `https://wa.me/<digits>?text=<encoded>` in the
//! default browser (docs/designs/renewals_followup.md 6.4, F7).
//!
//! The webview sends only the international digits and the message text. This
//! module validates both, percent-encodes the text itself and builds the whole
//! URL, so nothing else can reach it: no scheme, no host, no extra query. It
//! opens the URL with the Windows shell (`ShellExecuteW`), never through
//! `cmd /c start` (`&` is a cmd operator). It logs nothing: the URL holds a
//! phone number and a message. Errors are short codes, never the input.

/// The encoded text is at most this long (the JS side already cut it).
pub const MAX_ENCODED: usize = 1800;
/// The text is at most this many code points.
pub const MAX_CODE_POINTS: usize = 1000;

/// 8 to 15 ASCII digits (E.164 without the plus).
pub fn valid_digits(digits: &str) -> bool {
    (8..=15).contains(&digits.len()) && digits.bytes().all(|b| b.is_ascii_digit())
}

/// At most 1,000 code points, no NUL and no other C0 control but `\n`.
pub fn valid_text(text: &str) -> bool {
    text.chars().count() <= MAX_CODE_POINTS && text.chars().all(|c| c == '\n' || c > '\u{1f}')
}

/// RFC 3986 percent-encoding: every byte outside `A-Z a-z 0-9 - . _ ~` is `%XX`.
pub fn percent_encode(text: &str) -> String {
    let mut out = String::with_capacity(text.len() * 3);
    for &byte in text.as_bytes() {
        if byte.is_ascii_alphanumeric() || matches!(byte, b'-' | b'.' | b'_' | b'~') {
            out.push(char::from(byte));
        } else {
            out.push_str(&format!("%{byte:02X}"));
        }
    }
    out
}

/// The URL for a number and a message, or the code of what is wrong:
/// `bad_number`, `bad_text`, `too_long`.
pub fn build_url(digits: &str, text: &str) -> Result<String, String> {
    if !valid_digits(digits) {
        return Err("bad_number".to_string());
    }
    if !valid_text(text) {
        return Err("bad_text".to_string());
    }
    let encoded = percent_encode(text);
    if encoded.len() > MAX_ENCODED {
        return Err("too_long".to_string());
    }
    Ok(format!("https://wa.me/{digits}?text={encoded}"))
}

/// What opens a URL (behind a trait so a test can check the exact URL without opening anything).
pub trait Opener {
    fn open(&self, url: &str) -> Result<(), String>;
}

pub fn open_with(opener: &dyn Opener, digits: &str, text: &str) -> Result<(), String> {
    opener.open(&build_url(digits, text)?)
}

/// The Windows shell. Other platforms answer `unsupported` (the desk ships on Windows only).
pub struct Shell;

impl Opener for Shell {
    #[cfg(windows)]
    fn open(&self, url: &str) -> Result<(), String> {
        use windows_sys::Win32::UI::Shell::ShellExecuteW;
        use windows_sys::Win32::UI::WindowsAndMessaging::SW_SHOWNORMAL;

        let wide = |s: &str| -> Vec<u16> { s.encode_utf16().chain(std::iter::once(0)).collect() };
        let verb = wide("open");
        let target = wide(url);
        // SAFETY: `verb` and `target` are NUL-terminated UTF-16 buffers that outlive the
        // call; the window, parameters and directory are allowed to be null.
        let result = unsafe {
            ShellExecuteW(
                std::ptr::null_mut(),
                verb.as_ptr(),
                target.as_ptr(),
                std::ptr::null(),
                std::ptr::null(),
                SW_SHOWNORMAL,
            )
        };
        // The legacy HINSTANCE result is a number: more than 32 means it worked.
        if (result as usize) > 32 {
            Ok(())
        } else {
            Err("open_failed".to_string())
        }
    }

    #[cfg(not(windows))]
    fn open(&self, _url: &str) -> Result<(), String> {
        Err("unsupported".to_string())
    }
}

#[tauri::command]
pub fn open_whatsapp(digits: String, text: String) -> Result<(), String> {
    open_with(&Shell, &digits, &text)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::cell::RefCell;

    #[derive(Default)]
    struct Fake {
        opened: RefCell<Vec<String>>,
        fail: bool,
    }

    impl Opener for Fake {
        fn open(&self, url: &str) -> Result<(), String> {
            self.opened.borrow_mut().push(url.to_string());
            if self.fail {
                Err("open_failed".to_string())
            } else {
                Ok(())
            }
        }
    }

    fn url(digits: &str, text: &str) -> Result<String, String> {
        build_url(digits, text)
    }

    #[test]
    fn builds_the_exact_url_for_an_arabic_message() {
        let fake = Fake::default();
        open_with(&fake, "201012345678", "أهلاً سارة 👋").unwrap();
        assert_eq!(
            fake.opened.borrow().as_slice(),
            [
                "https://wa.me/201012345678?text=%D8%A3%D9%87%D9%84%D8%A7%D9%8B%20%D8%B3%D8%A7%D8%B1%D8%A9%20%F0%9F%91%8B"
                    .to_string()
            ]
        );
    }

    #[test]
    fn keeps_only_unreserved_characters_and_encodes_the_rest() {
        assert_eq!(
            url("201012345678", "Az09-._~").unwrap(),
            "https://wa.me/201012345678?text=Az09-._~"
        );
        assert_eq!(
            url("201012345678", "a&b#c%d?e=f +g/h\\i'j\"k(l)m*n!o").unwrap(),
            "https://wa.me/201012345678?text=a%26b%23c%25d%3Fe%3Df%20%2Bg%2Fh%5Ci%27j%22k%28l%29m%2An%21o"
        );
        // A newline is allowed, and encoded.
        assert_eq!(
            url("201012345678", "a\nb").unwrap(),
            "https://wa.me/201012345678?text=a%0Ab"
        );
        assert_eq!(
            url("201012345678", "").unwrap(),
            "https://wa.me/201012345678?text="
        );
    }

    #[test]
    fn nothing_but_digits_and_text_can_reach_the_url() {
        for bad in [
            "",
            "1234567",
            "1234567890123456",
            "20100&calc",
            "../",
            "+201012345678",
            "20 1012345678",
            "2010123456a",
            "\u{661}\u{662}\u{663}\u{664}\u{665}\u{666}\u{667}\u{668}",
            "20101234\n",
            "%2e%2e/x",
        ] {
            assert_eq!(
                url(bad, "hi"),
                Err("bad_number".to_string()),
                "digits {bad:?}"
            );
        }
        for good in ["12345678", "123456789012345", "201012345678"] {
            assert!(url(good, "hi").is_ok(), "digits {good}");
        }
        // The text can never end the query or start another part of the URL.
        let hostile = url("201012345678", "x&text=evil#frag?/..\\@:").unwrap();
        assert_eq!(hostile.matches('?').count(), 1);
        assert!(!hostile.contains('&') && !hostile.contains('#') && !hostile.contains('@'));
        assert!(hostile.is_ascii());
    }

    #[test]
    fn refuses_bad_text() {
        for bad in ["a\0b", "a\tb", "a\rb", "a\u{1}b", "\u{1f}"] {
            assert_eq!(
                url("201012345678", bad),
                Err("bad_text".to_string()),
                "text {bad:?}"
            );
        }
        assert!(url("201012345678", &"a".repeat(1000)).is_ok());
        assert_eq!(
            url("201012345678", &"a".repeat(1001)),
            Err("bad_text".to_string())
        );
        // Code points, not bytes: 1,000 emoji are 4,000 bytes.
        assert_eq!(
            url("201012345678", &"👋".repeat(1000)),
            Err("too_long".to_string())
        );
    }

    #[test]
    fn the_encoded_limit_is_1800() {
        // An Arabic letter is two bytes: six encoded characters.
        assert!(url("201012345678", &"ب".repeat(300)).is_ok());
        assert_eq!(
            url("201012345678", &"ب".repeat(301)),
            Err("too_long".to_string())
        );
        // Plain letters: 1,000 code points is the first limit.
        assert!(url("201012345678", &"a".repeat(1000)).is_ok());
        // Exactly 1,800 encoded characters is fine, 1,801 is not.
        let text = format!("{}{}", "ب".repeat(299), "a".repeat(6));
        assert_eq!(percent_encode(&text).len(), 1800);
        assert!(url("201012345678", &text).is_ok());
        let over = format!("{text}a");
        assert_eq!(percent_encode(&over).len(), 1801);
        assert_eq!(url("201012345678", &over), Err("too_long".to_string()));
    }

    #[test]
    fn a_refused_request_opens_nothing() {
        let fake = Fake::default();
        assert_eq!(
            open_with(&fake, "20100&calc", "hi"),
            Err("bad_number".to_string())
        );
        assert_eq!(
            open_with(&fake, "201012345678", "a\0"),
            Err("bad_text".to_string())
        );
        assert!(fake.opened.borrow().is_empty());
    }

    #[test]
    fn an_opener_failure_is_passed_on() {
        let fake = Fake {
            fail: true,
            ..Fake::default()
        };
        assert_eq!(
            open_with(&fake, "201012345678", "hi"),
            Err("open_failed".to_string())
        );
        assert_eq!(fake.opened.borrow().len(), 1);
    }

    #[cfg(not(windows))]
    #[test]
    fn other_platforms_say_unsupported() {
        assert_eq!(
            open_with(&Shell, "201012345678", "hi"),
            Err("unsupported".to_string())
        );
        assert_eq!(
            open_whatsapp("201012345678".to_string(), "hi".to_string()),
            Err("unsupported".to_string())
        );
        // A bad request is refused before the platform is asked.
        assert_eq!(
            open_whatsapp("x".to_string(), "hi".to_string()),
            Err("bad_number".to_string())
        );
    }

    #[test]
    fn error_codes_never_hold_the_input() {
        for (digits, text) in [("secret-number", "hi"), ("201012345678", "secret\0message")] {
            let error = url(digits, text).unwrap_err();
            assert!(!error.contains("secret"));
        }
    }
}
