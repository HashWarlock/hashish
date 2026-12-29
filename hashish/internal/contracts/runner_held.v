module contracts

// A route can have a running process without a usable link. Held
// references survive a replacement, but only bind to a ready worker.
// 0 released, 1 loading, 2 live, 3 suspended, 4 failed.
pub fn runner_binding(holds int, suspended bool, failed bool, running bool, detached bool) int
	ensures
		result >= 0 && result <= 4
		(result == 0) == (holds < 1 || holds > 256)
		(result == 3) == (holds >= 1 && holds <= 256 && suspended)
		(result == 4) == (holds >= 1 && holds <= 256 && !suspended && failed)
		(result == 2) == (holds >= 1 && holds <= 256 && !suspended && !failed && running && !detached)
		(result == 1) == (holds >= 1 && holds <= 256 && !suspended && !failed && (!running || detached))
{
	if holds < 1 || holds > 256 { return 0 }
	if suspended { return 3 }
	if failed { return 4 }
	if !running || detached { return 1 }
	return 2
}

// Only a live binding may identify the currently authorized generation.
// A generation number is never proof of admission.
pub fn runner_bound(binding int, generation u64, requested u64, admitted bool, closing bool) bool
	ensures
		result == (binding == 2 && generation > 0 && requested == generation && admitted && !closing)
{
	if !admitted || closing || requested == 0 { return false }
	return binding == 2 && generation == requested
}

// A worker retry cannot be triggered by an unreadable settings file,
// a partly rejected apply or a change that still requires a restart.
pub fn runner_apply(current bool, compared bool, rejected int, policy int, base_changed bool) bool
	ensures
		result == (current && compared && rejected == 0 && policy == 0 && !base_changed)
{
	if !current || !compared || rejected != 0 { return false }
	return policy == 0 && !base_changed
}
