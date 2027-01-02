module main

// Keep these guards separate. The V Wasm backend expands compound
// boolean expressions, and the prompt ships under an 8 KiB budget.
// The editor uses UTF-16 offsets. A file chip occupies precisely one unit.
// Returning the caret also bounds both ranges copied by splice.
fn prompt_cut(length int, first int, last int, added int) int
// verify 	ensures
// verify 		result == -1 || (result >= first && result <= 4096)
// verify 		(result != -1) == (length >= 0 && length <= 4096 && first >= 0 && first <= last
// verify 			&& last <= length && added >= 0 && added <= 4096 && first + added + (length - last) <= 4096)
// verify 		result == -1 || (result == first + added && result + (length - last) <= 4096)
{
	if length < 0 || length > 4096 || first < 0 || first > last || last > length
		|| added < 0 || added > 4096 { return -1 }
	if first + added + (length - last) > 4096 { return -1 }
	return first + added
}

// A retained unit comes from the prefix or suffix, never the removed
// interval. Negative results select inserted text (-1) or reject (-2).
fn prompt_origin(at int, first int, last int, caret int, length int) int
// verify 	ensures
// verify 		result >= -2 && result < 4096
// verify 		result < 0 || (result < length && (result < first || result >= last))
// verify 		result == -2 || ((result == -1) == (at >= first && at < caret))
// verify 		result == -2 || at >= first || result == at
// verify 		result == -2 || at < caret || result == last + (at - caret)
// verify 		(result != -2) == (at >= 0 && at < 4096 && first >= 0 && first <= last && last <= length
// verify 			&& length <= 4096 && caret >= first && caret <= 4096 && at < caret + (length - last))
{
	if at < 0 { return -2 }
	if at >= 4096 { return -2 }
	if first < 0 { return -2 }
	if first > last { return -2 }
	if last > length { return -2 }
	if length > 4096 { return -2 }
	if caret < first { return -2 }
	if caret > 4096 { return -2 }
	if at >= caret + (length - last) { return -2 }
	if at < first { return at }
	if at < caret { return -1 }
	return last + (at - caret)
}

// IME and the open picker own their keys. Alt+Enter queues only
// when the user has already selected a particular follow-up task.
pub fn prompt_key(enter bool, blocked bool, modified bool, shift bool, repeat bool, touch bool,
	alt bool, follow_up bool) int
// verify 	ensures
// verify 		result >= 0 && result <= 3
// verify 		(result == 0) == (!enter || blocked)
// verify 		(result == 1) == (enter && !blocked && (modified || repeat || (alt && (!follow_up || shift))))
// verify 		(result == 2) == (enter && !blocked && !modified && !repeat && !alt && (shift || touch))
// verify 		(result == 3) == (enter && !blocked && !modified && !repeat && !shift
// verify 			&& ((!alt && !touch) || (alt && follow_up)))
{
	if !enter { return 0 }
	if blocked { return 0 }
	if modified { return 1 }
	if repeat { return 1 }
	if alt {
		if !follow_up { return 1 }
		if shift { return 1 }
		return 3
	}
	if shift { return 2 }
	if touch { return 2 }
	return 3
}

// A collapsed Backspace reverts a single adjacent mention to its
// literal label. An explicit range deletion always removes the range.
pub fn prompt_revert(backspace bool, cursor int, end int, chip_at int) bool
// verify 	ensures
// verify 		result == (backspace && cursor > 0 && cursor <= 4096 && cursor == end
// verify 			&& chip_at == cursor - 1)
// verify 		!result || (chip_at >= 0 && chip_at < cursor)
{
	if !backspace { return false }
	if cursor < 1 { return false }
	if cursor > 4096 { return false }
	if cursor != end { return false }
	return chip_at == cursor - 1
}

pub fn prompt_ready(staged bool, composing bool, waiting bool, count int, reviewed bool) bool
// verify 	ensures
// verify 		result == (!staged && !composing && !waiting && count >= 0 && count <= 4
// verify 			&& (count == 0 || reviewed))
{
	if staged { return false }
	if composing { return false }
	if waiting { return false }
	if count < 0 { return false }
	if count > 4 { return false }
	if count == 0 { return true }
	return reviewed
}

// Session command matches come from the approved key registry, after
// platform and personal overrides. Leave IME, popup and handled events
// alone. 1 suppresses the editor's own shortcut. 2..6 are Send, Queue,
// Send other, Chat mode and Stop. The product board has a separate key.
pub fn prompt_session(composing bool, code int, handled bool, popup bool, touch bool,
	queue bool, send bool, switch_mode bool, other bool, chat bool, editor bool, stop bool,
	running bool, empty bool) int
// verify 	ensures
// verify 		result >= 0 && result <= 6
// verify 		result == 0 || (!composing && code != 229 && !handled && !popup)
// verify 		(result == 3) == (!composing && code != 229 && !handled && !popup && queue)
// verify 		(result == 2) == (!composing && code != 229 && !handled && !popup && !queue && send && !touch)
// verify 		(result == 4) == (!composing && code != 229 && !handled && !popup && !queue && (!send || touch)
// verify 			&& chat && !switch_mode && other)
// verify 		result != 5 || (chat && switch_mode && !queue && (!send || touch))
// verify 		(result == 6) == (!composing && code != 229 && !handled && !popup && !queue && (!send || touch)
// verify 			&& (!chat || (!switch_mode && !other)) && !editor && running && stop && empty)
// verify 		result != 1 || editor
{
	if composing { return 0 }
	if code == 229 { return 0 }
	if handled { return 0 }
	if popup { return 0 }
	if queue { return 3 }
	if send {
		if !touch { return 2 }
	}
	if chat {
		if switch_mode { return 5 }
		if other { return 4 }
	}
	if editor { return 1 }
	if !running { return 0 }
	if !stop { return 0 }
	if empty { return 6 }
	return 0
}

// Mode 0 has no switch, 1 is direct and 2 is people. No in-flight send
// flag participates. A second send can start immediately. Pending means
// the saved destination is unresolved, not that an earlier send is out.
// 1/2 = agent steer/follow-up. 3/4 = people steer/follow-up.
pub fn prompt_delivery(command int, mode int, grant bool, pending bool, content bool, failed bool) int
// verify 	ensures
// verify 		result >= 0 && result <= 4
// verify 		(result > 0) == (grant && !pending && content && !failed && mode >= 0 && mode <= 2
// verify 			&& command >= 2 && command <= 4 && (command != 4 || mode != 0))
// verify 		result <= 2 || (mode == 2 && command != 4) || (mode == 1 && command == 4)
// verify 		result == 0 || ((result == 2 || result == 4) == (command == 3))
// verify 		result == 0 || ((result > 2) == ((mode == 2) != (command == 4)))
{
	if !grant { return 0 }
	if pending { return 0 }
	if !content { return 0 }
	if failed { return 0 }
	if mode < 0 { return 0 }
	if mode > 2 { return 0 }
	if command < 2 { return 0 }
	if command > 4 { return 0 }
	if command == 4 {
		if mode == 0 { return 0 }
	}
	if command == 3 {
		if mode == 2 { return 4 }
		return 2
	}
	if (mode == 2) != (command == 4) { return 3 }
	return 1
}

// A new callback alone never redraws a notice. The host always retains
// the latest callback, including when the displayed words are unchanged.
pub fn prompt_notice(mounted bool, header_same bool, words_same bool) bool
// verify 	ensures
// verify 		result == (!mounted || !header_same || !words_same)
{
	if !mounted { return true }
	if !header_same { return true }
	return !words_same
}
