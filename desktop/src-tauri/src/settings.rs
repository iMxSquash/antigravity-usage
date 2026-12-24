//! User settings, saved as JSON. Port of `AppSettings.swift`.

use std::{
    fs,
    io::{self, Write},
    path::PathBuf,
};

use serde::{Deserialize, Serialize};
use serde_json::Value;

use crate::core::{alerts::AlertPolicy, models::QuotaWindow};

const REFRESH_OPTIONS_SECONDS: [f64; 6] = [60.0, 120.0, 300.0, 600.0, 900.0, 1_800.0];
const DEFAULT_REFRESH_SECONDS: f64 = 300.0;
const DEFAULT_THRESHOLDS: [i64; 3] = [0, 10, 25];
const LANGUAGES: [&str; 2] = ["en", "fr"];

#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum MenuBarWindow {
    FiveHour,
    Weekly,
    /// Also what an unknown value reads as.
    #[serde(other)]
    MostConstrained,
}

impl MenuBarWindow {
    pub fn quota_window(self) -> Option<QuotaWindow> {
        match self {
            Self::MostConstrained => None,
            Self::FiveHour => Some(QuotaWindow::FiveHour),
            Self::Weekly => Some(QuotaWindow::Weekly),
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum MenuBarStyle {
    IconOnly,
    PercentOnly,
    /// Also what an unknown value reads as.
    #[serde(other)]
    IconAndPercent,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct Settings {
    /// Seconds between two refreshes, always one of `REFRESH_OPTIONS_SECONDS`.
    pub refresh_interval: f64,
    /// `None` means all groups.
    pub menu_bar_group: Option<String>,
    pub menu_bar_window: MenuBarWindow,
    pub shows_time_marker_in_menu_bar: bool,
    pub panel_group: Option<String>,
    pub menu_bar_style: MenuBarStyle,
    pub shows_used_percent: bool,
    pub uses_status_colors: bool,
    pub notifications_enabled: bool,
    pub alert_thresholds: Vec<i64>,
    pub notify_on_reset: bool,
    /// `None` follows the system.
    pub language_code: Option<String>,
    /// As typed by the user; read it through `effective_cli_override`.
    pub cli_path_override: String,
    pub launch_at_login: bool,
}

impl Default for Settings {
    fn default() -> Self {
        Self {
            refresh_interval: DEFAULT_REFRESH_SECONDS,
            menu_bar_group: None,
            menu_bar_window: MenuBarWindow::MostConstrained,
            shows_time_marker_in_menu_bar: false,
            panel_group: None,
            menu_bar_style: MenuBarStyle::IconAndPercent,
            shows_used_percent: false,
            uses_status_colors: false,
            notifications_enabled: false,
            alert_thresholds: DEFAULT_THRESHOLDS.to_vec(),
            notify_on_reset: true,
            language_code: None,
            cli_path_override: String::new(),
            launch_at_login: false,
        }
    }
}

impl Settings {
    pub fn effective_cli_override(&self) -> Option<String> {
        let trimmed = self.cli_path_override.trim();
        (!trimmed.is_empty()).then(|| trimmed.to_owned())
    }

    pub fn alert_policy(&self) -> AlertPolicy {
        AlertPolicy {
            thresholds: self.alert_thresholds.iter().copied().collect(),
            notify_on_reset: self.notify_on_reset,
        }
    }

    fn normalize(&mut self) {
        self.refresh_interval = if self.refresh_interval > 0.0 {
            nearest_refresh_option(self.refresh_interval)
        } else {
            DEFAULT_REFRESH_SECONDS
        };
        self.alert_thresholds.sort_unstable();
        self.alert_thresholds.dedup();
        self.language_code
            .take_if(|code| !LANGUAGES.contains(&code.as_str()));
    }

    fn patched(&self, patch: Value) -> Result<Self, String> {
        let Value::Object(patch) = patch else {
            return Err("the settings patch is not an object".into());
        };
        let mut merged = serde_json::to_value(self).map_err(|error| error.to_string())?;
        for (key, value) in patch {
            merged[key] = value;
        }
        let mut settings: Self =
            serde_json::from_value(merged).map_err(|error| error.to_string())?;
        settings.normalize();
        Ok(settings)
    }
}

/// On a tie, the first option wins.
fn nearest_refresh_option(seconds: f64) -> f64 {
    REFRESH_OPTIONS_SECONDS
        .into_iter()
        .reduce(|nearest, option| {
            if (option - seconds).abs() < (nearest - seconds).abs() {
                option
            } else {
                nearest
            }
        })
        .unwrap_or(DEFAULT_REFRESH_SECONDS)
}

pub struct SettingsFile {
    pub path: PathBuf,
    /// Demo mode never writes the file.
    pub read_only: bool,
}

impl SettingsFile {
    /// A file that cannot be read gives the defaults and stays as is, so the user can still repair it.
    pub fn load(&self) -> Settings {
        let mut settings = self.read().unwrap_or_else(|error| {
            if error.kind() != io::ErrorKind::NotFound {
                eprintln!("warning: using default settings: {error}");
            }
            Settings::default()
        });
        settings.normalize();
        settings
    }

    /// Returns `current` with `patch` applied, once it is saved.
    pub fn update(&self, current: &Settings, patch: Value) -> Result<Settings, String> {
        let settings = current.patched(patch)?;
        if !self.read_only {
            self.write(&settings).map_err(|error| error.to_string())?;
        }
        Ok(settings)
    }

    fn read(&self) -> io::Result<Settings> {
        Ok(serde_json::from_slice(&fs::read(&self.path)?)?)
    }

    /// Renaming a complete file over the old one means a crash never leaves half a file.
    fn write(&self, settings: &Settings) -> io::Result<()> {
        if let Some(directory) = self.path.parent() {
            fs::create_dir_all(directory)?;
        }
        let temporary = self.path.with_extension("json.tmp");
        let mut file = fs::File::create(&temporary)?;
        file.write_all(&serde_json::to_vec_pretty(settings)?)?;
        // Without it, a power cut could keep the rename but lose the contents.
        file.sync_all()?;
        drop(file);
        fs::rename(&temporary, &self.path)
    }
}

#[cfg(test)]
mod tests {
    use serde_json::json;
    use tempfile::TempDir;

    use super::*;

    fn file_in(directory: &TempDir) -> SettingsFile {
        SettingsFile {
            path: directory.path().join("config").join("settings.json"),
            read_only: false,
        }
    }

    fn load(contents: &str) -> Settings {
        let directory = TempDir::new().unwrap();
        let file = file_in(&directory);
        fs::create_dir_all(file.path.parent().unwrap()).unwrap();
        fs::write(&file.path, contents).unwrap();
        let settings = file.load();
        assert_eq!(fs::read_to_string(&file.path).unwrap(), contents);
        settings
    }

    #[test]
    fn missing_file_gives_the_defaults() {
        let directory = TempDir::new().unwrap();
        let settings = file_in(&directory).load();
        assert_eq!(
            serde_json::to_value(settings).unwrap(),
            json!({
                "refreshInterval": 300.0,
                "menuBarGroup": null,
                "menuBarWindow": "mostConstrained",
                "showsTimeMarkerInMenuBar": false,
                "panelGroup": null,
                "menuBarStyle": "iconAndPercent",
                "showsUsedPercent": false,
                "usesStatusColors": false,
                "notificationsEnabled": false,
                "alertThresholds": [0, 10, 25],
                "notifyOnReset": true,
                "languageCode": null,
                "cliPathOverride": "",
                "launchAtLogin": false,
            })
        );
        assert!(!directory.path().join("config").exists());
    }

    #[test]
    fn refresh_interval_snaps_to_the_nearest_option() {
        for (stored, expected) in [
            ("45", 60.0),
            ("400", 300.0),
            ("0", 300.0),
            ("-5", 300.0),
            ("2000", 1800.0),
            // Ties: the first option wins.
            ("90", 60.0),
            ("450", 300.0),
        ] {
            let settings = load(&format!(r#"{{"refreshInterval": {stored}}}"#));
            assert_eq!(settings.refresh_interval, expected, "{stored}");
        }
    }

    #[test]
    fn alert_thresholds_are_sorted_and_an_explicit_empty_list_is_kept() {
        assert_eq!(
            load(r#"{"alertThresholds": []}"#).alert_thresholds,
            [0i64; 0]
        );
        assert_eq!(
            load(r#"{"alertThresholds": [25, 0, 25]}"#).alert_thresholds,
            [0, 25]
        );
        assert_eq!(load("{}").alert_thresholds, [0, 10, 25]);
    }

    #[test]
    fn unknown_choices_fall_back_without_losing_the_other_settings() {
        let settings = load(
            r#"{"menuBarWindow": "monthly", "menuBarStyle": "huge", "languageCode": "de", "showsUsedPercent": true}"#,
        );
        assert_eq!(settings.menu_bar_window, MenuBarWindow::MostConstrained);
        assert_eq!(settings.menu_bar_style, MenuBarStyle::IconAndPercent);
        assert_eq!(settings.language_code, None);
        assert!(settings.shows_used_percent);
        assert_eq!(
            load(r#"{"menuBarWindow": "fiveHour"}"#).menu_bar_window,
            MenuBarWindow::FiveHour
        );
    }

    #[test]
    fn invalid_file_gives_the_defaults_and_stays_untouched() {
        assert_eq!(load("{not json"), Settings::default());
        assert_eq!(load(r#"{"notifyOnReset": "yes"}"#), Settings::default());
    }

    #[test]
    fn update_merges_normalizes_and_saves() {
        let directory = TempDir::new().unwrap();
        let file = file_in(&directory);
        let current = Settings {
            menu_bar_group: Some("Gemini Models".into()),
            shows_used_percent: true,
            ..Settings::default()
        };
        let updated = file
            .update(
                &current,
                json!({"refreshInterval": 45, "menuBarGroup": null}),
            )
            .unwrap();
        assert_eq!(
            updated,
            Settings {
                refresh_interval: 60.0,
                shows_used_percent: true,
                ..Settings::default()
            }
        );
        assert_eq!(file.load(), updated);
        assert!(!file.path.with_extension("json.tmp").exists());
    }

    #[test]
    fn update_with_an_invalid_type_is_rejected_and_saves_nothing() {
        let directory = TempDir::new().unwrap();
        let file = file_in(&directory);
        for patch in [
            json!({"notifyOnReset": "yes"}),
            json!({"menuBarWindow": 5}),
            json!([1]),
        ] {
            assert!(file.update(&Settings::default(), patch).is_err());
        }
        assert!(!file.path.exists());
    }

    #[test]
    fn read_only_file_is_never_written() {
        let directory = TempDir::new().unwrap();
        let file = SettingsFile {
            read_only: true,
            ..file_in(&directory)
        };
        let updated = file
            .update(&Settings::default(), json!({"showsUsedPercent": true}))
            .unwrap();
        assert!(updated.shows_used_percent);
        assert!(!directory.path().join("config").exists());
    }

    #[test]
    fn cli_override_is_trimmed_and_empty_means_none() {
        let with_path = |path: &str| Settings {
            cli_path_override: path.into(),
            ..Settings::default()
        };
        assert_eq!(with_path("  ").effective_cli_override(), None);
        assert_eq!(
            with_path(" /opt/antigravity\n")
                .effective_cli_override()
                .as_deref(),
            Some("/opt/antigravity")
        );
    }
}
