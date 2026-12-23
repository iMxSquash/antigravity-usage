use std::{
    sync::{Mutex, MutexGuard},
    time::{Duration, Instant},
};

const SAME_PRESS: Duration = Duration::from_millis(300);

/// Decides whether a left click on the tray icon closes or opens the panel.
///
/// Pressing the icon takes focus from the panel, which hides it before the release arrives.
/// Looking only at the release, the click meant to close the panel would open it again.
#[derive(Default)]
pub struct PanelToggle(Mutex<State>);

#[derive(Default)]
struct State {
    blurred_at: Option<Instant>,
    open_at_press: bool,
}

impl PanelToggle {
    pub fn blurred(&self, now: Instant) {
        self.state().blurred_at = Some(now);
    }

    pub fn pressed(&self, visible: bool, now: Instant) {
        let mut state = self.state();
        let just_blurred = state
            .blurred_at
            .take()
            .is_some_and(|at| now.duration_since(at) < SAME_PRESS);
        state.open_at_press = visible || just_blurred;
    }

    /// Returns true when this click closes the panel.
    pub fn released(&self, visible: bool) -> bool {
        std::mem::take(&mut self.state().open_at_press) || visible
    }

    fn state(&self) -> MutexGuard<'_, State> {
        self.0.lock().expect("no holder of this lock panics")
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn click_opens_a_hidden_panel() {
        let toggle = PanelToggle::default();
        toggle.pressed(false, Instant::now());
        assert!(!toggle.released(false));
    }

    #[test]
    fn click_closes_the_panel_its_press_just_blurred() {
        let toggle = PanelToggle::default();
        let blur = Instant::now();
        toggle.blurred(blur);
        toggle.pressed(false, blur + Duration::from_millis(20));
        assert!(toggle.released(false));
    }

    #[test]
    fn click_closes_the_panel_when_the_press_arrives_before_the_blur() {
        let toggle = PanelToggle::default();
        let press = Instant::now();
        toggle.pressed(true, press);
        toggle.blurred(press + Duration::from_millis(20));
        assert!(toggle.released(false));
    }

    #[test]
    fn click_long_after_a_blur_opens_the_panel() {
        let toggle = PanelToggle::default();
        let blur = Instant::now();
        toggle.blurred(blur);
        toggle.pressed(false, blur + SAME_PRESS);
        assert!(!toggle.released(false));
    }

    #[test]
    fn closing_click_does_not_affect_the_next_one() {
        let toggle = PanelToggle::default();
        let press = Instant::now();
        toggle.pressed(true, press);
        assert!(toggle.released(false));
        toggle.pressed(false, press + Duration::from_secs(1));
        assert!(!toggle.released(false));
    }
}
