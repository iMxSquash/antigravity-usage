//! Owns the quota state shown by the windows and keeps it fresh. Port of `QuotaStore.swift`.

use std::{
    ffi::OsString,
    fs,
    future::Future,
    path::{Path, PathBuf},
    sync::{Arc, Mutex, MutexGuard},
};

use serde_json::Value;
use time::{Duration, OffsetDateTime};
use tokio::sync::Notify;

use crate::{
    core::{
        alerts::alerts,
        cli_locator::{abbreviate_home, CliLocator},
        cli_runner::{CliRunner, DEFAULT_TIMEOUT},
        decoder::{decode_credits, decode_report},
        models::{Credits, QuotaReport},
    },
    demo,
    settings::{Settings, SettingsFile},
    snapshot::{AlertView, AppError, Snapshot},
};

/// Opening the panel refreshes only when data is older than this, since each CLI call takes ~2 s.
const STALE_AFTER: Duration = Duration::seconds(60);
const LOG_FILE_NAME: &str = "cli.log";

pub enum StoreEvent {
    SnapshotChanged(Box<Snapshot>),
    QuotaAlerts(Vec<AlertView>),
}

/// What the store needs from the system, so tests can run it on a temporary folder.
pub struct Environment {
    pub settings_path: PathBuf,
    pub cache_directory: PathBuf,
    pub home: PathBuf,
    pub path_var: Option<OsString>,
    pub is_demo: bool,
}

pub struct Store {
    environment: Environment,
    settings_file: SettingsFile,
    state: Mutex<State>,
    refreshes: Coalescer,
    interval_changed: Notify,
    emit: Box<dyn Fn(StoreEvent) + Send + Sync>,
    /// Held from building a snapshot to sending it, so an older one never arrives last.
    emitting: Mutex<()>,
}

struct State {
    report: Option<QuotaReport>,
    credits: Option<Credits>,
    last_updated: Option<OffsetDateTime>,
    error: Option<AppError>,
    settings: Settings,
}

impl Store {
    pub fn new(
        environment: Environment,
        emit: impl Fn(StoreEvent) + Send + Sync + 'static,
    ) -> Self {
        let settings_file = SettingsFile {
            path: environment.settings_path.clone(),
            read_only: environment.is_demo,
        };
        Self {
            state: Mutex::new(State {
                report: None,
                credits: None,
                last_updated: None,
                error: None,
                settings: settings_file.load(),
            }),
            environment,
            settings_file,
            refreshes: Coalescer::default(),
            interval_changed: Notify::new(),
            emit: Box::new(emit),
            emitting: Mutex::new(()),
        }
    }

    pub fn snapshot(&self) -> Snapshot {
        let state = self.state();
        let settings = state.settings.clone();
        let headline_bucket_id = state.report.as_ref().and_then(|report| {
            let window = settings.menu_bar_window.quota_window();
            report
                .headline_bucket(settings.menu_bar_group.as_deref(), window.as_ref())
                .map(|bucket| bucket.id.clone())
        });
        Snapshot {
            report: state.report.as_ref().map(Into::into),
            credits: state.credits.clone(),
            last_updated: state.last_updated,
            error: state.error.clone(),
            is_refreshing: self.refreshes.is_running(),
            settings,
            headline_bucket_id,
            demo: self.environment.is_demo,
        }
    }

    /// Refreshes on the configured interval, forever.
    pub async fn poll(&self) {
        loop {
            self.refresh_if_stale().await;
            let interval =
                std::time::Duration::from_secs_f64(self.state().settings.refresh_interval);
            tokio::select! {
                () = tokio::time::sleep(interval) => {}
                () = self.interval_changed.notified() => {}
            }
        }
    }

    pub async fn refresh_if_stale(&self) {
        let last_updated = self.state().last_updated;
        if is_stale(last_updated, OffsetDateTime::now_utc()) {
            self.refresh().await;
        }
    }

    pub async fn refresh(&self) {
        self.refreshes
            .run(|| self.emit_snapshot(), || self.perform_refresh())
            .await;
    }

