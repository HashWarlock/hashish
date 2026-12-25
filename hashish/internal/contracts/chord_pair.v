module contracts

// The caller checks that the two request IDs differ. Each prior revision
// comes from that ID's scoped receipt, with zero denoting an unused ID.
pub fn chord_pair(expected int, head int, first int, second int, same_first bool, same_second bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (expected >= 0 && expected <= 2147483645 && head == expected
			&& first == 0 && second == 0)
		(result == 2) == (expected >= 0 && expected <= 2147483645 && same_first && same_second
			&& first == expected + 1 && second == expected + 2 && head >= second)
		result == 0 || (expected >= 0 && expected + 2 <= 2147483647)
		(first == 0) == (second == 0) || result == 0
{
	if expected < 0 || expected > 2147483645 { return 0 }
	if first == 0 && second == 0 && head == expected { return 1 }
	if same_first && same_second && first == expected + 1 && second == expected + 2
		&& head >= second { return 2 }
	return 0
}
