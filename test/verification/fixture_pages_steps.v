module contracts

fn fixture_reply_after_page_stop(active bool, explicit bool, lookup bool, signed_in bool, same bool, stopped bool) bool
	ensures
		result == (active && explicit != lookup && signed_in && same && !stopped)
{
	ready := fixture_page_identity(active,explicit,lookup) > 0
	sent := fixture_page_access(ready,signed_in,true,true,true)
	return fixture_page_access(!stopped,sent,same,true,signed_in)
}

fn fixture_apply_wait_is_not_failure(full bool, page_error bool) bool
	ensures
		result == (!full && !page_error)
{
	total := if full { 1024 } else { 0 }
	action := fixture_report(true,true,true,'apply_waiting',total)
	return fixture_report_clean(if action == 1 { 1 } else { 0 },
		if page_error { 1 } else { 0 }, if action == 4 { 1 } else { 0 })
}

fn fixture_new_server_has_no_old_diagnostics(old bool, kind string) bool
	ensures
		!old || !result
{
	return fixture_report(true,!old,true,kind,0) > 0
}
