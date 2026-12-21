module contracts

pub const lifecycle_invalid = 0
pub const lifecycle_open = 1
pub const lifecycle_decided = 2
pub const lifecycle_closed = 3
pub const lifecycle_observation = 4

// Last is the most recent non-message action. The empty string means a new ID.
// Each postcondition specifies both the only legal predecessors and the result.
pub fn lifecycle_next(last string, action string) int
	ensures
		result >= 0 && result <= 4
		(result == 1) == ((last == '' && action == 'case.open')
			|| (last == 'case.open' && action == 'case.message'))
		(result == 2) == ((last == 'case.open' && action == 'case.decide')
			|| (last == 'case.decide' && action == 'case.message'))
		(result == 3) == (last == 'case.decide' && action == 'case.close')
		(result == 4) == (last == '' && action == 'memory.record')
{
	mut next := lifecycle_invalid
	if last == '' {
		if action == 'case.open' {
			next = lifecycle_open
		} else if action == 'memory.record' {
			next = lifecycle_observation
		}
	} else if last == 'case.open' {
		if action == 'case.message' {
			next = lifecycle_open
		} else if action == 'case.decide' {
			next = lifecycle_decided
		}
	} else if last == 'case.decide' {
		if action == 'case.message' {
			next = lifecycle_decided
		} else if action == 'case.close' {
			next = lifecycle_closed
		}
	}
	return next
}
