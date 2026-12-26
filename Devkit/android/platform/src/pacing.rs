use std::{
    cell::Cell,
    time::{Duration, Instant},
};

#[derive(Default)]
pub struct Pacing(Cell<Option<Instant>>);

impl Pacing {
    pub fn due(&self, now: Instant, interval: Duration) -> Instant {
        self.0.get().map_or(now, |last| last + interval)
    }

    pub fn begin(&self, interval: Duration) -> bool {
        let now = Instant::now();
        let is_due = self.due(now, interval) <= now;
        if is_due {
            self.0.set(Some(now));
        }
        is_due
    }
}
