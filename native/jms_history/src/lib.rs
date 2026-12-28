//! Page projection only. The Dart worker owns ordering, deduplication, calendar
//! semantics and account lifetime. This crate has no process-wide state.

use chrono::DateTime;
use serde::de::{value::MapAccessDeserializer, MapAccess, Visitor};
use serde::{Deserialize, Deserializer, Serialize, Serializer};
use std::{fmt, marker::PhantomData, panic::catch_unwind, ptr, slice, str};

// Derived struct deserializers accept positional arrays too. Jellyfin's page,
// item and user-data DTOs require objects, including on rows later skipped.
#[derive(Serialize)]
struct Object<T>(T);

impl<'de, T: Deserialize<'de>> Deserialize<'de> for Object<T> {
    fn deserialize<D: Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        struct ObjectVisitor<T>(PhantomData<T>);
        impl<'de, T: Deserialize<'de>> Visitor<'de> for ObjectVisitor<T> {
            type Value = Object<T>;

            fn expecting(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
                f.write_str("a JSON object")
            }

            fn visit_map<M: MapAccess<'de>>(self, map: M) -> Result<Self::Value, M::Error> {
                T::deserialize(MapAccessDeserializer::new(map)).map(Object)
            }
        }
        deserializer.deserialize_map(ObjectVisitor(PhantomData))
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "PascalCase")]
struct Page {
    start_index: Option<i64>,
    total_record_count: Option<i64>,
    items: Vec<Object<Item>>,
}

#[derive(Deserialize)]
#[serde(rename_all = "PascalCase")]
struct Item {
    id: Option<String>,
    #[serde(rename = "Type")]
    kind: Option<String>,
    name: Option<String>,
    series_id: Option<String>,
    series_name: Option<String>,
    run_time_ticks: Option<i64>,
    genres: Option<Vec<String>>,
    user_data: Option<Object<UserData>>,
}

#[derive(Deserialize)]
#[serde(rename_all = "PascalCase")]
struct UserData {
    played: Option<bool>,
    playback_position_ticks: Option<i64>,
    play_count: Option<i64>,
    last_played_date: Option<String>,
    // Validate the remaining fields consumed by UserItemDataDto.fromJson.
    #[serde(rename = "Rating")]
    _rating: Option<f64>,
    #[serde(rename = "PlayedPercentage")]
    _played_percentage: Option<f64>,
    #[serde(rename = "UnplayedItemCount")]
    _unplayed_item_count: Option<i64>,
    #[serde(rename = "IsFavorite")]
    _is_favorite: Option<bool>,
    #[serde(rename = "Likes")]
    _likes: Option<bool>,
    #[serde(rename = "Key")]
    _key: Option<String>,
    #[serde(rename = "ItemId")]
    _item_id: Option<String>,
}

#[derive(Serialize)]
#[serde(untagged)]
enum Instant<'a> {
    Micros(i64),
    Dart(&'a str),
}

fn instant(value: &str) -> Instant<'_> {
    // Leave naive, non-standard and invalid dates for DateTime.parse. Chrono
    // accepts lowercase 't' and Unicode minus signs that Dart rejects.
    if value.is_ascii() && value.as_bytes().get(10) == Some(&b'T') {
        if let Ok(date) = DateTime::parse_from_rfc3339(value) {
            return Instant::Micros(date.timestamp_micros());
        }
    }
    Instant::Dart(value)
}

impl Serialize for Item {
    fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        let kind = match self.kind.as_deref() {
            Some("Movie") => 1,
            Some("Episode") => 2,
            Some("Series") => 3,
            _ => 0,
        };
        let data = self.user_data.as_ref().map(|d| &d.0);
        (
            &self.id,
            kind,
            &self.name,
            &self.series_id,
            &self.series_name,
            self.run_time_ticks,
            self.genres.as_deref().unwrap_or_default(),
            data.and_then(|d| d.played),
            data.and_then(|d| d.playback_position_ticks),
            data.and_then(|d| d.play_count),
            data.and_then(|d| d.last_played_date.as_deref())
                .map(instant),
        )
            .serialize(serializer)
    }
}

fn project(input: &[u8]) -> Option<Vec<u8>> {
    let Object(page): Object<Page> = serde_json::from_str(str::from_utf8(input).ok()?).ok()?;
    // Size comes from actual rows, never the server's declared total.
    serde_json::to_vec(&(page.start_index, page.total_record_count, page.items)).ok()
}

/// Write one compact UTF-8 JSON page and return the byte count without a NUL
/// terminator. Zero requests a Dart retry. Neither buffer is retained.
///
/// # Safety
/// The caller supplies separate, valid buffers for the duration of this call:
/// 'input' has 'len' readable bytes, and 'output' has 'capacity' writable bytes.
#[no_mangle]
pub unsafe extern "C" fn jms_history_page_v1(
    input: *const u8,
    len: usize,
    output: *mut u8,
    capacity: usize,
) -> usize {
    if input.is_null() || output.is_null() || len == 0 || len > isize::MAX as usize || capacity == 0
    {
        return 0;
    }
    catch_unwind(|| {
        // SAFETY: The caller owns both buffers and guarantees their validity.
        let bytes = unsafe { slice::from_raw_parts(input, len) };
        let Some(page) = project(bytes) else { return 0 };
        if page.len() > capacity {
            return 0;
        }
        // SAFETY: The destination has enough space and is distinct from page.
        unsafe { ptr::copy_nonoverlapping(page.as_ptr(), output, page.len()) };
        page.len()
    })
    .unwrap_or(0)
}

#[cfg(test)]
mod tests;