    pub fn update_settings(&self, patch: Value) -> Result<Snapshot, String> {
        let interval_changed = {
            let mut state = self.state();
            let updated = self.settings_file.update(&state.settings, patch)?;
            let changed = updated.refresh_interval != state.settings.refresh_interval;
            state.settings = updated;
            changed
        };
        if interval_changed {
            self.interval_changed.notify_one();
        }
        self.emit_snapshot();
        Ok(self.snapshot())
    }

    /// The CLI found without the user's override, to show in Settings.
    pub fn detected_cli_path(&self) -> Option<String> {
        let path = self.locator(None).locate().ok()?;
        Some(self.displayed_path(&path))
    }

    async fn perform_refresh(&self) {
        if self.environment.is_demo {
            let now = OffsetDateTime::now_utc();
            let mut state = self.state();
            state.report = Some(demo::report(now));
            state.credits = Some(demo::credits());
            state.last_updated = Some(now);
            state.error = None;
            return;
        }
        match self.fetch_report().await {
            Ok((runner, report)) => {
                self.store_report(report);
                self.refresh_credits(&runner).await;
            }
            Err(error) => self.state().error = Some(error),
        }
        self.emit_snapshot();
    }

    async fn fetch_report(&self) -> Result<(Arc<CliRunner>, QuotaReport), AppError> {
        let runner = Arc::new(self.make_runner()?);
        let report = decode_report(&run_slash(&runner, "/quota").await?)?;
        Ok((runner, report))
    }

    fn store_report(&self, report: QuotaReport) {
        let alerts = {
            let mut state = self.state();
            let alerts = if state.settings.notifications_enabled {
                alerts(
                    state.report.as_ref(),
                    &report,
                    &state.settings.alert_policy(),
                )
            } else {
                Vec::new()
            };
            state.report = Some(report);
            state.last_updated = Some(OffsetDateTime::now_utc());
            state.error = None;
            alerts
        };
        if !alerts.is_empty() {
            (self.emit)(StoreEvent::QuotaAlerts(
                alerts.into_iter().map(Into::into).collect(),
            ));
        }
        self.emit_snapshot();
    }

    /// Credits are secondary: a failure clears them rather than hiding valid quota data or showing stale credits.
    async fn refresh_credits(&self, runner: &Arc<CliRunner>) {
        let credits = match run_slash(runner, "/credits").await {
            Ok(output) => decode_credits(&output).map_err(AppError::from),
            Err(error) => Err(error),
        };
        self.state().credits = credits
            .inspect_err(|error| eprintln!("warning: credits refresh failed: {error:?}"))
            .ok();
    }

    fn make_runner(&self) -> Result<CliRunner, AppError> {
        let override_path = self.state().settings.effective_cli_override();
        let executable =
            self.locator(override_path)
                .locate()
                .map_err(|error| AppError::CliNotFound {
                    searched_paths: error
                        .searched_paths
                        .iter()
                        .map(|path| self.displayed_path(Path::new(path)))
                        .collect(),
                })?;
        let cache_directory = &self.environment.cache_directory;
        fs::create_dir_all(cache_directory).map_err(|error| AppError::Io {
            detail: error.to_string(),
        })?;
        Ok(CliRunner {
            executable,
            log_file: cache_directory.join(LOG_FILE_NAME),
            timeout: DEFAULT_TIMEOUT,
        })
    }

    fn locator(&self, override_path: Option<String>) -> CliLocator {
        CliLocator {
            override_path,
            home: self.environment.home.clone(),
            path_var: self.environment.path_var.clone(),
        }
    }

    /// `~` means nothing to most Windows users, so only Linux shortens paths.
    fn displayed_path(&self, path: &Path) -> String {
        if cfg!(target_os = "linux") {
            abbreviate_home(path, &self.environment.home)
        } else {
            path.to_string_lossy().into_owned()
        }
    }

