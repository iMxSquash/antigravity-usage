//! Decodes the `--output-format json` envelope printed by `antigravity -p "/quota"` and `"/credits"`.

use serde::{de::DeserializeOwned, Deserialize, Serialize};
use time::{format_description::well_known::Rfc3339, OffsetDateTime, UtcOffset};

use super::models::{Credits, QuotaBucket, QuotaGroup, QuotaReport};

const SUCCESS_STATUS: &str = "SUCCESS";

#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(tag = "kind", rename_all = "camelCase")]
pub enum DecodeError {
    /// The CLI ran but reported a non-success status, e.g. a signed-out account.
    CommandFailed {
        status: String,
        message: String,
    },
    /// The CLI succeeded but returned no structured data for the command.
    MissingData {
        message: String,
    },
    Malformed {
        detail: String,
    },
}

pub fn decode_report(data: &[u8]) -> Result<QuotaReport, DecodeError> {
    let payload: QuotaPayload = decode_payload(data)?;
    Ok(QuotaReport {
        summary: payload.description.unwrap_or_default(),
        groups: payload
            .groups
            .into_iter()
            .map(make_group)
            .collect::<Result<_, _>>()?,
    })
}

pub fn decode_credits(data: &[u8]) -> Result<Credits, DecodeError> {
    let payload: CreditsPayload = decode_payload(data)?;
    Ok(Credits {
        remaining: payload.remaining_credits,
        upgrade_url: payload
            .upgrade_uri
            .filter(|url| url.starts_with("https://") || url.starts_with("http://")),
    })
}

fn decode_payload<T: DeserializeOwned>(data: &[u8]) -> Result<T, DecodeError> {
    let envelope: Envelope<T> =
        serde_json::from_slice(data).map_err(|error| DecodeError::Malformed {
            detail: error.to_string(),
        })?;
    let message = envelope.response.unwrap_or_default().trim().to_string();
    if envelope.status != SUCCESS_STATUS {
        return Err(DecodeError::CommandFailed {
            status: envelope.status,
            message,
        });
    }
    envelope
        .command
        .and_then(|command| command.data)
        .ok_or(DecodeError::MissingData { message })
}

fn make_group(group: GroupPayload) -> Result<QuotaGroup, DecodeError> {
    Ok(QuotaGroup {
        name: group.name,
        detail: group.description.unwrap_or_default(),
        buckets: group
            .buckets
            .into_iter()
            .map(make_bucket)
            .collect::<Result<_, _>>()?,
    })
}

fn make_bucket(bucket: BucketPayload) -> Result<QuotaBucket, DecodeError> {
    Ok(QuotaBucket {
        id: bucket.id,
        name: bucket.name,
        detail: bucket.description.unwrap_or_default(),
        window: bucket.window.into(),
        remaining_fraction: bucket.remaining_fraction,
        reset_time: bucket.reset_time.map(parse_reset_time).transpose()?,
        is_disabled: bucket.disabled.unwrap_or(false),
    })
}

fn parse_reset_time(raw: String) -> Result<OffsetDateTime, DecodeError> {
    OffsetDateTime::parse(&raw, &Rfc3339)
        .ok()
        // `to_offset` would panic on a date that leaves the supported range once in UTC.
        .and_then(|date| date.checked_to_offset(UtcOffset::UTC))
        .ok_or_else(|| DecodeError::Malformed {
            detail: format!("Invalid RFC 3339 date: {raw}"),
        })
}

#[derive(Deserialize)]
#[serde(rename_all = "snake_case")]
struct Envelope<T> {
    status: String,
    response: Option<String>,
    command: Option<Command<T>>,
}

#[derive(Deserialize)]
#[serde(rename_all = "snake_case")]
struct Command<T> {
    data: Option<T>,
}

#[derive(Deserialize)]
#[serde(rename_all = "snake_case")]
struct QuotaPayload {
    description: Option<String>,
    groups: Vec<GroupPayload>,
}

