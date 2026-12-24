use std::path::Path;

use super::models::{QuotaBucket, QuotaReport};

/// Reads a file from the fixtures shared with the Swift tests, by its path in that folder.
pub fn fixture(path: &str) -> Vec<u8> {
    let root = concat!(
        env!("CARGO_MANIFEST_DIR"),
        "/../../Tests/QuotaKitTests/Fixtures/"
    );
    std::fs::read(format!("{root}{path}")).unwrap_or_else(|error| panic!("{path}: {error}"))
}

pub fn all_buckets(report: &QuotaReport) -> Vec<QuotaBucket> {
    report
        .groups
        .iter()
        .flat_map(|group| group.buckets.clone())
        .collect()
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