    fn emit_snapshot(&self) {
        let _emitting = lock(&self.emitting);
        (self.emit)(StoreEvent::SnapshotChanged(Box::new(self.snapshot())));
    }

    fn state(&self) -> MutexGuard<'_, State> {
        lock(&self.state)
    }
}

fn lock<T>(mutex: &Mutex<T>) -> MutexGuard<'_, T> {
    mutex.lock().expect("no holder of this lock panics")
}

fn is_stale(last_updated: Option<OffsetDateTime>, now: OffsetDateTime) -> bool {
    // A date in the future means the clock went back: waiting to reach it could take hours.
    last_updated.map_or(true, |updated| {
        !(Duration::ZERO..STALE_AFTER).contains(&(now - updated))
    })
}

/// The runner blocks its thread, so it must stay off the async workers.
async fn run_slash(runner: &Arc<CliRunner>, command: &'static str) -> Result<Vec<u8>, AppError> {
    let runner = Arc::clone(runner);
    let output = tauri::async_runtime::spawn_blocking(move || runner.run_slash(command))
        .await
        .map_err(|error| AppError::Io {
            detail: error.to_string(),
        })?;
    Ok(output?)
}

/// Runs one refresh at a time. A request made meanwhile (e.g. for a new CLI path) is not dropped: it
/// makes the running refresh start over once.
#[derive(Default)]
struct Coalescer(Mutex<Progress>);

#[derive(Default)]
struct Progress {
    is_refreshing: bool,
    needs_another: bool,
}

impl Coalescer {
    fn is_running(&self) -> bool {
        lock(&self.0).is_refreshing
    }

    /// Calls `on_change` each time `is_running` changes.
    async fn run<F: Future<Output = ()>>(&self, on_change: impl Fn(), perform: impl Fn() -> F) {
        if !self.begin() {
            return;
        }
        on_change();
        loop {
            perform().await;
            if !self.begin_another() {
                break;
            }
        }
        on_change();
    }

    fn begin(&self) -> bool {
        let mut progress = lock(&self.0);
        progress.needs_another = progress.is_refreshing;
        !std::mem::replace(&mut progress.is_refreshing, true)
    }

    /// Checks for a waiting request and stops under one lock, so none can slip in between.
    fn begin_another(&self) -> bool {
        let mut progress = lock(&self.0);
        progress.is_refreshing = std::mem::take(&mut progress.needs_another);
        progress.is_refreshing
    }
}

#[cfg(test)]
mod tests {
    use std::cell::Cell;

    use serde_json::{json, to_value};
    use tauri::async_runtime::block_on;
    use tempfile::TempDir;

    use super::*;
    use crate::core::fixtures::{script_lock, write_executable};

    #[cfg(unix)]
    const CLI_NAME: &str = "antigravity";
    #[cfg(windows)]
    const CLI_NAME: &str = "antigravity.cmd";
    /// Prints `quota.json` or `credits.json` from its own folder, and fails when the file is missing.
    #[cfg(unix)]
    const CLI_SCRIPT: &str = "#!/bin/sh\ncat \"$(dirname \"$0\")$4.json\"\n";
    #[cfg(windows)]
    const CLI_SCRIPT: &str = "@echo off\r\n\
        if \"%4\"==\"/quota\" type \"%~dp0quota.json\" || exit /b 1\r\n\
        if \"%4\"==\"/credits\" type \"%~dp0credits.json\" || exit /b 1\r\n";

    struct Fixture {
        directory: TempDir,
        store: Store,
        events: Arc<Mutex<Vec<Value>>>,
        _scripts: MutexGuard<'static, ()>,
    }

    impl Fixture {
        fn new(is_demo: bool) -> Self {
            let scripts = script_lock();
            let directory = TempDir::new().unwrap();
            let root = directory.path();
            let events = Arc::new(Mutex::new(Vec::new()));
            let sent = Arc::clone(&events);
            let store = Store::new(
                Environment {
                    settings_path: root.join("settings.json"),
                    cache_directory: root.join("cache"),
                    home: root.join("home"),
                    path_var: None,
                    is_demo,
                },
                move |event| {
                    lock(&sent).push(match event {
                        StoreEvent::SnapshotChanged(snapshot) => to_value(snapshot).unwrap(),
                        StoreEvent::QuotaAlerts(alerts) => json!({"alerts": alerts}),
                    });
                },
            );
            Self {
                directory,
                store,
                events,
                _scripts: scripts,
            }
        }

