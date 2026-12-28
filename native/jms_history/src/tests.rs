use super::jms_history_page_v1;
use serde_json::{json, Value};
use std::ptr;

fn decode(input: &[u8]) -> Option<Value> {
    let mut out = vec![0; input.len() * 2 + 1024];
    let len =
        unsafe { jms_history_page_v1(input.as_ptr(), input.len(), out.as_mut_ptr(), out.len()) };
    (len > 0).then(|| serde_json::from_slice(&out[..len]).unwrap())
}

fn page(value: Value) -> Value {
    decode(&serde_json::to_vec(&value).unwrap()).expect("supported page")
}

#[test]
fn projection_keeps_order_unicode_and_exact_ticks() {
    let input = json!({
        "StartIndex": 200, "TotalRecordCount": 1200, "Items": [
            {"Id":"m", "Type":"Movie", "Name":"折返・雨 \u{1f39e}", "Genres":["雨季","雨季"," "],
             "RunTimeTicks":9007199254740993_i64, "UserData":{
                "Played":true,"PlaybackPositionTicks":35,"PlayCount":7,
                "LastPlayedDate":"1970-01-01T00:00:00.1234567Z"
             }, "MediaSources":"ignored", "Chapters":7, "PremiereDate":"TBD"},
            {"Id":"e","Type":"Episode","SeriesId":"s","SeriesName":" S ","Genres":null,
             "UserData":{"Played":false,"LastPlayedDate":"1970-01-01T07:59:59.9999999+08:00"}},
            {"Id":"s","Type":"Series","Name":"Series"},
            {"Id":"u","Type":"Other","UserData":null}, {}
        ]
    });
    assert_eq!(
        page(input),
        json!([
            200,
            1200,
            [
                [
                    "m",
                    1,
                    "折返・雨 \u{1f39e}",
                    null,
                    null,
                    9007199254740993_i64,
                    ["雨季", "雨季", " "],
                    true,
                    35,
                    7,
                    123456
                ],
                ["e", 2, null, "s", " S ", null, [], false, null, null, -1],
                [
                    "s",
                    3,
                    "Series",
                    null,
                    null,
                    null,
                    [],
                    null,
                    null,
                    null,
                    null
                ],
                ["u", 0, null, null, null, null, [], null, null, null, null],
                [null, 0, null, null, null, null, [], null, null, null, null]
            ]
        ])
    );
}

#[test]
fn absent_counts_and_untrusted_large_totals_do_not_drive_allocations() {
    assert_eq!(page(json!({"Items":[]})), json!([null, null, []]));
    assert_eq!(
        page(json!({"TotalRecordCount":i64::MAX,"Items":[]})),
        json!([null, i64::MAX, []])
    );
}

#[test]
fn unsupported_timestamps_stay_strings_for_dart() {
    for date in [
        "2024-02-29T13:00:00",
        "2024-02-30T13:00:00Z",
        "yesterday",
        "1970-01-01t00:00:00Z",
        "1970-01-01T00:00:00\u{2212}01:00",
        "",
    ] {
        let data = page(json!({"Items":[{"UserData":{"LastPlayedDate":date}}]}));
        assert_eq!(data[2][0][10], date);
    }
}

#[test]
fn invalid_shapes_or_numbers_fall_back_to_dart() {
    for input in [
        "{}",
        "[]",
        r#"{"Items":null}"#,
        r#"{"Items":[[]]}"#,
        r#"{"Items":[{"UserData":[]}]}"#,
        r#"{"Items":[{"Genres":[42]}]}"#,
        r#"{"Items":[],"TotalRecordCount":0.25}"#,
        r#"{"Items":[{"RunTimeTicks":1e20}]}"#,
        r#"{"Items":[{"Id":42}]}"#,
        r#"{"Items":[],"Items":[]}"#,
        r#"{"Items":[]}x"#,
    ] {
        assert_eq!(decode(input.as_bytes()), None, "{input}");
    }
    assert_eq!(decode(b"{\"Items\":[],\"ignored\":\"\xff\"}"), None);
}

#[test]
fn user_data_checks_match_generated_dto_including_unused_fields() {
    for key in [
        "Rating",
        "PlayedPercentage",
        "UnplayedItemCount",
        "PlaybackPositionTicks",
        "PlayCount",
        "IsFavorite",
        "Likes",
        "LastPlayedDate",
        "Played",
        "Key",
        "ItemId",
    ] {
        let malformed = json!({"Items":[{"UserData":{(key):[]}}]});
        assert_eq!(
            decode(&serde_json::to_vec(&malformed).unwrap()),
            None,
            "{key}"
        );
    }
}

#[test]
fn rejects_null_empty_huge_or_insufficient_buffers() {
    let input = br#"{"Items":[]}"#;
    let mut out = [0xa5_u8; 32];
    unsafe {
        assert_eq!(
            jms_history_page_v1(ptr::null(), 1, out.as_mut_ptr(), out.len()),
            0
        );
        assert_eq!(
            jms_history_page_v1(input.as_ptr(), 0, out.as_mut_ptr(), out.len()),
            0
        );
        assert_eq!(
            jms_history_page_v1(input.as_ptr(), usize::MAX, out.as_mut_ptr(), out.len()),
            0
        );
        assert_eq!(
            jms_history_page_v1(input.as_ptr(), input.len(), ptr::null_mut(), 0),
            0
        );
        assert_eq!(
            jms_history_page_v1(input.as_ptr(), input.len(), out.as_mut_ptr(), 1),
            0
        );
    }
    assert_eq!(out, [0xa5; 32]);
}

#[test]
fn fractional_seconds_truncate_at_microseconds_on_both_sides_of_epoch() {
    for (date, micros) in [
        ("1969-12-31T19:00:00.01234599-05:00", 12345),
        ("1969-12-31T23:59:59.0000001Z", -1_000_000),
        ("1970-01-01T01:30:00+01:30", 0),
        ("1970-01-01T00:00:00.1Z", 100_000),
    ] {
        let data = page(json!({"Items":[{"UserData":{"LastPlayedDate":date}}]}));
        assert_eq!(data[2][0][10], micros);
    }
}
