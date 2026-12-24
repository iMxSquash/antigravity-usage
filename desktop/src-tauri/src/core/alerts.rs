use std::collections::{BTreeSet, HashMap};

use serde::Serialize;

use super::models::{QuotaBucket, QuotaGroup, QuotaReport};

/// A reset means the full limit is back; a partial rise is just a rolling window moving on.
const FULL_PERCENT: i64 = 100;
/// Unit separator: cannot appear in a group name or bucket id, so keys never collide.
const KEY_SEPARATOR: &str = "\u{1F}";

/// Something worth a user notification, found by comparing two consecutive reports.
#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(
    tag = "kind",
    rename_all = "camelCase",
    rename_all_fields = "camelCase"
)]
pub enum QuotaAlert {
    /// Remaining quota dropped to or below `threshold` percent since the previous report.
    ThresholdCrossed {
        group_name: String,
        bucket: QuotaBucket,
        threshold: i64,
    },
    /// The bucket's window rolled over and quota came back.
    Reset {
        group_name: String,
        bucket: QuotaBucket,
    },
}

#[derive(Debug, Clone, PartialEq)]
pub struct AlertPolicy {
    /// Remaining-percent levels that trigger an alert when crossed downward, e.g. {0, 10, 25}.
    pub thresholds: BTreeSet<i64>,
    pub notify_on_reset: bool,
}

/// Alerts only fire on a change between two known reports, so launching the app never notifies.
pub fn alerts(
    previous: Option<&QuotaReport>,
    current: &QuotaReport,
    policy: &AlertPolicy,
) -> Vec<QuotaAlert> {
    let Some(previous) = previous else {
        return Vec::new();
    };
    let mut previous_buckets = HashMap::new();
    for (group, bucket) in grouped_buckets(previous) {
        previous_buckets.entry(key(group, bucket)).or_insert(bucket);
    }
    grouped_buckets(current)
        .filter_map(|(group, after)| {
            let before = previous_buckets.get(&key(group, after))?;
            alert(&group.name, before, after, policy)
        })
        .collect()
}

fn alert(
    group_name: &str,
    before: &QuotaBucket,
    after: &QuotaBucket,
    policy: &AlertPolicy,
) -> Option<QuotaAlert> {
    if before.is_disabled || after.is_disabled {
        return None;
    }
    let percent_before = before.remaining_percent()?;
    let percent_after = after.remaining_percent()?;

    if policy.notify_on_reset && has_reset(before, after) {
        return Some(QuotaAlert::Reset {
            group_name: group_name.into(),
            bucket: after.clone(),
        });
    }
    // When several thresholds are crossed at once, only the most severe one is worth a notification.
    // The set iterates in ascending order, so the first match is the smallest.
    let threshold = *policy
        .thresholds
        .iter()
        .find(|&&threshold| percent_before > threshold && percent_after <= threshold)?;
    Some(QuotaAlert::ThresholdCrossed {
        group_name: group_name.into(),
        bucket: after.clone(),
        threshold,
    })
}

/// A reset moves the window's end forward and gives quota back; either alone can be noise.
fn has_reset(before: &QuotaBucket, after: &QuotaBucket) -> bool {
    let (Some(reset_before), Some(reset_after)) = (before.reset_time, after.reset_time) else {
        return false;
    };
    let (Some(fraction_before), Some(fraction_after)) =
        (before.remaining_fraction, after.remaining_fraction)
    else {
        return false;
    };
    reset_after > reset_before
        && fraction_after > fraction_before
        && after.remaining_percent() == Some(FULL_PERCENT)
}

fn grouped_buckets(report: &QuotaReport) -> impl Iterator<Item = (&QuotaGroup, &QuotaBucket)> {
    report
        .groups
        .iter()
        .flat_map(|group| group.buckets.iter().map(move |bucket| (group, bucket)))
}

