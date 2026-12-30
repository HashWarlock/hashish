module contracts

// Pi app-order.ts, view-order.ts and app-cannot-show.tsx (MIT,
// docs/vroom/PI-LICENSE). Inputs are facts from the current registry.
// 0 none, 1 loading, 2 explicit app, 3 inherited app.
pub fn page_app_pick(loading bool, view bool, asked bool, inherited bool) int
	ensures
		result >= 0 && result <= 3
		(result == 1) == loading
		(result == 2) == (!loading && !view && asked)
		(result == 3) == (!loading && !view && !asked && inherited)
		(result == 0) == (!loading && (view || (!asked && !inherited)))
{
	if loading { return 1 }
	if view { return 0 }
	if asked { return 2 }
	if inherited { return 3 }
	return 0
}

// Scan leaf to root. Unregistered and view choices do not break the run.
// 0 skip, 1 extend the root, 2 stop at a different registered app.
pub fn page_app_ancestor(registered bool, found bool, same bool) int
	ensures
		result >= 0 && result <= 2
		(result == 0) == !registered
		(result == 1) == (registered && (!found || same))
		(result == 2) == (registered && found && !same)
{
	if !registered { return 0 }
	if found && !same { return 2 }
	return 1
}

// Home can select the explicit app while the install default loads.
// 3 install default, 4 first installed entry.
pub fn page_app_home(loading bool, asked bool, pending bool, preferred bool, first bool) int
	ensures
		result >= 0 && result <= 4
		(result == 1) == (loading || (!asked && pending))
		(result == 2) == (!loading && asked)
		(result == 3) == (!loading && !asked && !pending && preferred)
		(result == 4) == (!loading && !asked && !pending && !preferred && first)
		(result == 0) == (!loading && !asked && !pending && !preferred && !first)
{
	if loading { return 1 }
	if asked { return 2 }
	if pending { return 1 }
	if preferred { return 3 }
	if first { return 4 }
	return 0
}

// Only a workspace may hand over to a different app on an ordinary link.
pub fn page_app_handover(workspace bool, offered bool) bool
	ensures
		result == (workspace && offered)
{
	return workspace && offered
}

// Route pieces survive only an explicit registered app, a requested view,
// or an ordinary link. Settings reads its own registered piece.
pub fn page_app_piece(settings bool, explicit bool, registered bool) bool
	ensures
		result == (!settings && (!explicit || registered))
{
	return !settings && (!explicit || registered)
}

pub fn page_view_offer(matches bool, tab bool, nests bool, seen bool) bool
	ensures
		result == (matches && (!tab || nests) && !seen)
{
	return matches && (!tab || nests) && !seen
}

// Choose between already filtered indices. -1 is Settings and -2 none.
pub fn page_view_index(count int, asked int, preferred int, settings bool) int
	ensures
		result >= -2
		result < 0 || result < count
		(result < 0) == (count <= 0)
		(result == -1) == (count <= 0 && settings)
		(result == -2) == (count <= 0 && !settings)
		asked < 0 || asked >= count || result == asked
		(asked >= 0 && asked < count) || preferred < 0 || preferred >= count || result == preferred
		count <= 0 || (asked >= 0 && asked < count) || (preferred >= 0 && preferred < count) || result == 0
{
	if count <= 0 {
		if settings { return -1 }
		return -2
	}
	if asked >= 0 && asked < count { return asked }
	if preferred >= 0 && preferred < count { return preferred }
	return 0
}

// Unavailable screen. 0 no action, 1 disabled, 2 replace with an explicit
// view, 3 replace with Settings. Never reselect the failed app by default.
pub fn page_default_action(ready bool, loading bool, view bool, settings bool, supports bool) int
	ensures
		result >= 0 && result <= 3
		(result == 1) == (ready && loading)
		(result == 2) == (ready && !loading && view)
		(result == 3) == (ready && !loading && !view && settings && supports)
		ready || result == 0
{
	if !ready { return 0 }
	if loading { return 1 }
	if view { return 2 }
	if settings && supports { return 3 }
	return 0
}

pub fn page_app_tile(ready bool, listed bool, drawing bool) bool
	ensures
		result == (ready && listed && !drawing)
{
	return ready && listed && !drawing
}

// No prior product grant, history entry or component alone can authorize
// the next draw. 0 retire, 1 show the fallback, 2 show the current app.
pub fn page_app_display(person bool, product bool, read bool, present bool) int
	ensures
		result >= 0 && result <= 2
		(result == 0) == (!person || !product || !read)
		(result == 1) == (person && product && read && !present)
		(result == 2) == (person && product && read && present)
{
	if !person || !product || !read { return 0 }
	if present { return 2 }
	return 1
}

// Pi chrome/app-tiles.tsx counts alternatives after filtering the drawing
// app, before applying the current query. Never hide a running search.
pub fn page_app_search(alternatives int) bool
	ensures
		result == (alternatives > 6)
{
	return alternatives > 6
}
