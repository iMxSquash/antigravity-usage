/// Reads a file from the fixtures shared with the Swift tests, by its path in that folder.
pub fn fixture(path: &str) -> Vec<u8> {
    let root = concat!(
        env!("CARGO_MANIFEST_DIR"),
        "/../../Tests/QuotaKitTests/Fixtures/"
    );
    std::fs::read(format!("{root}{path}")).unwrap_or_else(|error| panic!("{path}: {error}"))
}
