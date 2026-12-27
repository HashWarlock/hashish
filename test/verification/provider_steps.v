module contracts

pub fn provider_order_step(sequence int, authorized bool, final_allowed bool, regular bool) bool
	ensures
		result == (sequence == 1 && authorized && final_allowed && regular)
{
	start := provider_phase(0,1,authorized,0,0)
	next := provider_phase(start,2,authorized,1,sequence)
	finish := provider_phase(next,3,final_allowed,2,2)
	return provider_answer(finish,true,final_allowed,regular)
}

pub fn provider_terminal_step(phase int, event int, sequence int) bool
	ensures
		(phase == 2 || phase == 3 || phase == -1) == false || !result
{
	return provider_phase(phase,event,true,1,sequence) != -1
}

pub fn provider_redacted_step(index int, end bool) bool
	ensures
		result == (index == 0 && end)
{
	return provider_boundary(index,1,false,end,true,false,true)
}

pub fn provider_interrupted_step(active bool, allowed bool, ordinary bool) bool
	ensures
		!result
{
	start := provider_phase(0,1,active,0,0)
	failure := provider_phase(start,4,allowed,1,1)
	return provider_answer(failure,true,allowed,ordinary)
}
