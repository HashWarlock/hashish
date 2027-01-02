module contracts

// A repeated click may lose a verified route. Changing the label alone
// cannot restore it or forward the workspace into a pending file tab.
pub fn file_reopen_step(subject bool, current bool, folder bool, workspace bool) bool
	ensures
		result
{
	first := file_open_mode(subject, true, folder)
	again := file_open_mode(subject, current, folder)
	scoped := file_open_scope(again, workspace)
	return (again == 0 || again == first)
		&& (scoped == (subject && current && folder && workspace))
		&& (again != 1 || !scoped)
}

pub fn file_completion_step(bytes int, separator int, working_names int, depth int,
	below_home bool, typed_home bool) bool
	ensures
		result
{
	cut := file_step_cut(bytes, separator)
	if cut < 0 { return true }
	base := file_label_base(working_names, depth, below_home, typed_home)
	return cut <= bytes && bytes - cut >= 0 && bytes - cut <= 4096
		&& (base != 2 || (typed_home && below_home && depth > 0 && working_names <= 0))
}
