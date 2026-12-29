module contracts

pub fn pi_input(mode int, classifier bool, allowed bool, ended bool, next int, sequence int) bool
	ensures
		result == (allowed && !ended && next == sequence && next >= 0 && next < 4096
			&& ((mode == 1 && !classifier) || (mode == 2 && classifier && next == 0)))
		!result || (allowed && next == sequence && next + 1 <= 4096)
		!result || (!ended && (mode == 1 || mode == 2))
{
	return allowed && !ended && next == sequence && next >= 0 && next < 4096
		&& ((mode == 1 && !classifier) || (mode == 2 && classifier && next == 0))
}

pub fn pi_identity(provider bool, api bool, model bool, assistant bool, classifier bool) bool
	ensures
		result == (provider && api && model && (assistant != classifier))
		!result || (provider && api && model)
{
	return provider && api && model && (assistant != classifier)
}

// 0 refuse, 1 keep the preview private, 2 record a successful result,
// 3 record a failure without any provider error content.
pub fn pi_settle(bound bool, current bool, sealed bool, terminal bool, failed bool, usage bool) int
	ensures
		result >= 0 && result <= 3
		(result == 1) == (bound && current && !sealed && !terminal && !failed)
		(result == 2) == (bound && current && !sealed && terminal && usage && !failed)
		(result == 3) == (bound && current && !sealed && terminal && usage && failed)
		result == 0 || (current && !sealed && bound)
{
	if !bound || !current || sealed { return 0 }
	if !terminal {
		if failed { return 0 }
		return 1
	}
	if !usage { return 0 }
	if failed { return 3 }
	return 2
}

pub fn pi_export(current bool, stage int, private_data bool, authorized bool) bool
	ensures
		result == (current && authorized && (stage == 2 || (stage == 3 && !private_data)))
		!result || (current && authorized)
		stage != 3 || !private_data || !result
{
	return current && authorized && (stage == 2 || (stage == 3 && !private_data))
}
