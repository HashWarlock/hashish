module main

// The host snapshots the current room and permissions for every probe.
pub fn follow_probe(enabled bool, visible bool, blocked bool, authorized bool, in_flight bool) bool
// verify 	ensures
// verify 		result == (enabled && visible && !blocked && authorized && !in_flight)
{
	return enabled && visible && !blocked && authorized && !in_flight
}

// Only the immediate successor can trigger a refresh. The caller checks
// the room and cursor before passing a reply. Zero denotes an empty page.
pub fn follow_reply(valid bool, since int, count int, revision int) int
// verify 	ensures
// verify 		result >= -1 && result <= 1
// verify 		(result == 0) == (valid && since >= 1 && count == 0 && revision == 0)
// verify 		(result == 1) == (valid && since >= 1 && count == 1 && revision > 1 && revision - 1 == since)
{
	if !valid || since < 1 { return -1 }
	if count == 0 && revision == 0 { return 0 }
	if count == 1 && revision > 1 && revision - 1 == since { return 1 }
	return -1
}

// Only per-menu indices enter the browser module. Zero means "not set"
// and -1 means "present but unavailable", including a blank saved draft.
// An unavailable follow-up is refused. A draft or a saved setting whose
// worker was revoked needs a manual selection even with one worker left.
pub fn provider_choice(count int, saved int, draft int, parent int) int
// verify 	ensures
// verify 		result >= -1 && (result <= count || result == -1)
// verify 		(result == -1) == (count < 0 || saved < -1 || draft < -1 || parent < 0
// verify 			|| saved > count || draft > count || parent > count)
// verify 		result == -1 || parent == 0 || result == parent
// verify 		result == -1 || parent != 0 || draft <= 0 || result == draft
// verify 		result == -1 || parent != 0 || draft != -1 || result == 0
// verify 		result == -1 || parent != 0 || draft != 0 || saved <= 0 || result == saved
// verify 		result == -1 || parent != 0 || draft != 0 || saved != -1 || result == 0
// verify 		result == -1 || parent != 0 || draft != 0 || saved != 0 || ((result == 1) == (count == 1))
// verify 		result == -1 || parent != 0 || draft != 0 || saved != 0 || count == 1 || result == 0
{
	if count < 0 || saved < -1 || draft < -1 || parent < 0
		|| saved > count || draft > count || parent > count { return -1 }
	if parent != 0 { return parent }
	if draft > 0 { return draft }
	if draft < 0 { return 0 }
	if saved > 0 { return saved }
	if saved == 0 && count == 1 { return 1 }
	return 0
}

// 1 lists providers, 2 proposes one, 3 proposes clearing, 4 confirms,
// 5 cancels. A proposal requires an open list. Only an explicit confirm
// may issue a write. A stale scope must be passed as closed (-2).
// Pending -1 is a list with no proposal, 0 clears, 1..count selects.
pub fn provider_command(verb int, number int, count int, pending int) int
// verify 	ensures
// verify 		result >= 0 && result <= 5
// verify 		(result == 1) == (verb == 1 && number == 0)
// verify 		(result == 5) == (verb == 5 && number == 0)
// verify 		(result == 2) == (verb == 2 && number > 0 && number <= count && pending >= -1 && pending <= count)
// verify 		(result == 3) == (verb == 3 && number == 0 && count > 0 && pending >= -1 && pending <= count)
// verify 		(result == 4) == (verb == 4 && number == 0 && count > 0 && pending >= 0 && pending <= count)
{
	if verb == 1 || verb == 5 {
		if number == 0 { return verb }
		return 0
	}
	if count <= 0 || pending < -1 || pending > count { return 0 }
	if verb == 2 && number > 0 && number <= count { return 2 }
	if number != 0 { return 0 }
	if verb == 3 { return 3 }
	if verb == 4 && pending >= 0 { return 4 }
	return 0
}

// A private tool selection starts with a fresh review for this panel.
// 1 lists, 2 searches, 3 clears, 4 confirms a pending edit, 5 cancels.
// Only a search can have an argument. The host checks the query again.
pub fn tool_command(verb int, bytes int, pending int) int
// verify 	ensures
// verify 		result >= 0 && result <= 5
// verify 		(result == 1) == (verb == 1 && bytes == 0)
// verify 		(result == 2) == (verb == 2 && bytes > 0 && bytes <= 500)
// verify 		(result == 3) == (verb == 3 && bytes == 0)
// verify 		(result == 4) == (verb == 4 && bytes == 0 && (pending == 2 || pending == 3))
// verify 		(result == 5) == (verb == 5 && bytes == 0)
{
	if verb == 2 && bytes > 0 && bytes <= 500 { return 2 }
	if bytes != 0 { return 0 }
	if verb == 1 || verb == 3 || verb == 5 { return verb }
	if verb == 4 && (pending == 2 || pending == 3) { return 4 }
	return 0
}

// Roam's /compact starts at character zero. The ninth UTF-16 unit must
// be ECMAScript whitespace or the end sentinel (-1). Neither a NUL nor
// an unpaired surrogate is a separator. Keep command recognition separate
// from validation so an unsafe focus cannot turn into an ordinary send.
// Each word packs two UTF-16 units, high first, for /c, om, pa and ct.
pub fn compact_command(sc int, om int, pa int, ct int, next int) bool
// verify 	ensures
// verify 		result == (sc == 0x002f0063 && om == 0x006f006d && pa == 0x00700061
// verify 			&& ct == 0x00630074 && (next == -1 || (next >= 9 && next <= 13)
// verify 			|| next == 32 || next == 160 || next == 5760 || (next >= 8192 && next <= 8202)
// verify 			|| next == 8232 || next == 8233 || next == 8239 || next == 8287 || next == 12288
// verify 			|| next == 65279))
{
	return sc == 0x002f0063 && om == 0x006f006d && pa == 0x00700061 && ct == 0x00630074 && (next == -1 || (next >= 9 && next <= 13) || next == 32 || next == 160
		|| next == 5760 || (next >= 8192 && next <= 8202) || next == 8232 || next == 8233
		|| next == 8239 || next == 8287 || next == 12288 || next == 65279)
}

// Consume one Unicode scalar of a trimmed focus. Reject malformed UTF-16
// before a browser encoder replaces it. The host rechecks the full text,
// including its credential rules, before building a summary request.
pub fn compact_focus_step(used int, scalar int) int
// verify 	ensures
// verify 		result == -1 || (result > used && result <= 256)
// verify 		(result > 0) == (used >= 0 && used < 256 && scalar >= 32 && scalar != 127
// verify 			&& scalar != 133 && scalar != 8232 && scalar != 8233 && scalar <= 1114111
// verify 			&& (scalar < 55296 || scalar > 57343) && (used < 255 || scalar < 128)
// verify 			&& (used < 254 || scalar < 2048) && (used < 253 || scalar < 65536))
// verify 		result == -1 || (scalar < 128 && result == used + 1)
// verify 			|| (scalar >= 128 && scalar < 2048 && result == used + 2)
// verify 			|| (scalar >= 2048 && scalar < 65536 && result == used + 3)
// verify 			|| (scalar >= 65536 && result == used + 4)
{
	if used < 0 || used >= 256 || scalar < 32 || scalar == 127 || scalar == 133
		|| scalar == 8232 || scalar == 8233 || (scalar >= 55296 && scalar <= 57343)
		|| scalar > 1114111 { return -1 }
	width := if scalar < 128 { 1 } else if scalar < 2048 { 2 } else if scalar < 65536 { 3 } else { 4 }
	if used + width > 256 { return -1 }
	return used + width
}