#[derive(Deserialize)]
#[serde(rename_all = "snake_case")]
struct GroupPayload {
    name: String,
    description: Option<String>,
    buckets: Vec<BucketPayload>,
}

#[derive(Deserialize)]
#[serde(rename_all = "snake_case")]
struct BucketPayload {
    id: String,
    name: String,
    description: Option<String>,
    window: String,
    remaining_fraction: Option<f64>,
    reset_time: Option<String>,
    disabled: Option<bool>,
}

#[derive(Deserialize)]
#[serde(rename_all = "snake_case")]
struct CreditsPayload {
    remaining_credits: f64,
    upgrade_uri: Option<String>,
}

#[cfg(test)]
mod tests {
    use super::super::{
        fixtures::{all_buckets, fixture},
        models::QuotaWindow,
    };
    use super::*;
    use serde_json::json;

    fn report(name: &str) -> QuotaReport {
        decode_report(&fixture(name)).unwrap()
    }

    fn most_constrained_id(buckets: &[QuotaBucket]) -> Option<&str> {
        QuotaBucket::most_constrained(buckets).map(|bucket| bucket.id.as_str())
    }

    // Ported from QuotaDecoderTests.swift.

    #[test]
    fn decodes_live_output() {
        let report = report("quota-live.json");
        let names: Vec<_> = report.groups.iter().map(|group| &group.name).collect();
        assert_eq!(names, ["Gemini Models", "Claude and GPT models"]);

        let bucket = |window| {
            let mut buckets = report.groups[0].buckets.iter();
            buckets.find(|bucket| bucket.window == window).unwrap()
        };
        let weekly = bucket(QuotaWindow::Weekly);
        assert_eq!(weekly.remaining_percent(), Some(0));
        assert!(!weekly.is_disabled);
        assert_eq!(
            weekly.reset_time,
            OffsetDateTime::from_unix_timestamp(1_796_294_757).ok()
        );

        let five_hour = bucket(QuotaWindow::FiveHour);
        assert!(five_hour.is_disabled);
        assert_eq!(five_hour.reset_time, None);
    }

    #[test]
    fn limiting_bucket_skips_disabled() {
        let report = report("quota-live.json");
        assert_eq!(
            most_constrained_id(&report.groups[1].buckets),
            Some("3p-weekly")
        );
    }

    #[test]
    fn decodes_partial_output() {
        let report = report("quota-partial.json");
        let gemini = &report.groups[0];
        let mut buckets = gemini.buckets.iter();
        let five_hour = buckets.find(|bucket| bucket.id == "gemini-5h").unwrap();
        assert_eq!(five_hour.remaining_percent(), Some(33));
        assert_eq!(five_hour.detail, "");
        assert_eq!(
            five_hour.reset_time,
            OffsetDateTime::from_unix_timestamp_nanos(1_796_080_530_250_000_000).ok()
        );
        assert_eq!(most_constrained_id(&gemini.buckets), Some("gemini-5h"));

        let third_party = &report.groups[1];
        assert_eq!(third_party.detail, "");
        assert_eq!(third_party.buckets[0].remaining_percent(), Some(99));
        let daily = &third_party.buckets[1];
        assert_eq!(daily.window, QuotaWindow::Other("daily".into()));
        assert_eq!(daily.reset_time, None);
    }

    #[test]
    fn missing_fraction_is_unknown() {
        let report = report("quota-partial.json");
        let buckets = &report.groups[1].buckets;
        assert_eq!(buckets[1].remaining_fraction, None);
        assert_eq!(buckets[1].remaining_percent(), None);
        assert_eq!(most_constrained_id(buckets), Some("3p-weekly"));
    }

    #[test]
    fn report_limiting_bucket_spans_groups() {
        let partial = all_buckets(&report("quota-partial.json"));
        let live = all_buckets(&report("quota-live.json"));
        assert_eq!(most_constrained_id(&partial), Some("gemini-5h"));
        let limiting = QuotaBucket::most_constrained(&live).unwrap();
        assert_eq!(limiting.remaining_percent(), Some(0));
    }

