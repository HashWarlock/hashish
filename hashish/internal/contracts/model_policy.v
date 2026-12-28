module contracts

// A configured provider or an exact saved room preference is binding.
// A missing or revoked pick must not silently switch the user to a
// different provider. Only a signed-in generation review can see a pick.
// 0 no offer, 1 room, 2 policy, 3 nearest, 4 unavailable.
pub fn model_initial(allowed bool, saved bool, stored_ok bool, configured bool, found bool, nearest bool) int
	ensures
		result >= 0 && result <= 4
		(result == 0) == (!allowed || (!saved && !configured && !nearest))
		(result == 1) == (allowed && saved && stored_ok)
		(result == 2) == (allowed && !saved && configured && found)
		(result == 3) == (allowed && !saved && !configured && nearest)
		(result == 4) == (allowed && ((saved && !stored_ok) || (!saved && configured && !found)))
{
	if !allowed { return 0 }
	if saved {
		if stored_ok { return 1 }
		return 4
	}
	if configured {
		if found { return 2 }
		return 4
	}
	if nearest { return 3 }
	return 0
}

// Scan from the nearest provider outward. Configured selections must
// match both opaque identifiers, including after a registry change.
pub fn model_candidate(allowed bool, count int, configured bool, provider_match bool, id_match bool) bool
	ensures
		result == (allowed && count > 0 && count <= 32 && (!configured || (provider_match && id_match)))
{
	if !allowed || count < 1 || count > 32 { return false }
	return !configured || (provider_match && id_match)
}

// Bound the file choice before resolving a key or looking in a catalog.
pub fn model_setting_valid(provider_units int, id_bytes int, level bool, resolved bool) bool
	ensures
		result == (provider_units >= 1 && provider_units <= 200 && id_bytes >= 1 && id_bytes <= 128 && level && resolved)
{
	return level && resolved && provider_units >= 1 && provider_units <= 200 && id_bytes >= 1 && id_bytes <= 128
}

// Zero means the definition has no lifetime for this retention.
// An unreadable or missing definition cannot advertise a cache hit.
pub fn model_cache_ttl(known bool, enabled bool, seconds i64) i64
	ensures
		result >= 0 && result <= 2147483647000
		(result > 0) == (known && enabled && seconds >= 1 && seconds <= 2147483647)
		result == 0 || result == seconds * 1000
{
	if !known || !enabled || seconds < 1 || seconds > 2147483647 { return 0 }
	return seconds * 1000
}

// Pi's refresh hint is at 90% of the TTL with at least ten seconds
// remaining. This is a hint for a worker, never authority to send work.
pub fn model_cache_delay(warm bool, seconds i64) i64
	ensures
		result >= 0
		(result > 0) == (warm && seconds > 10 && seconds <= 2147483647)
		result == 0 || result <= seconds * 1000 - 10000
		result == 0 || result <= seconds * 900
		result == 0 || result == seconds * 1000 - 10000 || result == seconds * 900
{
	if !warm || seconds <= 10 || seconds > 2147483647 { return 0 }
	limit := seconds * 1000 - 10000
	early := seconds * 900
	return if early < limit { early } else { limit }
}

// 0 legacy/poll (no options), 1 no retention, 2 short, 3 long.
// A summary never inherits the provider's normal cache preference.
pub fn model_cache_request(opted bool, poll bool, generate bool, summary bool, long_lived bool) int
	ensures
		result >= 0 && result <= 3
		(result == 0) == (!opted || poll)
		(result == 1) == (opted && !poll && (!generate || summary))
		(result == 2) == (opted && !poll && generate && !summary && !long_lived)
		(result == 3) == (opted && !poll && generate && !summary && long_lived)
{
	if !opted || poll { return 0 }
	if !generate || summary { return 1 }
	if long_lived { return 3 }
	return 2
}

// Tiers belong only to the reviewed model list. Do not publish any
// definition from a stale selection, including an in-flight refresh.
pub fn model_cache_visible(actor bool, declared bool, offered bool, current bool) bool
	ensures
		result == (actor && declared && offered && current)
{
	return actor && declared && offered && current
}
