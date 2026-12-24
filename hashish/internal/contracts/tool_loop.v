module contracts

// The provider sets a ceiling. Each prompt can request a smaller budget.
pub fn read_budget(approved int, requested int) bool
	ensures
		result == (approved >= 1 && approved <= 4 && requested >= 1 && requested <= approved)
{
	return approved >= 1 && approved <= 4 && requested >= 1 && requested <= approved
}

// A pending read must commit its result before the next intent can start.
pub fn read_slot(limit int, completed int, pending bool) bool
	ensures
		result == (limit >= 1 && limit <= 4 && completed >= 0 && completed < limit && !pending)
		!result || (completed >= 0 && completed <= 3)
{
	return !pending && limit >= 1 && limit <= 4 && completed >= 0 && completed < limit
}