fn key(group: &QuotaGroup, bucket: &QuotaBucket) -> String {
    format!("{}{KEY_SEPARATOR}{}", group.name, bucket.id)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::core::{
        decoder::decode_report,
        fixtures::{fixture, weekly_bucket},
    };
    use serde_json::json;
    use time::OffsetDateTime;

    const WEEK_START: i64 = 1_796_000_000;
    const NEXT_WEEK: i64 = WEEK_START + 7 * 86_400;
    const GROUP_NAME: &str = "Gemini Models";

    fn policy(thresholds: &[i64], notify_on_reset: bool) -> AlertPolicy {
        AlertPolicy {
            thresholds: thresholds.iter().copied().collect(),
            notify_on_reset,
        }
    }

    fn default_policy() -> AlertPolicy {
        policy(&[25, 10, 0], true)
    }

    fn bucket(remaining_fraction: Option<f64>, reset_time: i64) -> QuotaBucket {
        QuotaBucket {
            reset_time: Some(OffsetDateTime::from_unix_timestamp(reset_time).unwrap()),
            ..weekly_bucket(remaining_fraction)
        }
    }

    fn report_of(group_name: &str, buckets: Vec<QuotaBucket>) -> QuotaReport {
        QuotaReport {
            summary: String::new(),
            groups: vec![QuotaGroup {
                name: group_name.into(),
                detail: String::new(),
                buckets,
            }],
        }
    }

    fn report(fraction: f64, reset_time: i64) -> QuotaReport {
        report_of(GROUP_NAME, vec![bucket(Some(fraction), reset_time)])
    }

    fn threshold_alert(fraction: f64, threshold: i64) -> QuotaAlert {
        QuotaAlert::ThresholdCrossed {
            group_name: GROUP_NAME.into(),
            bucket: bucket(Some(fraction), WEEK_START),
            threshold,
        }
    }

    // Ported from QuotaAlertTests.swift.

    #[test]
    fn silent_on_launch() {
        assert_eq!(
            alerts(None, &report(0.0, WEEK_START), &default_policy()),
            []
        );
    }

    #[test]
    fn crosses_threshold() {
        let previous = report(0.30, WEEK_START);
        assert_eq!(
            alerts(
                Some(&previous),
                &report(0.24, WEEK_START),
                &default_policy()
            ),
            [threshold_alert(0.24, 25)]
        );
    }

    #[test]
    fn reports_most_severe() {
        let previous = report(0.5, WEEK_START);
        assert_eq!(
            alerts(Some(&previous), &report(0.0, WEEK_START), &default_policy()),
            [threshold_alert(0.0, 0)]
        );
    }

    #[test]
    fn no_repeat_alerts() {
        for (before, after, policy) in [
            (0.08, 0.05, default_policy()),
            (0.30, 0.24, policy(&[10], true)),
        ] {
            let previous = report(before, WEEK_START);
            assert_eq!(
                alerts(Some(&previous), &report(after, WEEK_START), &policy),
                []
            );
        }
    }

    #[test]
    fn detects_reset() {
        let previous = report(0.0, WEEK_START);
        assert_eq!(
            alerts(Some(&previous), &report(1.0, NEXT_WEEK), &default_policy()),
            [QuotaAlert::Reset {
                group_name: GROUP_NAME.into(),
                bucket: bucket(Some(1.0), NEXT_WEEK),
            }]
        );
    }

    #[test]
    fn reset_off() {
        let previous = report(0.0, WEEK_START);
        let policy = policy(&[25, 10, 0], false);
        assert_eq!(
            alerts(Some(&previous), &report(1.0, NEXT_WEEK), &policy),
            []
        );
    }

    #[test]
    fn partial_recovery_is_not_reset() {
        let previous = report(0.40, WEEK_START);
        assert_eq!(
            alerts(Some(&previous), &report(0.45, NEXT_WEEK), &default_policy()),
            []
        );
    }

    #[test]
    fn rising_quota_without_reset_alerts() {
        let previous = report(0.05, WEEK_START);
        let policy = policy(&[25, 10, 0], false);
        assert_eq!(
            alerts(Some(&previous), &report(0.6, NEXT_WEEK), &policy),
            []
        );
    }

    #[test]
    fn multiple_groups() {
        let previous = decode_report(&fixture("quota-partial.json")).unwrap();
        let current = decode_report(&fixture("quota-live.json")).unwrap();

        let alerts = alerts(Some(&previous), &current, &default_policy());

        let groups: BTreeSet<&str> = alerts
            .iter()
            .filter_map(|alert| match alert {
                QuotaAlert::ThresholdCrossed {
                    group_name,
                    threshold: 0,
                    ..
                } => Some(group_name.as_str()),
                _ => None,
            })
            .collect();
        assert_eq!(
            groups,
            BTreeSet::from(["Gemini Models", "Claude and GPT models"])
        );
    }

    #[test]
    fn ignores_unusable_buckets() {
        let disabled = QuotaBucket {
            is_disabled: true,
            ..bucket(Some(1.0), WEEK_START)
        };
        for (previous, current) in [
            (
                report_of(GROUP_NAME, vec![disabled]),
                report(0.0, WEEK_START),
            ),
            (
                report(0.5, WEEK_START),
                report_of(GROUP_NAME, vec![bucket(None, WEEK_START)]),
            ),
            (
                report_of("Other", vec![bucket(Some(0.5), WEEK_START)]),
                report(0.0, WEEK_START),
            ),
        ] {
            assert_eq!(alerts(Some(&previous), &current, &default_policy()), []);
        }
    }

    // Rust only.

    #[test]
    fn staying_exactly_at_a_threshold_does_not_alert_again() {
        for fraction in [0.25, 0.0] {
            let report = report(fraction, WEEK_START);
            assert_eq!(alerts(Some(&report), &report, &default_policy()), []);
        }
    }

    #[test]
    fn full_quota_without_a_later_reset_time_is_not_a_reset() {
        let previous = report(0.5, WEEK_START);
        assert_eq!(
            alerts(Some(&previous), &report(1.0, WEEK_START), &default_policy()),
            []
        );
    }

    #[test]
    fn later_reset_time_of_a_full_quota_is_not_a_reset() {
        let previous = report(1.0, WEEK_START);
        assert_eq!(
            alerts(Some(&previous), &report(1.0, NEXT_WEEK), &default_policy()),
            []
        );
    }

    #[test]
    fn unknown_reset_time_is_not_a_reset() {
        let unknown = |fraction| report_of(GROUP_NAME, vec![weekly_bucket(Some(fraction))]);
        for (previous, current) in [
            (unknown(0.5), report(1.0, NEXT_WEEK)),
            (report(0.5, WEEK_START), unknown(1.0)),
        ] {
            assert_eq!(alerts(Some(&previous), &current, &default_policy()), []);
        }
    }

    #[test]
    fn alerts_follow_the_order_of_the_current_report() {
        let ids = ["c", "a", "d", "b"];
        let report = |fraction| {
            let buckets = ids.map(|id| QuotaBucket {
                id: id.into(),
                ..bucket(Some(fraction), WEEK_START)
            });
            report_of(GROUP_NAME, buckets.into())
        };
        let alerts = alerts(Some(&report(0.5)), &report(0.2), &default_policy());
        let alerted: Vec<&str> = alerts
            .iter()
            .map(|alert| match alert {
                QuotaAlert::ThresholdCrossed { bucket, .. } | QuotaAlert::Reset { bucket, .. } => {
                    bucket.id.as_str()
                }
            })
            .collect();
        assert_eq!(alerted, ids);
    }

    #[test]
    fn ignores_a_bucket_that_becomes_disabled() {
        let disabled = QuotaBucket {
            is_disabled: true,
            ..bucket(Some(0.0), WEEK_START)
        };
        let previous = report(0.5, WEEK_START);
        let current = report_of(GROUP_NAME, vec![disabled]);
        assert_eq!(alerts(Some(&previous), &current, &default_policy()), []);
    }

    #[test]
    fn duplicate_bucket_keeps_the_first() {
        let previous = report_of(
            GROUP_NAME,
            vec![
                bucket(Some(0.5), WEEK_START),
                bucket(Some(0.05), WEEK_START),
            ],
        );
        assert_eq!(
            alerts(
                Some(&previous),
                &report(0.08, WEEK_START),
                &default_policy()
            ),
            [threshold_alert(0.08, 10)]
        );
    }

    #[test]
    fn serializes_for_the_front_end() {
        let bucket = bucket(Some(0.24), WEEK_START);
        assert_eq!(
            serde_json::to_value(threshold_alert(0.24, 25)).unwrap(),
            json!({
                "kind": "thresholdCrossed", "groupName": GROUP_NAME, "bucket": bucket, "threshold": 25
            })
        );
        let reset = QuotaAlert::Reset {
            group_name: GROUP_NAME.into(),
            bucket: bucket.clone(),
        };
        assert_eq!(
            serde_json::to_value(reset).unwrap(),
            json!({ "kind": "reset", "groupName": GROUP_NAME, "bucket": bucket })
        );
    }
}
