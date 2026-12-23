module contracts

// The result indexes required, denied, always, file, app and default, in order.
// A conflict between file lists passes the decision to the application.
// Discovery rejects conflicting mandatory and denied policies first.
pub fn plugin_source(required bool, denied bool, always bool, file_on bool, file_off bool, app bool) int
	ensures
		(result == 0) == required
		(result == 1) == (!required && denied)
		(result == 2) == (!required && !denied && always)
		(result == 3) == (!required && !denied && !always && file_on != file_off)
		(result == 4) == (!required && !denied && !always && file_on == file_off && app)
		(result == 5) == (!required && !denied && !always && file_on == file_off && !app)
{
	if required { return 0 }
	if denied { return 1 }
	if always { return 2 }
	if file_on != file_off { return 3 }
	if app { return 4 }
	return 5
}