    #[test]
    fn rejects_failed_status() {
        let data =
            br#"{"status":"ERROR","response":"no quota summary is available for this account\n"}"#;
        assert_eq!(
            decode_report(data),
            Err(DecodeError::CommandFailed {
                status: "ERROR".into(),
                message: "no quota summary is available for this account".into(),
            })
        );
    }

    #[test]
    fn rejects_missing_data() {
        let expected = Err(DecodeError::MissingData {
            message: "nothing here".into(),
        });
        let without_data =
            br#"{"status":"SUCCESS","response":"nothing here","command":{"name":"usage"}}"#;
        assert_eq!(decode_report(without_data), expected);
        let without_command = br#"{"status":"SUCCESS","response":"nothing here"}"#;
        assert_eq!(decode_report(without_command), expected);
    }

    #[test]
    fn rejects_malformed() {
        let bad_date = r#"{"status":"SUCCESS","command":{"data":{"groups":[{"name":"G","buckets":[{"id":"b","name":"B","window":"weekly","reset_time":"tomorrow"}]}]}}}"#;
        for data in ["not json", "", bad_date] {
            let result = decode_report(data.as_bytes());
            assert!(
                matches!(result, Err(DecodeError::Malformed { .. })),
                "{data:?} gave {result:?}"
            );
        }
    }

    #[test]
    fn decodes_credits() {
        let credits = decode_credits(&fixture("credits.json")).unwrap();
        assert_eq!(credits.remaining, 0.0);
        assert_eq!(
            credits.upgrade_url.as_deref(),
            Some("https://antigravity.google/g1-upgrade")
        );
    }

    #[test]
    fn clamps_percent() {
        for (fraction, expected) in [
            (-0.5, 0),
            (0.0, 0),
            (0.005, 0),
            (0.8915457725524902, 89),
            (1.0, 100),
            (1.7, 100),
        ] {
            let bucket = QuotaBucket {
                id: "b".into(),
                name: "B".into(),
                detail: String::new(),
                window: QuotaWindow::Weekly,
                remaining_fraction: Some(fraction),
                reset_time: None,
                is_disabled: false,
            };
            assert_eq!(bucket.remaining_percent(), Some(expected), "{fraction}");
        }
    }

    // Rust only.

    #[test]
    fn keeps_only_web_upgrade_urls() {
        for (url, expected) in [
            ("https://example.com", Some("https://example.com")),
            ("http://example.com", Some("http://example.com")),
            ("javascript:alert(1)", None),
            ("", None),
        ] {
            let data = json!({
                "status": "SUCCESS",
                "command": { "data": { "remaining_credits": 1.5, "upgrade_uri": url } }
            });
            let credits = decode_credits(data.to_string().as_bytes()).unwrap();
            assert_eq!(credits.upgrade_url.as_deref(), expected);
        }
    }

    #[test]
    fn rejects_a_date_out_of_range_in_utc() {
        let date = "9999-12-31T23:59:59-01:00".to_string();
        assert!(matches!(
            parse_reset_time(date),
            Err(DecodeError::Malformed { .. })
        ));
    }

    #[test]
    fn errors_serialize_with_a_kind() {
        let error = DecodeError::CommandFailed {
            status: "ERROR".into(),
            message: "signed out".into(),
        };
        assert_eq!(
            serde_json::to_value(error).unwrap(),
            json!({ "kind": "commandFailed", "status": "ERROR", "message": "signed out" })
        );
    }

    #[test]
    fn parses_fractions_to_the_nearest_double() {
        let data =
            br#"{"status":"SUCCESS","command":{"data":{"remaining_credits":0.19844004278856286}}}"#;
        assert_eq!(decode_credits(data).unwrap().remaining, 0.19844004278856286);
    }
}
