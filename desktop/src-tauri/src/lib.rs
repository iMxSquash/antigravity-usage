mod commands;
pub mod core;
mod demo;
// Linux trays send no click events, so only Windows needs it.
#[cfg(any(windows, test))]
mod panel_toggle;
mod settings;
mod snapshot;
mod store;

use tauri::{
    menu::{Menu, MenuItem},
    tray::TrayIconBuilder,
    App, AppHandle, Emitter, Manager, WebviewWindow, Window, WindowEvent,
};

use store::{Environment, Store, StoreEvent};

const PANEL: &str = "panel";
const SETTINGS: &str = "settings";
const SNAPSHOT_CHANGED_EVENT: &str = "snapshot-changed";
const QUOTA_ALERTS_EVENT: &str = "quota-alerts";
const MENU_OPEN: &str = "open";
const MENU_QUIT: &str = "quit";

pub fn run() {
    let builder = tauri::Builder::default()
        // First, so that a second launch exits before anything else starts.
        .plugin(tauri_plugin_single_instance::init(|app, _args, _cwd| {
            show_panel(app);
        }));
    // Not in `setup`: a second launch can show, then blur, the panel before `setup` runs.
    #[cfg(windows)]
    let builder = builder.manage(panel_toggle::PanelToggle::default());
    let app = builder
        .invoke_handler(tauri::generate_handler![
            commands::get_snapshot,
            commands::refresh,
            commands::refresh_if_stale,
            commands::update_settings,
            commands::detected_cli_path,
            commands::show_settings,
            commands::hide_panel,
            commands::quit,
        ])
        .setup(|app| {
            create_tray(app)?;
            let handle = app.handle().clone();
            tauri::async_runtime::spawn(async move { handle.state::<Store>().poll().await });
            Ok(())
        })
        .on_window_event(handle_window_event)
        .build(tauri::generate_context!())
        .expect("error while building the Tauri application");
    // Not in `setup`: the windows are created just before it runs, and could already call a command.
    app.manage(create_store(&app).expect("the system reports the user's folders"));
    app.run(|_, _| {});
}

fn create_store(app: &App) -> tauri::Result<Store> {
    let paths = app.path();
    let environment = Environment {
        settings_path: paths.app_config_dir()?.join("settings.json"),
        cache_directory: paths.app_cache_dir()?,
        home: paths.home_dir()?,
        path_var: std::env::var_os("PATH"),
        is_demo: demo::is_enabled(),
    };
    let handle = app.handle().clone();
    Ok(Store::new(environment, move |event| {
        let sent = match event {
            StoreEvent::SnapshotChanged(snapshot) => handle.emit(SNAPSHOT_CHANGED_EVENT, snapshot),
            StoreEvent::QuotaAlerts(alerts) => handle.emit(QUOTA_ALERTS_EVENT, alerts),
        };
        if let Err(error) = sent {
            eprintln!("warning: could not notify the windows: {error}");
        }
    }))
}

fn create_tray(app: &App) -> tauri::Result<()> {
    let open = MenuItem::with_id(app, MENU_OPEN, "Open Antigravity Usage", true, None::<&str>)?;
    let quit = MenuItem::with_id(app, MENU_QUIT, "Quit Antigravity Usage", true, None::<&str>)?;
    let menu = Menu::with_items(app, &[&open, &quit])?;
    let icon = app
        .default_window_icon()
        .cloned()
        .expect("tauri.conf.json bundles an icon");

    let tray = TrayIconBuilder::with_id("main")
        .icon(icon)
        .menu(&menu)
        .on_menu_event(|app, event| match event.id().as_ref() {
            MENU_OPEN => show_panel(app),
            MENU_QUIT => app.exit(0),
            _ => {}
        });
    #[cfg(windows)]
    let tray = tray
        .show_menu_on_left_click(false)
        .on_tray_icon_event(|tray, event| toggle_panel(tray.app_handle(), event));
    tray.build(app)?;
    Ok(())
}

#[cfg(windows)]
fn toggle_panel(app: &AppHandle, event: tauri::tray::TrayIconEvent) {
    use tauri::tray::{MouseButton, MouseButtonState, TrayIconEvent};

    let TrayIconEvent::Click {
        button: MouseButton::Left,
        button_state,
        ..
    } = event
    else {
        return;
    };
    let Some(panel) = app.get_webview_window(PANEL) else {
        return;
    };
    let visible = panel.is_visible().unwrap_or(false);
    let toggle = app.state::<panel_toggle::PanelToggle>();
    match button_state {
        MouseButtonState::Down => toggle.pressed(visible, std::time::Instant::now()),
        MouseButtonState::Up if toggle.released(visible) => {
            let _ = panel.hide();
        }
        MouseButtonState::Up => show_panel(app),
    }
}

// Failing to show or hide a window is not worth a crash: the next click tries again.
fn show_panel(app: &AppHandle) {
    let Some(panel) = app.get_webview_window(PANEL) else {
        return;
    };
    let _ = panel.show();
    // Windows adds the taskbar button back each time the window is shown.
    #[cfg(windows)]
    let _ = panel.set_skip_taskbar(true);
    focus(panel);
}

fn focus(window: WebviewWindow) {
    // On Linux, `show` is queued and focusing a window that is still hidden does nothing.
    // Without focus, the panel would never get the blur event that hides it.
    #[cfg(target_os = "linux")]
    tauri::async_runtime::spawn(async move {
        let _ = window.set_focus();
    });
    #[cfg(not(target_os = "linux"))]
    let _ = window.set_focus();
}

fn handle_window_event(window: &Window, event: &WindowEvent) {
    match event {
        WindowEvent::Focused(false) if window.label() == PANEL => {
            #[cfg(windows)]
            if window.is_visible().unwrap_or(false) {
                window
                    .state::<panel_toggle::PanelToggle>()
                    .blurred(std::time::Instant::now());
            }
            let _ = window.hide();
        }
        // Closing would destroy the window, and the tray could never show it again.
        WindowEvent::CloseRequested { api, .. } => {
            api.prevent_close();
            let _ = window.hide();
        }
        _ => {}
    }
}
