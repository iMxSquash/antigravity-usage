//! Platform-independent port of the Swift QuotaKit. Never import tauri here.
pub mod decoder;
#[cfg(test)]
mod fixtures;
#[cfg(test)]
mod golden;
pub mod models;
