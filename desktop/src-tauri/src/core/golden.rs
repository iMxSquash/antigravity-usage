//! Compares the decoder with the expected files shared with `GoldenOutputTests.swift`:
//! both suites must keep the same format.

use std::collections::BTreeMap;

use serde::{de::DeserializeOwned, Deserialize};

use super::{
    decoder::{decode_credits, decode_report},
    fixtures::fixture,
    models::{Credits, QuotaBucket, QuotaGroup, QuotaReport, QuotaWindow},
};

#[derive(Debug, PartialEq, Deserialize)]
#[serde(rename_all = "camelCase")]
struct Golden {
    summary: String,
    groups: Vec<GoldenGroup>,
    most_constrained: Option<String>,
    headline: BTreeMap<String, Option<String>>,
}

#[derive(Debug, PartialEq, Deserialize)]
struct GoldenGroup {
    name: String,
    detail: String,
    buckets: Vec<GoldenBucket>,
}

#[derive(Debug, PartialEq, Deserialize)]
#[serde(rename_all = "camelCase")]
struct GoldenBucket {
    id: String,
    name: String,
    detail: String,
    window: String,
    remaining_fraction: Option<f64>,
    remaining_percent: Option<i64>,
    /// Seconds since 1970.
    reset_time: Option<f64>,
    is_disabled: bool,
}

#[derive(Debug, PartialEq, Deserialize)]
struct GoldenCredits {
    remaining: f64,
    #[serde(rename = "upgradeURL")]
    upgrade_url: Option<String>,
}

impl From<&QuotaReport> for Golden {
    fn from(report: &QuotaReport) -> Self {
        let buckets: Vec<_> = report
            .groups
            .iter()
            .flat_map(|group| group.buckets.clone())
            .collect();
        let group_names = std::iter::once(None)
            .chain(report.groups.iter().map(|group| Some(group.name.as_str())));
        let mut headline = BTreeMap::new();
        for group_name in group_names {
            for window in [None, Some(QuotaWindow::Weekly), Some(QuotaWindow::FiveHour)] {
                let window = window.as_ref();
                let key = format!(
                    "{}|{}",
                    group_name.unwrap_or("*"),
                    window.map_or("*", QuotaWindow::raw)
                );
                let bucket = report.headline_bucket(group_name, window);
                headline.insert(key, bucket.map(|bucket| bucket.id.clone()));
            }
        }
        Self {
            summary: report.summary.clone(),
            groups: report.groups.iter().map(GoldenGroup::from).collect(),
            most_constrained: QuotaBucket::most_constrained(&buckets)
                .map(|bucket| bucket.id.clone()),
            headline,
        }
    }
}

impl From<&QuotaGroup> for GoldenGroup {
    fn from(group: &QuotaGroup) -> Self {
        Self {
            name: group.name.clone(),
            detail: group.detail.clone(),
            buckets: group.buckets.iter().map(GoldenBucket::from).collect(),
        }
    }
}

impl From<&QuotaBucket> for GoldenBucket {
    fn from(bucket: &QuotaBucket) -> Self {
        Self {
            id: bucket.id.clone(),
            name: bucket.name.clone(),
            detail: bucket.detail.clone(),
            window: bucket.window.raw().into(),
            remaining_fraction: bucket.remaining_fraction,
            remaining_percent: bucket.remaining_percent(),
            reset_time: bucket
                .reset_time
                .map(|date| date.unix_timestamp() as f64 + f64::from(date.millisecond()) / 1_000.0),
            is_disabled: bucket.is_disabled,
        }
    }
}

impl From<Credits> for GoldenCredits {
    fn from(credits: Credits) -> Self {
        Self {
            remaining: credits.remaining,
            upgrade_url: credits.upgrade_url,
        }
    }
}

fn expected<T: DeserializeOwned>(name: &str) -> T {
    serde_json::from_slice(&fixture(&format!("expected/{name}.expected.json"))).unwrap()
}

#[test]
fn matches_expected_report() {
    for name in ["quota-live", "quota-partial"] {
        let report = decode_report(&fixture(&format!("{name}.json"))).unwrap();
        assert_eq!(Golden::from(&report), expected(name), "{name}");
    }
}

#[test]
fn matches_expected_credits() {
    let credits = decode_credits(&fixture("credits.json")).unwrap();
    assert_eq!(
        GoldenCredits::from(credits),
        expected::<GoldenCredits>("credits")
    );
}
