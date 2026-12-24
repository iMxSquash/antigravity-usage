use std::path::Path;
use std::sync::{Mutex, MutexGuard, PoisonError};

use super::models::{QuotaBucket, QuotaReport, QuotaWindow};

/// Reads a file from the fixtures shared with the Swift tests, by its path in that folder.
pub fn fixture(path: &str) -> Vec<u8> {
    let root = concat!(
        env!("CARGO_MANIFEST_DIR"),
        "/../../Tests/QuotaKitTests/Fixtures/"
    );
    std::fs::read(format!("{root}{path}")).unwrap_or_else(|error| panic!("{path}: {error}"))
}

/// An enabled weekly bucket without a reset time.
pub fn weekly_bucket(remaining_fraction: Option<f64>) -> QuotaBucket {
    QuotaBucket {
        id: "gemini-weekly".into(),
        name: "Weekly Limit Remaining".into(),
        detail: String::new(),
        window: QuotaWindow::Weekly,
        remaining_fraction,
        reset_time: None,
        is_disabled: false,
    }
}

pub fn all_buckets(report: &QuotaReport) -> Vec<QuotaBucket> {
    report
        .groups
        .iter()
        .flat_map(|group| group.buckets.clone())
        .collect()
}

/// On Linux, a script cannot run while a process forked by another test still holds it open for
/// writing, so tests that run scripts hold this lock to go one at a time.
pub fn script_lock() -> MutexGuard<'static, ()> {
    static ONE_AT_A_TIME: Mutex<()> = Mutex::new(());
    ONE_AT_A_TIME.lock().unwrap_or_else(PoisonError::into_inner)
}

/// Writes a file the system accepts to run, creating its parent folders.
pub fn write_executable(path: &Path, contents: &str) {
    std::fs::create_dir_all(path.parent().unwrap()).unwrap();
    std::fs::write(path, contents).unwrap();
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        std::fs::set_permissions(path, std::fs::Permissions::from_mode(0o755)).unwrap();
    }
}
