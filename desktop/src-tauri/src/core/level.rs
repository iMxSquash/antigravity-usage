use serde::Serialize;

use super::models::{QuotaBucket, QuotaGroup};

/// At or below this remaining percent, a limit is shown as running low.
pub const LOW_THRESHOLD_PERCENT: i64 = 20;

const MODELS_SUFFIX: &str = " models";

/// How urgent a bucket is. Drives every status color and wording together so they never disagree.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub enum QuotaLevel {
    Normal,
    Low,
    Exhausted,
}

impl QuotaLevel {
    pub fn from_remaining_percent(percent: i64) -> Self {
        if percent == 0 {
            Self::Exhausted
        } else if percent <= LOW_THRESHOLD_PERCENT {
            Self::Low
        } else {
            Self::Normal
        }
    }
}

impl QuotaBucket {
    pub fn level(&self) -> Option<QuotaLevel> {
        self.remaining_percent()
            .map(QuotaLevel::from_remaining_percent)
    }
}

/// The percent to show, as quota left or quota used depending on the user's setting.
pub fn displayed_percent(bucket: &QuotaBucket, shows_used: bool) -> Option<i64> {
    bucket
        .remaining_percent()
        .map(|percent| if shows_used { 100 - percent } else { percent })
}

impl QuotaGroup {
    /// Label for the group switch: "Gemini Models" reads as "Gemini", "Claude and GPT models" as "Claude & GPT".
    pub fn short_name(&self) -> String {
        // `get` instead of slicing: the split may fall inside a multi-byte character.
        let split = self.name.len().saturating_sub(MODELS_SUFFIX.len());
        let has_suffix = self
            .name
            .get(split..)
            .is_some_and(|end| end.eq_ignore_ascii_case(MODELS_SUFFIX));
        let without_suffix = if has_suffix {
            &self.name[..split]
        } else {
            &self.name
        };
        without_suffix.replace(" and ", " & ")
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::core::models::QuotaWindow;
    use serde_json::json;

    fn bucket(remaining_fraction: Option<f64>) -> QuotaBucket {
        QuotaBucket {
            id: "gemini-weekly".into(),
            name: String::new(),
            detail: String::new(),
            window: QuotaWindow::Weekly,
            remaining_fraction,
            reset_time: None,
            is_disabled: false,
        }
    }

    #[test]
    fn level_from_remaining_percent() {
        for (percent, level) in [
            (0, QuotaLevel::Exhausted),
            (1, QuotaLevel::Low),
            (20, QuotaLevel::Low),
            (21, QuotaLevel::Normal),
            (100, QuotaLevel::Normal),
        ] {
            assert_eq!(QuotaLevel::from_remaining_percent(percent), level);
        }
    }

    #[test]
    fn bucket_level() {
        assert_eq!(bucket(Some(0.009)).level(), Some(QuotaLevel::Exhausted));
        assert_eq!(bucket(Some(0.209)).level(), Some(QuotaLevel::Low));
        assert_eq!(bucket(Some(0.62)).level(), Some(QuotaLevel::Normal));
        assert_eq!(bucket(None).level(), None);
    }

    #[test]
    fn displays_remaining_or_used_percent() {
        assert_eq!(displayed_percent(&bucket(Some(0.62)), false), Some(62));
        assert_eq!(displayed_percent(&bucket(Some(0.62)), true), Some(38));
        assert_eq!(displayed_percent(&bucket(None), false), None);
        assert_eq!(displayed_percent(&bucket(None), true), None);
    }

    #[test]
    fn shortens_group_names() {
        for (name, expected) in [
            ("Gemini Models", "Gemini"),
            ("Claude and GPT models", "Claude & GPT"),
            ("Other", "Other"),
            ("Other models beta", "Other models beta"),
            ("Modèles étendus", "Modèles étendus"),
            ("ééééé", "ééééé"),
        ] {
            let group = QuotaGroup {
                name: name.into(),
                detail: String::new(),
                buckets: vec![],
            };
            assert_eq!(group.short_name(), expected);
        }
    }

    #[test]
    fn serializes_for_the_front_end() {
        assert_eq!(
            serde_json::to_value(QuotaLevel::Exhausted).unwrap(),
            json!("exhausted")
        );
    }
}