        fn with_cli() -> Self {
            let fixture = Self::new(false);
            let cli = fixture.directory.path().join(CLI_NAME);
            write_executable(&cli, CLI_SCRIPT);
            fixture.use_cli(&cli.to_string_lossy());
            fixture
        }

        fn use_cli(&self, path: &str) {
            self.store
                .update_settings(json!({"cliPathOverride": path}))
                .unwrap();
        }

        fn answer_quota(&self, remaining: f64) {
            self.answer(
                "quota",
                json!({"groups": [{"name": "Gemini Models", "buckets": [
                    {"id": "gemini-5h", "name": "5h", "window": "5h", "remaining_fraction": remaining},
                    {"id": "gemini-weekly", "name": "W", "window": "weekly", "remaining_fraction": 0.9},
                ]}]}),
            );
        }

        fn answer(&self, command: &str, data: Value) {
            let envelope = json!({"status": "SUCCESS", "command": {"data": data}});
            let path = self.directory.path().join(format!("{command}.json"));
            fs::write(path, envelope.to_string()).unwrap();
        }

        /// Refreshes and returns the events it sent.
        fn refresh(&self) -> Vec<Value> {
            lock(&self.events).clear();
            block_on(self.store.refresh());
            lock(&self.events).clone()
        }
    }

    #[test]
    fn overlapping_refreshes_perform_exactly_twice() {
        let coalescer = Coalescer::default();
        let (performed, changes) = (Cell::new(0), Cell::new(0));
        let refresh = || {
            coalescer.run(
                || changes.set(changes.get() + 1),
                || async {
                    performed.set(performed.get() + 1);
                    tokio::time::sleep(std::time::Duration::from_millis(1)).await;
                },
            )
        };
        block_on(async { tokio::join!(refresh(), refresh()) });
        assert_eq!((performed.get(), changes.get()), (2, 2));
        assert!(!coalescer.is_running());

        block_on(refresh());
        assert_eq!(performed.get(), 3);
    }

    #[test]
    fn data_is_stale_after_a_minute() {
        let now = OffsetDateTime::UNIX_EPOCH;
        assert!(is_stale(None, now));
        assert!(!is_stale(Some(now), now + Duration::seconds(59)));
        assert!(is_stale(Some(now), now + Duration::seconds(60)));
        assert!(is_stale(Some(now), now - Duration::hours(1)));
    }

    #[test]
    fn refresh_sends_the_report_before_the_credits() {
        let fixture = Fixture::with_cli();
        fixture.answer_quota(0.5);
        fixture.answer("credits", json!({"remaining_credits": 12.5}));

        let events = fixture.refresh();

        let steps: Vec<_> = events
            .iter()
            .map(|event| {
                (
                    event["isRefreshing"].as_bool().unwrap(),
                    event["headlineBucketId"].as_str(),
                    event["credits"]["remaining"].as_f64(),
                )
            })
            .collect();
        assert_eq!(
            steps,
            [
                (true, None, None),
                (true, Some("gemini-5h"), None),
                (true, Some("gemini-5h"), Some(12.5)),
                (false, Some("gemini-5h"), Some(12.5)),
            ]
        );
        assert!(events[3]["lastUpdated"].is_string());
        assert!(fixture.directory.path().join("cache").is_dir());
    }

    #[test]
    fn failed_credits_are_cleared_without_an_error() {
        let fixture = Fixture::with_cli();
        fixture.answer_quota(0.5);
        fixture.answer("credits", json!({"remaining_credits": 12.5}));
        fixture.refresh();
        fs::remove_file(fixture.directory.path().join("credits.json")).unwrap();

        let last = fixture.refresh().pop().unwrap();

        assert_eq!(last["credits"], json!(null));
        assert_eq!(last["error"], json!(null));
    }

