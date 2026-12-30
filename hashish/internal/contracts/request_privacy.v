module contracts

// 0 incompatible, 1 keep the exact schema, 2 record a new declaration.
// A missing row has version 0. Neither a matching schema nor the presence
// of migration code grants permission to downgrade.
pub fn form_registration(recorded int, incoming int, matches bool, migration bool) int
	ensures
		result >= 0 && result <= 2
		result == 0 || (recorded >= 0 && incoming >= recorded && incoming >= 1)
		result != 1 || (incoming == recorded && matches)
		result != 2 || (incoming > recorded && (incoming == 1 || migration))
		recorded < 0 || incoming < 1 || (incoming > 1 && !migration) || (result != 0) == (incoming > recorded || (incoming == recorded && matches))
{
	if recorded < 0 || incoming < 1 || incoming < recorded || (incoming > 1 && !migration) { return 0 }
	if incoming > recorded { return 2 }
	if matches { return 1 }
	return 0
}

// Resolve the declaration before invoking any supplied code.
// 0 unreadable, 1 validate as stored, 2 migrate then validate.
pub fn form_read(saved int, active int, compatible bool, adapter bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (compatible && saved >= 1 && saved == active)
		(result == 2) == (compatible && saved >= 1 && saved < active && adapter)
{
	if !compatible || saved < 1 || saved > active { return 0 }
	if saved == active { return 1 }
	if adapter { return 2 }
	return 0
}

pub fn form_rule(closed bool, custom bool, resolver bool, majority bool, translated bool, field_matches bool) bool
	ensures
		result == ((!custom || closed || resolver) && (!majority || !translated || field_matches))
{
	if custom && !closed && !resolver { return false }
	return !majority || !translated || field_matches
}

// Visibility is frozen at raise. 1 always, 2 after responding, 3 on
// closure. A read-only observer never sees individual replies or results.
pub fn inbox_tally(policy int, requester bool, eligible bool, replied bool, closed bool) bool
	ensures
		result == (policy >= 1 && policy <= 3 && (requester || (eligible && (closed || policy == 1 || (policy == 2 && replied)))))
		!result || requester || eligible
		requester || closed || policy != 3 || !result
{
	if policy < 1 || policy > 3 { return false }
	return requester || (eligible && (closed || policy == 1 || (policy == 2 && replied)))
}

pub fn inbox_action(eligible bool, replied bool, closed bool, now i64, expires i64, authorized bool, readable bool) bool
	ensures
		result == (eligible && !replied && !closed && now > 0 && now < expires && authorized && readable)
{
	return eligible && !replied && !closed && now > 0 && now < expires && authorized && readable
}

pub fn inbox_link(session bool, transcript bool, same_place bool, read bool) bool
	ensures
		result == (session && transcript && same_place && read)
{
	return session && transcript && same_place && read
}
