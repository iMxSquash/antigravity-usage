//! The JSON sent to the windows. The views add the derived fields that `core` models do not store.
//! `src/lib/ipc.ts` mirrors these types by hand.

use serde::Serialize;
use time::OffsetDateTime;

use crate::{
    core::{
        alerts::QuotaAlert,
        cli_runner::CliError,
        decoder::DecodeError,
        level::QuotaLevel,
        models::{Credits, QuotaBucket, QuotaGroup, QuotaReport},
    },
    settings::Settings,
};

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Snapshot {
    pub report: Option<ReportView>,
    pub credits: Option<Credits>,
    #[serde(with = "time::serde::rfc3339::option")]
    pub last_updated: Option<OffsetDateTime>,
    pub error: Option<AppError>,
    pub is_refreshing: bool,
    pub settings: Settings,
    pub headline_bucket_id: Option<String>,
    pub demo: bool,
}

#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(
    tag = "kind",
    rename_all = "camelCase",
    rename_all_fields = "camelCase"
)]
pub enum AppError {
    CliNotFound { searched_paths: Vec<String> },
    Cli { detail: CliError },
    Decode { detail: DecodeError },
    Io { detail: String },
}

impl From<CliError> for AppError {
    fn from(detail: CliError) -> Self {
        Self::Cli { detail }
    }
}

impl From<DecodeError> for AppError {
    fn from(detail: DecodeError) -> Self {
        Self::Decode { detail }
    }
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ReportView {
    summary: String,
    groups: Vec<GroupView>,
}

impl From<&QuotaReport> for ReportView {
    fn from(report: &QuotaReport) -> Self {
        Self {
            summary: report.summary.clone(),
            groups: report.groups.iter().map(GroupView::from).collect(),
        }
    }
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
struct GroupView {
    name: String,
    short_name: String,
    detail: String,
    buckets: Vec<BucketView>,
}

impl From<&QuotaGroup> for GroupView {
    fn from(group: &QuotaGroup) -> Self {
        Self {
            name: group.name.clone(),
            short_name: group.short_name(),
            detail: group.detail.clone(),
            buckets: group.buckets.iter().cloned().map(Into::into).collect(),
        }
    }
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct BucketView {
    #[serde(flatten)]
    bucket: QuotaBucket,
    remaining_percent: Option<i64>,
    level: Option<QuotaLevel>,
}

impl From<QuotaBucket> for BucketView {
    fn from(bucket: QuotaBucket) -> Self {
        Self {
            remaining_percent: bucket.remaining_percent(),
            level: bucket.level(),
            bucket,
        }
    }
}

#[derive(Debug, Clone, Serialize)]
#[serde(
    tag = "kind",
    rename_all = "camelCase",
    rename_all_fields = "camelCase"
)]
pub enum AlertView {
    ThresholdCrossed {
        group_name: String,
        bucket: BucketView,
        threshold: i64,
    },
    Reset {
        group_name: String,
        bucket: BucketView,
    },
}

impl From<QuotaAlert> for AlertView {
    fn from(alert: QuotaAlert) -> Self {
        match alert {
            QuotaAlert::ThresholdCrossed {
                group_name,
                bucket,
                threshold,
            } => Self::ThresholdCrossed {
                group_name,
                bucket: bucket.into(),
                threshold,
            },
            QuotaAlert::Reset { group_name, bucket } => Self::Reset {
                group_name,
                bucket: bucket.into(),
            },
        }
    }
}

#[cfg(test)]
mod tests {
    use serde_json::{json, to_value};

    use super::*;
    use crate::core::fixtures::weekly_bucket;

    fn bucket_json(fraction: f64, percent: i64, level: &str) -> serde_json::Value {
        json!({
            "id": "gemini-weekly", "name": "Weekly Limit Remaining", "detail": "",
            "window": "weekly", "remainingFraction": fraction, "resetTime": null,
            "isDisabled": false, "remainingPercent": percent, "level": level,
        })
    }

    #[test]
    fn report_carries_the_derived_fields() {
        let report = QuotaReport {
            summary: "S".into(),
            groups: vec![QuotaGroup {
                name: "Claude and GPT models".into(),
                detail: "D".into(),
                buckets: vec![weekly_bucket(Some(0.155)), weekly_bucket(None)],
            }],
        };
        let mut unknown = bucket_json(0.0, 0, "");
        for key in ["remainingFraction", "remainingPercent", "level"] {
            unknown[key] = json!(null);
        }
        assert_eq!(
            to_value(ReportView::from(&report)).unwrap(),
            json!({"summary": "S", "groups": [{
                "name": "Claude and GPT models", "shortName": "Claude & GPT", "detail": "D",
                "buckets": [bucket_json(0.155, 15, "low"), unknown],
            }]})
        );
    }

    #[test]
    fn alerts_carry_the_derived_fields() {
        let crossed = AlertView::from(QuotaAlert::ThresholdCrossed {
            group_name: "G".into(),
            bucket: weekly_bucket(Some(0.0)),
            threshold: 10,
        });
        assert_eq!(
            to_value(crossed).unwrap(),
            json!({
                "kind": "thresholdCrossed", "groupName": "G", "threshold": 10,
                "bucket": bucket_json(0.0, 0, "exhausted"),
            })
        );
        let reset = AlertView::from(QuotaAlert::Reset {
            group_name: "G".into(),
            bucket: weekly_bucket(Some(1.0)),
        });
        assert_eq!(
            to_value(reset).unwrap(),
            json!({"kind": "reset", "groupName": "G", "bucket": bucket_json(1.0, 100, "normal")})
        );
    }

    #[test]
    fn errors_nest_their_cause_under_detail() {
        let searched_paths = vec!["/nope".to_owned()];
        let malformed = DecodeError::Malformed { detail: "x".into() };
        for (error, expected) in [
            (
                AppError::CliNotFound { searched_paths },
                json!({"kind": "cliNotFound", "searchedPaths": ["/nope"]}),
            ),
            (
                CliError::TimedOut.into(),
                json!({"kind": "cli", "detail": {"kind": "timedOut"}}),
            ),
            (
                malformed.into(),
                json!({"kind": "decode", "detail": {"kind": "malformed", "detail": "x"}}),
            ),
            (
                AppError::Io { detail: "x".into() },
                json!({"kind": "io", "detail": "x"}),
            ),
        ] {
            assert_eq!(to_value(error).unwrap(), expected);
        }
    }
}
