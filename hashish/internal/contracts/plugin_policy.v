module contracts

// The device layer is closed. A deny cannot override a required plugin,
// the base or the backup lock. Discovery checks transitive requirements.
pub fn policy_deny(valid bool, required bool, base bool, always bool) bool
	ensures
		result == (valid && !required && !base && !always)
{
	if !valid || required { return false }
	return !base && !always
}

// A user file can request a switch, never grant or deny a capability.
// 0 accepted, 1 invalid name, 2 both lists, 3 unknown, 4 stronger lock.
pub fn policy_entry(valid bool, both bool, known bool, locked bool) int
	ensures
		result >= 0 && result <= 4
		(result == 0) == (valid && !both && known && !locked)
		(result == 1) == !valid
		(result == 2) == (valid && both)
		(result == 3) == (valid && !both && !known)
		(result == 4) == (valid && !both && known && locked)
{
	if !valid { return 1 }
	if both { return 2 }
	if !known { return 3 }
	if locked { return 4 }
	return 0
}

// An app write must preserve every forced switch, including companions.
// A saved preference can outlive a temporary file or device lock.
pub fn policy_write(locked bool, compatible bool, consistent bool) bool
	ensures
		result == (!locked && compatible && consistent)
{
	if locked || !compatible { return false }
	return consistent
}

pub fn policy_access(granted bool, selected bool, context bool, search bool) bool
	ensures
		result == (granted && selected && (!context || search))
{
	if context && !search { return false }
	return granted && selected
}

// Compare against the startup policy, never the previous candidate.
// 0 unchanged, 1 changed for the next start, 2 invalid.
pub fn policy_pending(valid bool, required_changed bool, deny_changed bool) int
	ensures
		(result == 0) == (valid && !required_changed && !deny_changed)
		(result == 1) == (valid && (required_changed || deny_changed))
		(result == 2) == !valid
{
	if !valid { return 2 }
	if required_changed || deny_changed { return 1 }
	return 0
}

// A base comparison needs affirmative evidence for every loaded byte.
// A missing or unreadable executable counts as changed.
pub fn apply_base(recorded bool, readable bool, matches bool) bool
	ensures
		result == (!recorded || !readable || !matches)
{
	if !recorded || !readable { return true }
	return !matches
}

// Only the freshly probed instance, while the controller still owns the
// transaction, may process one request for its authorized portfolio.
pub fn apply_admit(state int, bound bool, current bool, serialized bool, fresh bool) bool
	ensures
		result == (state == 1 && bound && current && serialized && fresh)
{
	if state != 1 || !bound || !current { return false }
	return serialized && fresh
}

// Hold the entire previous selection on a failed read or lost authority.
// The administrator layer stays at its startup value even on success.
pub fn apply_swap(authorized bool, valid bool, changed bool) bool
	ensures
		result == (authorized && valid && changed)
{
	if !authorized || !valid { return false }
	return changed
}

// Only fixed, bounded fields cross the local control channel.
pub fn apply_reply(policy int, required_changed bool, deny_changed bool, compared bool, reloaded bool, rejected int) bool
	ensures
		result == (policy >= 0 && policy <= 2 && ((policy == 1) == (required_changed || deny_changed))
			&& (compared || !reloaded) && rejected >= 0 && rejected <= 512)
{
	if policy < 0 || policy > 2 || rejected < 0 || rejected > 512 { return false }
	if (policy == 1) != (required_changed || deny_changed) { return false }
	return compared || !reloaded
}
