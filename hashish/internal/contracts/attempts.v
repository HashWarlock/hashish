module contracts

// The provider label comes from the reviewed task. Only the model and the
// two observed counts may cross the worker boundary, including explicit zero.
pub fn failure_counts(fields int, valid_model bool, exact bool, input i64, output i64) bool
	ensures
		result == (fields == 3 && valid_model && exact && input >= 0 && input <= 10000000
			&& output >= 0 && output <= 10000000)
{
	if fields != 3 || !valid_model || !exact { return false }
	return input >= 0 && input <= 10000000 && output >= 0 && output <= 10000000
}

// A receipt cannot change a selected model, a previously accepted prefix,
// or the model that proposed a tool call on the same turn.
pub fn attempt_matches(selected bool, same_selection bool, preview bool, same_preview bool,
	tool bool, same_tool bool) bool
	ensures
		result == ((!selected || same_selection) && (!preview || same_preview) && (!tool || same_tool))
{
	if selected && !same_selection { return false }
	if preview && !same_preview { return false }
	return !tool || same_tool
}

// -1 rejects a contradictory settlement. A missing report charges nothing.
// A worker lease can publish a response (1) or a failed attempt (2), never both.
pub fn attempt_meter(accepted bool, failure bool, reported bool) int
	ensures
		result >= -1 && result <= 2
		(result == -1) == ((accepted && failure) || (reported && !failure))
		(result == 0) == (!accepted && !reported)
		(result == 1) == (accepted && !failure && !reported)
		(result == 2) == (!accepted && failure && reported)
{
	if (accepted && failure) || (reported && !failure) { return -1 }
	if accepted { return 1 }
	if reported { return 2 }
	return 0
}
