//! Sample quota shown instead of the user's real data, for screenshots and demos. Port of `DemoData.swift`,
//! except the bucket names, which are the ones the CLI reports.

use time::{Duration, OffsetDateTime};

use crate::core::models::{Credits, QuotaBucket, QuotaGroup, QuotaReport, QuotaWindow};

const ENVIRONMENT_VARIABLE: &str = "ANTIGRAVITY_USAGE_DEMO";

pub fn is_enabled() -> bool {
    std::env::var_os(ENVIRONMENT_VARIABLE).is_some_and(|value| value == "1")
}

pub fn credits() -> Credits {
    Credits {
        remaining: 250.0,
        upgrade_url: None,
    }
}

pub fn report(now: OffsetDateTime) -> QuotaReport {
    let weekly = |id, remaining, resets_in| {
        bucket(
            id,
            "Weekly Limit Remaining",
            QuotaWindow::Weekly,
            remaining,
            now + resets_in,
        )
    };
    let five_hour = |id, remaining, resets_in| {
        bucket(
            id,
            "Five Hour Limit Remaining",
            QuotaWindow::FiveHour,
            remaining,
            now + resets_in,
        )
    };
    QuotaReport {
        summary: String::new(),
        groups: vec![
            QuotaGroup {
                name: "Gemini Models".into(),
                detail: "Models within this group: Gemini 4 Neon, Gemini 4 Carbon, Gemini 4 Hydrogen, Gemini 3.8 Flash".into(),
                buckets: vec![
                    weekly("gemini-weekly", 0.62, Duration::days(3) + Duration::hours(4)),
                    five_hour("gemini-5h", 0.38, Duration::hours(2) + Duration::minutes(40)),
                ],
            },
            QuotaGroup {
                name: "Claude and GPT models".into(),
                detail: "Models within this group: Claude Opus 5.5, Claude Sonnet 5.5, GPT-OSS 120B".into(),
                buckets: vec![
                    weekly("3p-weekly", 0.71, Duration::days(4) + Duration::hours(6)),
                    five_hour("3p-5h", 0.15, Duration::hours(1) + Duration::minutes(5)),
                ],
            },
        ],
    }
}

fn bucket(
    id: &str,
    name: &str,
    window: QuotaWindow,
    remaining: f64,
    reset_time: OffsetDateTime,
) -> QuotaBucket {
    QuotaBucket {
        id: id.into(),
        name: name.into(),
        detail: String::new(),
        window,
        remaining_fraction: Some(remaining),
        reset_time: Some(reset_time),
        is_disabled: false,
    }
}

#[cfg(test)]
mod tests {
    use serde_json::json;

    use super::*;

    #[test]
    fn report_matches_the_specified_demo_data() {
        let report = serde_json::to_value(report(OffsetDateTime::UNIX_EPOCH)).unwrap();
        let bucket = |id, name, window, remaining, reset_time| {
            json!({
                "id": id, "name": name, "detail": "", "window": window,
                "remainingFraction": remaining, "resetTime": reset_time, "isDisabled": false,
            })
        };
        let weekly = "Weekly Limit Remaining";
        let five_hour = "Five Hour Limit Remaining";
        assert_eq!(
            report,
            json!({"summary": "", "groups": [
                {
                    "name": "Gemini Models",
                    "detail": "Models within this group: Gemini 4 Neon, Gemini 4 Carbon, Gemini 4 Hydrogen, Gemini 3.8 Flash",
                    "buckets": [
                        bucket("gemini-weekly", weekly, "weekly", 0.62, "1970-01-04T04:00:00Z"),
                        bucket("gemini-5h", five_hour, "5h", 0.38, "1970-01-01T02:40:00Z"),
                    ],
                },
                {
                    "name": "Claude and GPT models",
                    "detail": "Models within this group: Claude Opus 5.5, Claude Sonnet 5.5, GPT-OSS 120B",
                    "buckets": [
                        bucket("3p-weekly", weekly, "weekly", 0.71, "1970-01-05T06:00:00Z"),
                        bucket("3p-5h", five_hour, "5h", 0.15, "1970-01-01T01:05:00Z"),
                    ],
                },
            ]})
        );
        assert_eq!(
            serde_json::to_value(credits()).unwrap(),
            json!({"remaining": 250.0, "upgradeUrl": null})
        );
    }
}
