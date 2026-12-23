pub mod core;
// Linux trays send no click events, so only Windows needs it.
#[cfg(any(windows, test))]
mod panel_toggle;

use tauri::{
    menu::{Menu, MenuItem},
    tray::TrayIconBuilder,
    App, AppHandle, Manager, Window, WindowEvent,
};

const PANEL: &str = "panel";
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
    builder
        .setup(|app| {
            create_tray(app)?;
            Ok(())
        })
        .on_window_event(handle_window_event)
        .run(tauri::generate_context!())
        .expect("error while running the Tauri application");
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
    // On Linux, `show` is queued and focusing a window that is still hidden does nothing.
    // Without focus, the panel would never get the blur event that hides it.
    #[cfg(target_os = "linux")]
    tauri::async_runtime::spawn(async move {
        let _ = panel.set_focus();
    });
    #[cfg(not(target_os = "linux"))]
    let _ = panel.set_focus();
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
