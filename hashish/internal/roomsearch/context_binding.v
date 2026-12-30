module roomsearch

import hashish.internal.durable

// The offer, index and Durable source must refer to one worker. A
// matching numeric conversation ID alone is insufficient across sessions.
pub fn (w HistoryWorker) bound_to(source durable.ConversationSession, product string, principal string,
	session string, room i64) bool {
	mut state := w.server.state
	state.enter() or { return false }
	defer { state.leave() }
	binding := state.binding(w.token) or { return false }
	return state.index.product == product && binding.key.session == session
		&& binding.identity.principal == principal && binding.key.room == room
		&& binding.feed.bound_history(source, room)
}
