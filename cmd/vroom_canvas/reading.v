module main

// Vroom uses the committed answer revision where Pi uses answeredAt.
// scripts/verify.sh enables only the marked contracts on these Wasm bodies.
// Scope one cursor to one authorized product, viewer, room and reset.
pub fn watch_answer(revision int, reset int, answer int, read int) bool
// verify 	ensures
// verify 		result == (reset >= 0 && read >= 0 && answer > reset && answer > read && answer <= revision)
{
	return reset >= 0 && read >= 0 && answer > reset && answer > read && answer <= revision
}

// Polls can preserve a locally confirmed read only for that exact answer.
// 0 idle, 1 unread, 2 working, 3 failed. A read never clears active work.
pub fn merge_answer(answer int, read int, state int, latest int, seen int, status int, poll bool) int
// verify 	ensures
// verify 		result >= -1 && result <= 3
// verify 		(result != -1) == (answer > 0 && read >= 0 && state >= 0 && state <= 3 && latest == answer
// verify 			&& seen > read && seen <= latest && status >= 0 && status <= 3 && (!poll || seen == answer))
// verify 		result == -1 || state < 2 || result == state
// verify 		result == -1 || state >= 2 || !poll || result == 0
// verify 		result == -1 || state >= 2 || poll || result == status
{
	if answer < 1 || read < 0 || state < 0 || state > 3 || latest != answer
		|| seen <= read || seen > latest || status < 0 || status > 3 {
		return -1
	}
	if poll && seen != answer { return -1 }
	if state >= 2 { return state }
	if poll { return 0 }
	return status
}
