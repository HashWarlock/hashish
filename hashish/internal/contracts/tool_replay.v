module contracts

// Match model-issued calls exactly. A skill added to the agent after
// generation cannot make a call valid if the model was never offered it.
pub fn offered_tool(exact_name bool, was_offered bool) bool
	ensures
		result == (was_offered && exact_name)
{
	return was_offered && exact_name
}

// A committed intent can resume only when both the recorded policy and the
// current registration allow replay. Missing and unknown policies fail closed.
pub fn tool_replay_allowed(saved string, current string, offered bool) bool
	ensures
		result == (offered && saved == 'safe' && current == 'safe')
{
	return offered && saved == 'safe' && current == 'safe'
}

// The model may request one approved native context read. The caller also
// checks explicit opt-in, the original offer and the current grant.
pub fn model_read_allowed(step string, authorized bool, single bool, native bool) bool
	ensures
		result == (authorized && single && native
			&& (step == 'context.query' || step == 'context.get' || step == 'context.build'))
{
	if !authorized || !single || !native { return false }
	return step == 'context.query' || step == 'context.get' || step == 'context.build'
}
