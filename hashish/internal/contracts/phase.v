module contracts

pub const phase_invalid = 0
pub const phase_done = 1
pub const phase_aborted = 2
pub const phase_faulted = 3
pub const phase_next = 4
pub const phase_sleeping = 5

// A scheduled retry is only meaningful for a pending generation. Keep
// unexpected checkpoints out of the telemetry vocabulary.
pub fn phase_outcome(status string, scheduled bool, generation bool) int
	ensures
		(result == 1) == (status == 'completed' && !scheduled)
		(result == 2) == (status == 'aborted' && !scheduled)
		(result == 3) == (status == 'failed' && !scheduled)
		(result == 4) == (status == 'pending' && !scheduled)
		(result == 5) == (status == 'pending' && scheduled && generation)
		result >= 0 && result <= 5
{
	if scheduled {
		if status == 'pending' && generation { return phase_sleeping }
		return phase_invalid
	}
	if status == 'completed' { return phase_done }
	if status == 'aborted' { return phase_aborted }
	if status == 'failed' { return phase_faulted }
	if status == 'pending' { return phase_next }
	return phase_invalid
}
