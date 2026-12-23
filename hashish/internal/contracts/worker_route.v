module contracts

// One local session may hold an address multiple times. Invalid changes
// return -1 and must leave the address untouched.
pub fn worker_holds(current int, change int) int
	ensures
		result >= -1 && result <= 256
		(result >= 0) == (current >= 0 && current <= 256 && change >= -1 && change <= 1 &&
			(current != 0 || change != -1) && (current != 256 || change != 1))
		result < 0 || result == current + change
{
	if current < 0 || current > 256 || change < -1 || change > 1 { return -1 }
	if (current == 0 && change < 0) || (current == 256 && change > 0) { return -1 }
	return current + change
}

// An address with a held or running worker reserves one of eight places.
// Repeated holds on the same address never need another slot.
pub fn worker_capacity(active int, known int, existing bool, reserved bool) bool
	ensures
		result == (active >= 0 && active <= 8 && known >= active && known <= 64
			&& (existing || known < 64) && (!reserved || (existing && active > 0))
			&& (reserved || active < 8))
{
	if active < 0 || active > 8 || known < active || known > 64 { return false }
	if !existing && known == 64 { return false }
	if reserved { return existing && active > 0 }
	return active < 8
}

pub fn worker_launch(authorized bool, suspended bool, empty bool, holds int, closing bool) bool
	ensures
		result == (authorized && !suspended && empty && holds > 0 && holds <= 256 && !closing)
{
	if closing || suspended || !authorized || !empty { return false }
	return holds >= 1 && holds <= 256
}
