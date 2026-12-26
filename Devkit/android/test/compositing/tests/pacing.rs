#[path = "../../../platform/src/pacing.rs"]
mod pacing;

use pacing::Pacing;
use std::time::{Duration, Instant};

const INTERVAL: Duration = Duration::from_secs(60);

#[test]
fn the_first_frame_is_never_put_off() {
    let refused = (0..10_000).filter(|_| !Pacing::default().begin(INTERVAL)).count();
    assert_eq!(refused, 0);
}

#[test]
fn the_next_frame_waits_for_the_interval() {
    let pacing = Pacing::default();
    let start = Instant::now();
    assert!(pacing.begin(INTERVAL));
    assert!(!pacing.begin(INTERVAL));
    assert!(pacing.due(start, INTERVAL) >= start + INTERVAL);
    assert!(pacing.begin(Duration::ZERO));
}
