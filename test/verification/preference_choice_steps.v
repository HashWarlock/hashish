module contracts

fn preference_late_failure(last i64, same bool) bool
	ensures
		result
{
	first := preference_pick(true,true,true,0,last)
	if first == 0 { return true }
	second := preference_pick(true,true,true,1,first)
	if second == 0 { return true }
	return preference_answer(true,true,second,second) == 2 && preference_answer(same,true,first,second) != 2
}

fn preference_return_to_displayed(pending bool, same bool) bool
	ensures
		result == (pending && !same)
{
	count := if pending { 1 } else { 0 }
	change := preference_change(count,true,same)
	return preference_pick(true,true,change,count,1) == 2
}

fn preference_never_resolve_twice(waiting bool, ticket i64, last i64) bool
	ensures
		result
{
	answer := preference_answer(true,waiting,ticket,last)
	return answer == 0 || preference_answer(true,false,ticket,last) == 0
}
