use serde::{Serialize, Serializer};
use time::OffsetDateTime;

const SECONDS_PER_HOUR: f64 = 3_600.0;
const SECONDS_PER_DAY: f64 = 86_400.0;

/// The refresh window a quota bucket belongs to.
#[derive(Debug, Clone, PartialEq)]
pub enum QuotaWindow {
    Weekly,
    FiveHour,
    Other(String),
}

impl QuotaWindow {
    pub fn raw(&self) -> &str {
        match self {
            Self::Weekly => "weekly",
            Self::FiveHour => "5h",
            Self::Other(raw) => raw,
        }
    }

    /// Length of one window in seconds, when known: the CLI does not report it, and other windows
    /// have no fixed length.
    pub fn duration(&self) -> Option<f64> {
        match self {
            Self::FiveHour => Some(5.0 * SECONDS_PER_HOUR),
            Self::Weekly => Some(7.0 * SECONDS_PER_DAY),
            Self::Other(_) => None,
        }
    }
}

impl From<String> for QuotaWindow {
    fn from(raw: String) -> Self {
        match raw.as_str() {
            "weekly" => Self::Weekly,
            "5h" => Self::FiveHour,
            _ => Self::Other(raw),
        }
    }
}

impl Serialize for QuotaWindow {
    fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        serializer.serialize_str(self.raw())
    }
}

#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct QuotaBucket {
    pub id: String,
    pub name: String,
    pub detail: String,
    pub window: QuotaWindow,
    /// Share of the limit still available, from 0 to 1. `None` when the CLI reports no value,
    /// which must never be read as an exhausted quota.
    pub remaining_fraction: Option<f64>,
    /// Absent when the bucket is disabled.
    #[serde(with = "time::serde::rfc3339::option")]
    pub reset_time: Option<OffsetDateTime>,
    /// A disabled bucket does not currently apply; its fraction is meaningless.
    pub is_disabled: bool,
}

impl QuotaBucket {
    /// The fraction limited to 0..=1, since the CLI value is not guaranteed to stay in range.
    pub fn clamped_fraction(&self) -> Option<f64> {
        self.remaining_fraction
            .map(|fraction| fraction.clamp(0.0, 1.0))
    }

    /// Whole percent remaining, rounded down so a nearly exhausted limit never reads as full.
    pub fn remaining_percent(&self) -> Option<i64> {
        self.clamped_fraction()
            .map(|fraction| (fraction * 100.0).floor() as i64)
    }

    /// Share of the current window already elapsed at `now`, from 0 to 1, derived from the reset time.
    /// `None` when the bucket is disabled, has no reset time or its window has no known length.
    pub fn elapsed_fraction(&self, now: OffsetDateTime) -> Option<f64> {
        if self.is_disabled {
            return None;
        }
        let duration = self.window.duration()?;
        let time_left = (self.reset_time? - now).whole_milliseconds() as f64 / 1_000.0;
        Some((1.0 - time_left / duration).clamp(0.0, 1.0))
    }

    /// Among enabled buckets with a known fraction, the one with the least quota left.
    pub fn most_constrained(buckets: &[QuotaBucket]) -> Option<&QuotaBucket> {
        least_remaining(buckets.iter())
    }
}

/// On a tie, the first bucket wins, like Swift's `min(by:)`.
fn least_remaining<'a>(buckets: impl Iterator<Item = &'a QuotaBucket>) -> Option<&'a QuotaBucket> {
    buckets
        .filter(|bucket| !bucket.is_disabled && bucket.remaining_fraction.is_some())
        .reduce(|least, bucket| {
            if bucket.remaining_fraction < least.remaining_fraction {
                bucket
            } else {
                least
            }
        })
}

#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct QuotaGroup {
    pub name: String,
    pub detail: String,
    pub buckets: Vec<QuotaBucket>,
}

#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct QuotaReport {
    pub summary: String,
    pub groups: Vec<QuotaGroup>,
}

impl QuotaReport {
    /// The most constrained enabled bucket of `window` (any window when `None`), in the group named
    /// `group_name`, or across all groups when it is `None` or missing. A chosen window is never swapped
    /// for another: when the CLI pauses it (the 5-hour window while the weekly limit is reached), this is
    /// `None`, "no active limit".
    pub fn headline_bucket(
        &self,
        group_name: Option<&str>,
        window: Option<&QuotaWindow>,
    ) -> Option<&QuotaBucket> {
        let chosen_group =
            group_name.and_then(|name| self.groups.iter().find(|group| group.name == name));
        let groups = chosen_group.map_or(self.groups.as_slice(), std::slice::from_ref);
        least_remaining(
            groups
                .iter()
                .flat_map(|group| &group.buckets)
                .filter(|bucket| window.map_or(true, |window| bucket.window == *window)),
        )
    }
}

