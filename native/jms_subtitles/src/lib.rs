//! Opt-in subtitle sync index. Recognize a small exact subset; return zero
//! whenever the full Dart parser is needed. No shared state, allocation,
//! filesystem access, network, or retained pointers.
use std::{panic::catch_unwind, slice, str};

const MAX_BYTES: usize = 2 * 1024 * 1024;
const MAX_CUES: usize = 25_000;

fn two(v: &str) -> Option<u32> {
    if v.len() == 2 && v.as_bytes()[0] <= b'5' {
        number(v)
    } else {
        None
    }
}

fn number(v: &str) -> Option<u32> {
    (!v.is_empty() && v.as_bytes().iter().all(u8::is_ascii_digit))
        .then(|| v.bytes().fold(0, |n, b| n * 10 + u32::from(b - b'0')))
}

fn stamp(value: &str) -> Option<u32> {
    let (h, rest) = value.split_once(':')?;
    let (m, rest) = rest.split_once(':')?;
    let (s, fraction) = rest.split_once(',')?;
    if h.len() > 3 || fraction.len() != 3 {
        return None;
    }
    Some(((number(h)? * 60 + two(m)?) * 60 + two(s)?) * 1000 + number(fraction)?)
}

fn body(value: &str) -> Option<&str> {
    let text = if value.starts_with("<i>") {
        value.strip_prefix("<i>")?.strip_suffix("</i>")?
    } else {
        value
    };
    // Any unsupported tag, entity, possible Events marker, non-CRLF line
    // boundary or trim ambiguity goes through the full Dart parser.
    if text.is_empty()
        || text.contains(['<', '&', '{', '[', '\r', '\u{2028}', '\u{2029}'])
        || text.trim() != text
        || text.starts_with('\u{feff}')
        || text.ends_with('\u{feff}')
    {
        return None;
    }
    Some(text)
}

fn project(input: &[u8], out: &mut [u32]) -> Option<usize> {
    let s = str::from_utf8(input).ok()?;
    let mut lines = s.lines();
    let mut count = 0;
    let mut last = None;
    while let Some(id) = lines.next() {
        if id.is_empty() || !id.as_bytes().iter().all(u8::is_ascii_digit) {
            return None;
        }
        let (a, b) = lines.next()?.split_once(" --> ")?;
        let start = stamp(a)?;
        if start >= stamp(b)? || last.is_some_and(|p| p >= start) {
            return None;
        }
        let text = body(lines.next()?)?;
        if lines.next().is_some_and(|line| !line.is_empty()) {
            return None;
        }
        let offset = text.as_ptr() as usize - s.as_ptr() as usize;
        let row = out.get_mut(count * 3..count * 3 + 3)?;
        row.copy_from_slice(&[start, offset as u32, text.len() as u32]);
        last = Some(start);
        count += 1;
    }
    Some(count)
}

/// Returns the number of rows, zero for every unsupported shape.
/// # Safety
/// Input references len valid bytes, output references 3*capacity aligned,
/// writable, initialized u32 values. Buffers are distinct and owned by Dart.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn jms_srt_index_v1(
    input: *const u8,
    len: usize,
    output: *mut u32,
    capacity: usize,
) -> usize {
    if input.is_null()
        || output.is_null()
        || !output.is_aligned()
        || len == 0
        || len > MAX_BYTES
        || capacity == 0
        || capacity > MAX_CUES
    {
        return 0;
    }
    catch_unwind(|| {
        // SAFETY: both ranges are bounded above and guaranteed by the caller.
        let source = unsafe { slice::from_raw_parts(input, len) };
        let rows = unsafe { slice::from_raw_parts_mut(output, capacity * 3) };
        project(source, rows)
    })
    .ok()
    .flatten()
    .unwrap_or(0)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn bounds_and_spans() {
        let text = "1\r\n000:00:01,999 --> 0:00:02,001\r\n<i>測試🎬</i>\r\n\r\n2\n999:59:59,998 --> 999:59:59,999\nplain";
        let mut out = [0u32; 6];
        assert_eq!(project(text.as_bytes(), &mut out), Some(2));
        assert_eq!(out[0], 1999);
        assert_eq!(out[3], 3599999998);
        for (r, expected) in out.as_chunks::<3>().0.iter().zip(["測試🎬", "plain"]) {
            assert_eq!(
                text.get(r[1] as usize..(r[1] + r[2]) as usize),
                Some(expected)
            );
        }
        assert!(project(text.as_bytes(), &mut out[..3]).is_none());
    }

    #[test]
    fn fail_closed() {
        let mut out = [0; 6];
        let prefix = "1\n0:00:00,000 --> 0:00:01,000\n";
        for body in [
            "",
            "[events]",
            "x\rtext",
            "x\nother",
            "<u>x</u>",
            "{\u{005c}i1}x",
            "&amp;",
            " x",
            "x ",
            "\u{feff}x",
            "<i></i>",
            "<i>x</i>tail",
        ] {
            assert!(
                project(format!("{prefix}{body}").as_bytes(), &mut out).is_none(),
                "{body:?}"
            );
        }
        assert!(project(format!("{prefix}A\n\n{prefix}B").as_bytes(), &mut out).is_none());
        assert!(project(&[0xff], &mut out).is_none());
        for time in [
            "1:60:10,200",
            "1:45:60,001",
            "1000:00:00,000",
            "1:00:01.000",
            "1:00:01,0000",
            "-1:00:00,000",
            "1:00:00,１２３",
        ] {
            assert!(stamp(time).is_none());
        }
        unsafe {
            assert_eq!(
                jms_srt_index_v1(std::ptr::null(), 1, out.as_mut_ptr(), 1),
                0
            );
            assert_eq!(
                jms_srt_index_v1(prefix.as_ptr(), MAX_BYTES + 1, out.as_mut_ptr(), 1),
                0
            );
            assert_eq!(
                jms_srt_index_v1(prefix.as_ptr(), 1, out.as_mut_ptr(), MAX_CUES + 1),
                0
            );
        }
    }
}