    #[test]
    fn errors_keep_the_previous_data() {
        let fixture = Fixture::with_cli();
        fixture.answer_quota(0.5);
        fixture.answer("credits", json!({"remaining_credits": 12.5}));
        let before = fixture.refresh().pop().unwrap();
        let expect_only_error = |expected: Value| {
            let after = fixture.refresh().pop().unwrap();
            assert_eq!(after["error"], expected);
            for key in ["report", "credits", "lastUpdated"] {
                assert!(!after[key].is_null());
                assert_eq!(after[key], before[key], "{key}");
            }
        };

        fixture.answer("quota", json!(null));
        expect_only_error(
            json!({"kind": "decode", "detail": {"kind": "missingData", "message": ""}}),
        );
        fixture.use_cli("/nope");
        expect_only_error(json!({"kind": "cliNotFound", "searchedPaths": ["/nope"]}));
    }

    #[test]
    fn alerts_are_sent_only_when_notifications_are_enabled() {
        let fixture = Fixture::with_cli();
        let alerts = |events: Vec<Value>| -> Vec<Value> {
            events
                .into_iter()
                .filter_map(|event| event.get("alerts").cloned())
                .collect()
        };
        fixture.answer_quota(0.5);
        fixture.refresh();
        fixture.answer_quota(0.2);
        assert!(alerts(fixture.refresh()).is_empty());

        fixture
            .store
            .update_settings(json!({"notificationsEnabled": true}))
            .unwrap();
        fixture.answer_quota(0.05);
        let sent = alerts(fixture.refresh());
        assert_eq!(sent.len(), 1);
        assert_eq!(sent[0][0]["threshold"], 10);
        assert_eq!(sent[0][0]["bucket"]["remainingPercent"], 5);
        assert!(alerts(fixture.refresh()).is_empty());
    }

    #[test]
    fn settings_update_sends_the_new_snapshot_and_a_rejected_one_changes_nothing() {
        let fixture = Fixture::new(false);
        let snapshot = fixture
            .store
            .update_settings(json!({"showsUsedPercent": true}))
            .unwrap();
        assert!(snapshot.settings.shows_used_percent);
        assert_eq!(
            *lock(&fixture.events),
            [to_value(&snapshot).unwrap()].to_vec()
        );

        let rejected = json!({"showsUsedPercent": 1});
        assert!(fixture.store.update_settings(rejected).is_err());
        assert_eq!(fixture.store.snapshot().settings, snapshot.settings);
        assert_eq!(lock(&fixture.events).len(), 1);
    }

    #[test]
    fn only_a_new_refresh_interval_wakes_the_poll_loop() {
        let fixture = Fixture::new(false);
        let wakes_after = |patch: Value| {
            fixture.store.update_settings(patch).unwrap();
            block_on(async {
                let wait = std::time::Duration::from_millis(10);
                tokio::time::timeout(wait, fixture.store.interval_changed.notified())
                    .await
                    .is_ok()
            })
        };
        assert!(!wakes_after(json!({"showsUsedPercent": true})));
        assert!(wakes_after(json!({"refreshInterval": 60})));
        assert!(!wakes_after(json!({"refreshInterval": 60})));
    }

    #[test]
    fn demo_mode_serves_sample_data_and_never_writes_settings() {
        let fixture = Fixture::new(true);
        fixture.use_cli("/nope");

        let last = fixture.refresh().pop().unwrap();

        assert_eq!(last["demo"], true);
        assert_eq!(last["error"], json!(null));
        assert_eq!(last["credits"]["remaining"], 250.0);
        assert_eq!(last["headlineBucketId"], "3p-5h");
        assert_eq!(
            fs::read_dir(fixture.directory.path()).unwrap().count(),
            0,
            "nothing is written to disk"
        );
    }
}