#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Credits {
    pub remaining: f64,
    pub upgrade_url: Option<String>,
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;
    use time::Duration;

    const HOUR: i64 = 3_600;

    fn now() -> OffsetDateTime {
        OffsetDateTime::from_unix_timestamp(1_796_000_000).unwrap()
    }

    fn bucket(window: QuotaWindow, resets_in: Option<i64>) -> QuotaBucket {
        QuotaBucket {
            id: "bucket".into(),
            name: String::new(),
            detail: String::new(),
            window,
            remaining_fraction: Some(0.5),
            reset_time: resets_in.map(|seconds| now() + Duration::seconds(seconds)),
            is_disabled: false,
        }
    }

    // Ported from the `elapsedFraction` suite of QuotaWindowTests.swift.

    #[test]
    fn five_hour_window() {
        let fraction = bucket(QuotaWindow::FiveHour, Some(4 * HOUR)).elapsed_fraction(now());
        assert!((fraction.unwrap() - 0.2).abs() < 1e-9);
    }

    #[test]
    fn weekly_window() {
        let fraction = bucket(QuotaWindow::Weekly, Some(84 * HOUR)).elapsed_fraction(now());
        assert!((fraction.unwrap() - 0.5).abs() < 1e-9);
    }

    #[test]
    fn clamps_out_of_range() {
        let elapsed =
            |resets_in| bucket(QuotaWindow::FiveHour, Some(resets_in)).elapsed_fraction(now());
        assert_eq!(elapsed(-HOUR), Some(1.0));
        assert_eq!(elapsed(6 * HOUR), Some(0.0));
    }

    #[test]
    fn unknown_cases() {
        let disabled = QuotaBucket {
            is_disabled: true,
            ..bucket(QuotaWindow::Weekly, Some(HOUR))
        };
        let daily = bucket(QuotaWindow::Other("daily".into()), Some(HOUR));
        assert_eq!(
            bucket(QuotaWindow::FiveHour, None).elapsed_fraction(now()),
            None
        );
        assert_eq!(disabled.elapsed_fraction(now()), None);
        assert_eq!(daily.elapsed_fraction(now()), None);
    }

    // Ported from the `headlineBucket` suite of QuotaWindowTests.swift.

    fn report() -> QuotaReport {
        let bucket = |id: &str, window, fraction, is_disabled| QuotaBucket {
            id: id.into(),
            remaining_fraction: Some(fraction),
            is_disabled,
            ..bucket(window, Some(0))
        };
        let group = |name: &str, buckets| QuotaGroup {
            name: name.into(),
            detail: String::new(),
            buckets,
        };
        QuotaReport {
            summary: String::new(),
            groups: vec![
                group(
                    "Gemini",
                    vec![
                        bucket("gemini-5h", QuotaWindow::FiveHour, 0.4, false),
                        bucket("gemini-weekly", QuotaWindow::Weekly, 0.7, false),
                    ],
                ),
                group(
                    "Claude",
                    vec![
                        bucket("claude-5h", QuotaWindow::FiveHour, 1.0, true),
                        bucket("claude-weekly", QuotaWindow::Weekly, 0.0, false),
                    ],
                ),
            ],
        }
    }

    fn assert_headline(group: Option<&str>, window: Option<QuotaWindow>, expected: Option<&str>) {
        let report = report();
        let headline = report.headline_bucket(group, window.as_ref());
        assert_eq!(headline.map(|bucket| bucket.id.as_str()), expected);
    }

    #[test]
    fn most_constrained_overall() {
        assert_headline(None, None, Some("claude-weekly"));
    }

    #[test]
    fn chosen_window() {
        assert_headline(None, Some(QuotaWindow::FiveHour), Some("gemini-5h"));
    }

    #[test]
    fn missing_group() {
        assert_headline(
            Some("Removed"),
            Some(QuotaWindow::Weekly),
            Some("claude-weekly"),
        );
    }

    #[test]
    fn each_window_of_chosen_group() {
        let gemini = Some("Gemini");
        assert_headline(gemini, Some(QuotaWindow::FiveHour), Some("gemini-5h"));
        assert_headline(gemini, Some(QuotaWindow::Weekly), Some("gemini-weekly"));
        assert_headline(gemini, None, Some("gemini-5h"));
    }

    #[test]
    fn paused_window() {
        let claude = Some("Claude");
        assert_headline(claude, Some(QuotaWindow::FiveHour), None);
        assert_headline(claude, Some(QuotaWindow::Weekly), Some("claude-weekly"));
    }

    #[test]
    fn paused_window_most_constrained() {
        assert_headline(Some("Claude"), None, Some("claude-weekly"));
    }

    // Rust only.

    #[test]
    fn most_constrained_keeps_the_first_of_a_tie() {
        let named = |id: &str| QuotaBucket {
            id: id.into(),
            ..bucket(QuotaWindow::Weekly, None)
        };
        let buckets = [named("first"), named("second")];
        assert_eq!(QuotaBucket::most_constrained(&buckets).unwrap().id, "first");
    }

    #[test]
    fn percent_multiplies_before_rounding_down() {
        let bucket = QuotaBucket {
            remaining_fraction: Some(0.29),
            ..bucket(QuotaWindow::Weekly, None)
        };
        assert_eq!(bucket.remaining_percent(), Some(28));
    }

    #[test]
    fn window_keeps_its_raw_name_and_known_duration() {
        for (raw, window, duration) in [
            ("weekly", QuotaWindow::Weekly, Some(604_800.0)),
            ("5h", QuotaWindow::FiveHour, Some(18_000.0)),
            ("daily", QuotaWindow::Other("daily".into()), None),
        ] {
            assert_eq!(QuotaWindow::from(raw.to_string()), window);
            assert_eq!(window.raw(), raw);
            assert_eq!(window.duration(), duration);
        }
    }

    #[test]
    fn serializes_for_the_front_end() {
        assert_eq!(
            serde_json::to_value(bucket(QuotaWindow::FiveHour, Some(0))).unwrap(),
            json!({
                "id": "bucket", "name": "", "detail": "", "window": "5h",
                "remainingFraction": 0.5, "resetTime": "2026-11-30T00:53:20Z", "isDisabled": false
            })
        );
        let credits = Credits {
            remaining: 1.5,
            upgrade_url: None,
        };
        assert_eq!(
            serde_json::to_value(credits).unwrap(),
            json!({ "remaining": 1.5, "upgradeUrl": null })
        );
    }
}
