module model

// Only an authorized layout edit may signal a stale per-object revision.
// Carry no actor, portfolio, coordinates, or unapproved replacement state.
pub struct LayoutConflict {
	Error
}

pub fn (_ LayoutConflict) msg() string {
	return 'This map item changed. Refresh the map before editing it again.'
}
