module contracts

// Pi route.ts and page-view.ts (MIT, docs/vroom/PI-LICENSE).
// Count query fields by presence, even if an invalid value names no app.
pub fn page_route_choices(arrival bool, app bool, view bool, origin bool, settings bool, piece bool) bool
	ensures
		result == (!(app && view) && (!arrival || (!(origin && piece)
			&& !((origin || settings) && (app || view)))))
{
	if app && view { return false }
	if !arrival { return true }
	if origin && piece { return false }
	return !(origin || settings) || !(app || view)
}

pub fn page_route_settings(settings bool, workspace bool, thing bool) bool
	ensures
		result == (!settings || workspace || thing)
{
	return !settings || workspace || thing
}

// 0 unavailable, 1 wait, 2 show, 3 follow a previously shown target,
// 4 look up its closest readable ancestor. No cold path can be followed.
pub fn page_route_location(ready bool, pending bool, denied bool, real bool, shown bool, apps_pending bool) int
	ensures
		result >= 0 && result <= 4
		(result == 2) == (ready && real)
		(result == 3) == (ready && !real && shown && !apps_pending)
		(result == 4) == (!ready && !pending && denied && shown)
		(result == 1) == ((!ready && pending) || (ready && !real && shown && apps_pending))
		ready || result != 2
		shown || (result != 3 && result != 4)
{
	if !ready {
		if pending { return 1 }
		if denied && shown { return 4 }
		return 0
	}
	if real { return 2 }
	if !shown { return 0 }
	if apps_pending { return 1 }
	return 3
}

// Retain the previous display only during a transition, or where its
// own app must render the newly unreadable target in place. The latter
// retains only the shell and never grants access to a target.
pub fn page_route_keep(pending bool, denied bool, app bool, same bool, loading bool, live bool) bool
	ensures
		result == ((pending || (denied && app && same)) && (!app || loading || live))
		!app || loading || live || !result
{
	if !pending && !(denied && app && same) { return false }
	return !app || loading || live
}

// A nested tab cannot silently swap a requested view for a different
// one. 0 unavailable, 1 draw, 2 generic Settings, 3 no view.
pub fn page_tab_draw(view bool, settings bool, empty bool, asked bool, matches bool, supported bool) int
	ensures
		result >= 0 && result <= 3
		(result == 1) == (view && (!asked || matches))
		(result == 2) == (!view && settings && supported && !asked)
		(result == 3) == (!view && !settings && empty)
		!asked || result != 2
{
	if view { return if !asked || matches { 1 } else { 0 } }
	if settings { return if supported && !asked { 2 } else { 0 } }
	if empty { return 3 }
	return 0
}

// An obsolete page must not replace the current address. A deliberate
// navigation can still start from a held, authorized page.
pub fn page_step_authorized(valid bool, current bool, push bool) bool
	ensures
		result == (valid && (current || push))
{
	return valid && (current || push)
}

// A stale render or result may not survive a read grant change.
pub fn page_host_deliver(active bool, same bool, member bool, before i64, after i64) bool
	ensures
		result == (active && same && member && before > 0 && before == after)
{
	return active && same && member && before > 0 && before == after
}

// An embedded thing is visible only at a currently readable placement.
// No implicit fallback from a requested Settings or Status part.
pub fn page_part_action(visible bool, admitted bool, standard bool, present bool, offered bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (visible && admitted && standard && present)
		(result == 2) == (visible && admitted && !standard && offered)
		(visible && admitted) || result == 0
{
	if !visible || !admitted { return 0 }
	if standard { return if present { 1 } else { 0 } }
	if offered { return 2 }
	return 0
}

// A malformed piece seen only during a transition is corrected once
// when it becomes current. An explicit change supersedes the old one.
pub fn page_correction_due(malformed bool, same bool, current bool, corrected bool) bool
	ensures
		result == (malformed && current && (!same || !corrected))
{
	return malformed && current && (!same || !corrected)
}
