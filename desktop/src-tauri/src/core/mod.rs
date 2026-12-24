//! Platform-independent port of the Swift QuotaKit. Never import tauri here.
pub mod alerts;
pub mod cli_locator;
pub mod cli_runner;
pub mod decoder;
#[cfg(test)]
pub(crate) mod fixtures;
#[cfg(test)]
mod golden;
pub mod level;
pub mod models;
