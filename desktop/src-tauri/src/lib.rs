mod core;

use tauri::{
    menu::{Menu, MenuItem},
    tray::TrayIconBuilder,
    App, AppHandle, Manager, Window, WindowEvent,
};

const PANEL: &str = "panel";
const SETTINGS: &str = "settings";

/// When the panel last hid because it lost focus.
#[cfg(windows)]
#[derive(Default)]
struct PanelBlurredAt(std::sync::Mutex<Option<std::time::Instant>>);

pub fn run() {
    tauri::Builder::default()
        // First, so that a second launch exits before anything else starts.
        .plugin(tauri_plugin_single_instance::init(|app, _args, _cwd| {
            show_panel(app);
        }))
        .setup(|app| {
            #[cfg(windows)]
            app.manage(PanelBlurredAt::default());
            create_tray(app)?;
            Ok(())
        })
        .on_window_event(handle_window_event)
        .run(tauri::generate_context!())
        .expect("error while running the Tauri application");
}

fn create_tray(app: &App) -> tauri::Result<()> {
    let open = MenuItem::with_id(app, "open", "Open Antigravity Usage", true, None::<&str>)?;
    let quit = MenuItem::with_id(app, "quit", "Quit Antigravity Usage", true, None::<&str>)?;
    let menu = Menu::with_items(app, &[&open, &quit])?;
    let icon = app
        .default_window_icon()
        .cloned()
        .expect("tauri.conf.json bundles an icon");

    let tray = TrayIconBuilder::with_id("main")
        .icon(icon)
        .menu(&menu)
        .on_menu_event(|app, event| match event.id().as_ref() {
            "open" => show_panel(app),
            "quit" => app.exit(0),
            _ => {}
        });
    #[cfg(windows)]
    let tray = toggle_panel_on_left_click(tray);
    tray.build(app)?;
    Ok(())
}

/// Windows only: Linux trays send no click events, they only open the menu.
#[cfg(windows)]
fn toggle_panel_on_left_click(tray: TrayIconBuilder<tauri::Wry>) -> TrayIconBuilder<tauri::Wry> {
    use tauri::tray::{MouseButton, MouseButtonState, TrayIconEvent};

    tray.show_menu_on_left_click(false)
        .on_tray_icon_event(|tray, event| {
            if let TrayIconEvent::Click {
                button: MouseButton::Left,
                button_state: MouseButtonState::Up,
                ..
            } = event
            {
                toggle_panel(tray.app_handle());
            }
        })
}

/// Pressing the tray icon takes focus from the panel, which hides it before the release arrives.
/// Without this check, the click meant to close the panel would open it again.
#[cfg(any(windows, test))]
fn closed_by_this_click(since_blur: Option<std::time::Duration>) -> bool {
    const CLICK_MAX_MS: u128 = 300;
    since_blur.is_some_and(|elapsed| elapsed.as_millis() < CLICK_MAX_MS)
}

#[cfg(windows)]
fn toggle_panel(app: &AppHandle) {
    let since_blur = app
        .state::<PanelBlurredAt>()
        .0
        .lock()
        .expect("no holder of this lock panics")
        .take()
        .map(|at| at.elapsed());
    let Some(panel) = app.get_webview_window(PANEL) else {
        return;
    };
    if panel.is_visible().unwrap_or(false) {
        let _ = panel.hide();
    } else if !closed_by_this_click(since_blur) {
        show_panel(app);
    }
}

// Failing to show or hide a window is not worth a crash: the next click tries again.
fn show_panel(app: &AppHandle) {
    if let Some(panel) = app.get_webview_window(PANEL) {
        let _ = panel.show();
        let _ = panel.set_focus();
    }
}

fn handle_window_event(window: &Window, event: &WindowEvent) {
    match (window.label(), event) {
        (PANEL, WindowEvent::Focused(false)) => {
            #[cfg(windows)]
            if window.is_visible().unwrap_or(false) {
                *window
                    .state::<PanelBlurredAt>()
                    .0
                    .lock()
                    .expect("no holder of this lock panics") = Some(std::time::Instant::now());
            }
            let _ = window.hide();
        }
        (SETTINGS, WindowEvent::CloseRequested { api, .. }) => {
            api.prevent_close();
            let _ = window.hide();
        }
        _ => {}
    }
}

#[cfg(test)]
mod tests {
    use super::closed_by_this_click;
    use std::time::Duration;

    #[test]
    fn click_that_just_blurred_the_panel_does_not_reopen_it() {
        assert!(closed_by_this_click(Some(Duration::from_millis(120))));
    }

    #[test]
    fn later_or_first_click_opens_the_panel() {
        assert!(!closed_by_this_click(Some(Duration::from_millis(300))));
        assert!(!closed_by_this_click(None));
    }
}
