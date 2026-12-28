module contracts

pub fn model_revocation_step(saved bool, offered bool, nearest bool) bool
	ensures
		result == true
{
	found := model_candidate(false, 1, true, true, offered)
	return model_initial(true, saved, found, true, found, nearest) == 4
}

pub fn model_key_step(resolved bool, match_id bool, offered bool) bool
	ensures
		result == (resolved && match_id && offered)
{
	valid := model_setting_valid(200, 128, true, resolved)
	found := model_candidate(offered, 32, true, valid, match_id)
	return model_initial(true, false, false, true, found, true) == 2
}

pub fn model_fallback_step(count int, visible bool) bool
	ensures
		result == (visible && count >= 1 && count <= 32)
{
	found := model_candidate(visible, count, false, false, false)
	return model_initial(true, false, false, false, false, found) == 3
}

pub fn model_cache_hidden_step(known bool, seconds i64) bool
	ensures
		result
{
	visible := model_cache_visible(true, true, known, false)
	return model_cache_delay(model_cache_ttl(visible, true, seconds) > 0, seconds) == 0
}

pub fn model_cache_summary_step(warm bool, seconds i64) bool
	ensures
		result
{
	request := model_cache_request(true, false, true, true, true)
	return model_cache_delay(warm && model_cache_ttl(true, request > 1, seconds) > 0, seconds) == 0
}

pub fn model_cache_retry_step(opted bool, poll bool, long_lived bool) bool
	ensures
		result == (opted && !poll && long_lived)
{
	return model_cache_request(opted, poll, true, false, long_lived) == 3
}
