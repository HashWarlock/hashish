module routing

pub const standard = 0
pub const expedite = 1

// Only urgent tickets go to the expedited queue. Every other ticket follows
// the standard route. The worker adapts the wire format outside this module.
pub fn select_queue(urgent bool) int
	ensures
		(result == 1) == urgent
		(result == 0) == !urgent
{
	if urgent {
		return expedite
	}
	return standard
}
