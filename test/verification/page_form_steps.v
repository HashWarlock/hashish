module contracts

fn page_form_case_can_save() bool
	ensures
		result
{
	grant := page_form_offer(true, true, true, 8)
	valid := page_form_inputs(3, 3, true)
	before := page_form_action(0, 0, 8, 8, true, grant)
	after := page_form_action(0, 0, 8, 8, true, grant)
	return page_form_commit(0, 0, before, after, valid) == 1
}

fn page_form_case_replay() bool
	ensures
		result
{
	first := page_form_commit(4, 4, true, true, true)
	return first == 5 && page_form_commit(4, first, true, true, true) == -1
}

fn page_form_case_reissued() bool
	ensures
		result
{
	after := page_form_action(7, 7, 8, 9, true, true)
	return page_form_commit(0, 0, true, after, true) == -1
}

fn page_form_case_stale_release() bool
	ensures
		result
{
	return !page_form_action(0, 2, 8, 8, true, true)
}

fn page_form_case_lost_write() bool
	ensures
		result
{
	live := page_form_offer(false, true, true, 8)
	return page_form_commit(1, 1, true, live, true) == -1
}

fn page_form_case_surplus_fields() bool
	ensures
		result
{
	return page_form_commit(3, 3, true, true, page_form_inputs(3, 4, true)) == -1
}

fn page_form_case_invalid_value() bool
	ensures
		result
{
	return !page_form_inputs(1, 1, false) && !page_form_inputs(9, 9, true)
}

fn page_form_case_fallback_and_disabled() bool
	ensures
		result
{
	return !page_form_offer(true, false, true, 7) && !page_form_offer(true, true, false, 7)
}

fn page_form_case_forged() bool
	ensures
		result
{
	return !page_form_action(1, 1, 4, 4, false, true) && !page_form_action(1, 1, 0, 0, true, true)
}

fn page_form_case_exhausted() bool
	ensures
		result
{
	return page_form_commit(9007199254740991, 9007199254740991, true, true, true) == -1
}
