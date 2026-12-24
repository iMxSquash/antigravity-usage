//! Commands the windows call through `src/lib/ipc.ts`.
//! Those marked `async` touch the disk or the CLI, or wait for one that does, so they must not run on the main thread.

use serde_json::Value;
use tauri::{AppHandle, Emitter, Manager, State};

use crate::{focus, snapshot::Snapshot, store::Store, PANEL, SETTINGS};

const SETTINGS_TAB_EVENT: &str = "settings-tab";

#[tauri::command(async)]
pub fn get_snapshot(store: State<'_, Store>) -> Snapshot {
    store.snapshot()
}

// Tauri requires a `Result` from async commands that borrow the state.
#[tauri::command]
pub async fn refresh(store: State<'_, Store>) -> Result<(), ()> {
    store.refresh().await;
    Ok(())
}

#[tauri::command]
pub async fn refresh_if_stale(store: State<'_, Store>) -> Result<(), ()> {
    store.refresh_if_stale().await;
    Ok(())
}

#[tauri::command(async)]
pub fn update_settings(store: State<'_, Store>, patch: Value) -> Result<Snapshot, String> {
    store.update_settings(patch)
}

#[tauri::command(async)]
pub fn detected_cli_path(store: State<'_, Store>) -> Option<String> {
    store.detected_cli_path()
}

#[tauri::command]
pub fn show_settings(app: AppHandle, tab: Option<String>) {
    let Some(settings) = app.get_webview_window(SETTINGS) else {
        return;
    };
    let _ = settings.show();
    // Windows does not focus a minimized window.
    let _ = settings.unminimize();
    focus(settings);
    if let Some(tab) = tab {
        let _ = app.emit(SETTINGS_TAB_EVENT, tab);
    }
}

#[tauri::command]
pub fn hide_panel(app: AppHandle) {
    if let Some(panel) = app.get_webview_window(PANEL) {
        let _ = panel.hide();
    }
}

#[tauri::command]
pub fn quit(app: AppHandle) {
    app.exit(0);
}
