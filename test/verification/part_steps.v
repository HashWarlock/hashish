module contracts

fn transcript_conflicts_keep_first(same_position bool, same_spaces bool) bool
	ensures
		result
{
	first := transcript_conflict(false, false, false, false)
	next := transcript_conflict(false, true, same_position, same_spaces)
	repeated := transcript_conflict(true, true, true, true)
	return first == 0 && repeated == 1 && (next == 0) == (same_position && same_spaces)
}

fn transcript_refused_panel_cannot_return(session bool, composer bool, was_current bool) bool
	ensures
		result
{
	before := transcript_control(session, composer, true, was_current)
	after := transcript_control(session, composer, before, false)
	return !after
}

fn transcript_invalid_piece_replacement(start bool) bool
	ensures
		result
{
	rejected := transcript_side_route(true, false, false, start)
	fresh := transcript_side_route(true, true, start, start)
	return (start && rejected == 1 && fresh == 0) || (!start && rejected == -1 && fresh == -1)
}
