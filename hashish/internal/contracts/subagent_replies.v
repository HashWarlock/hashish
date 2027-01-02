module contracts

// Only a spawn whose caller waits for the outcome may install a
// conversation-local reply tool. It must fit beside the code tool.
pub fn sub_reply_admit(spawned bool, wait bool, once bool, object bool, direct int) bool
	ensures
		result == (spawned && (wait || once) && object && direct >= 0 && direct <= 30)
		!result || (spawned && object && direct + 2 <= 32)
{
	if !spawned || !object || (!wait && !once) { return false }
	return direct >= 0 && direct <= 30
}

// The first successful call wins in model order. A neighboring tool
// cannot supply or overwrite the structured return value.
pub fn sub_reply_take(reply bool, valid bool, taken bool) bool
	ensures
		result == (reply && valid && !taken)
		!result || !taken
{
	return reply && valid && !taken
}

// Waiting spawn outcomes: 0 ordinary settlement, 1 admit one reminder,
// 2 return the bounded missing-reply error, 3 deliver the checked value.
pub fn sub_reply_outcome(required bool, answered bool, asked bool, valid bool) int
	ensures
		result >= 0 && result <= 3
		(result == 0) == (!required || !answered)
		(result == 1) == (required && answered && !asked && !valid)
		(result == 2) == (required && answered && asked && !valid)
		(result == 3) == (required && answered && valid)
		!asked || result != 1
{
	if !required || !answered { return 0 }
	if valid { return 3 }
	if asked { return 2 }
	return 1
}
