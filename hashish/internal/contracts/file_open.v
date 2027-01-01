module contracts

// 0 refuses navigation, 1 opens a pending file, 2 opens a folder.
// A label may choose the pane only after the subject and address check.
pub fn file_open_mode(subject bool, address bool, folder bool) int
	ensures
		result >= 0 && result <= 2
		(result == 0) == (!subject || !address)
		(result == 1) == (subject && address && !folder)
		(result == 2) == (subject && address && folder)
{
	if !subject || !address { return 0 }
	return if folder { 2 } else { 1 }
}

// Only a folder can add a scope. A caller cannot substitute an empty
// workspace or an out-of-range mode to obtain a location.
pub fn file_open_scope(mode int, workspace bool) bool
	ensures
		result == (mode == 2 && workspace)
		!result || (mode != 0 && mode != 1)
{
	return workspace && mode == 2
}

// Return the byte boundary immediately after the last separator. The
// scanner uses -1 for a plain name. -1 here means reject without slicing.
pub fn file_step_cut(bytes int, separator int) int
	ensures
		result >= -1 && result <= 4096
		(result == -1) == (bytes < 0 || bytes > 4096 || separator < -1 || separator >= bytes)
		result == -1 || (result >= 0 && result <= bytes)
		result == -1 || result - 1 == separator
{
	if bytes < 0 || bytes > 4096 || separator < -1 || separator >= bytes { return -1 }
	return separator + 1
}

// 0 prints the full path, 1 is relative to the working folder, 2 is
// relative to home. A machine root can never abbreviate as home.
pub fn file_label_base(working_names int, home_depth int, below_home bool, show_home bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (working_names > 0)
		(result == 2) == (working_names <= 0 && home_depth > 0 && below_home && show_home)
		home_depth > 0 || result != 2
{
	if working_names > 0 { return 1 }
	if below_home && show_home && home_depth > 0 { return 2 }
	return 0
}
