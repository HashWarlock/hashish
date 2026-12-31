module contracts

// Pi pi-file-config.ts and pi-file.ts (MIT, docs/vroom/PI-LICENSE).
// Disabled entries do not need a valid transport. Non-object input
// cannot be disabled. 0 refused, 1 disabled, 2 check transport.
pub fn mcp_keeper_entry(object_ok bool, off bool, fields bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (object_ok && off)
		(result == 2) == (object_ok && !off && fields)
{
	if !object_ok { return 0 }
	if off { return 1 }
	return if fields { 2 } else { 0 }
}

// 0 hold the current state, 1 removed, 2 local, 3 administrator.
// Never fall back through an unreadable or refused override.
pub fn mcp_keeper_layer(admin_read bool, admin_has bool, local_read bool, local_has bool) int
	ensures
		result >= 0 && result <= 3
		(result == 3) == (admin_read && admin_has)
		(result == 2) == (admin_read && !admin_has && local_read && local_has)
		(result == 1) == (admin_read && !admin_has && local_read && !local_has)
		(result == 0) == (!admin_read || (!admin_has && !local_read))
{
	if !admin_read { return 0 }
	if admin_has { return 3 }
	if !local_read { return 0 }
	return if local_has { 2 } else { 1 }
}

// 0 refuse the path, 1 wait for this device, 2 ready for lookup.
// HTTP and programs without a folder do not depend on device setup.
pub fn mcp_keeper_device(folder bool, local bool, ready bool) int
	ensures
		(result == 0) == (folder && !local)
		(result == 1) == (folder && local && !ready)
		(result == 2) == (!folder || (local && ready))
		result >= 0 && result <= 2
{
	if !folder { return 2 }
	if !local { return 0 }
	return if ready { 2 } else { 1 }
}

// A file snapshot is authoritative only while its generation and the
// delegated role remain current, even when its text returns to A.
pub fn mcp_keeper_current(keeper bool, same_role bool, generation i64, current i64) bool
	ensures
		result == (keeper && same_role && generation > 0 && generation == current)
		!result || (current > 0 && same_role)
{
	return keeper && same_role && generation > 0 && generation == current
}

// 0 refused, 1 absent, 2 create, 3 update, 4 remove, 5 missing data.
// The host supplies a life only for a product entry it already owns.
pub fn mcp_keeper_action(phase int, claimed bool, same bool, remove bool, create bool, retire bool) int
	ensures
		result >= 0 && result <= 5
		(result == 1) == (phase == 0 && !claimed && remove)
		(result == 2) == (phase == 0 && !claimed && !remove && create)
		(result == 3) == (phase == 3 && claimed && same && !remove)
		(result == 4) == (phase == 3 && claimed && same && remove && retire)
		(result == 5) == (phase == 0 && claimed)
{
	if phase == 0 {
		if claimed { return 5 }
		if remove { return 1 }
		return if create { 2 } else { 0 }
	}
	if phase != 3 || !claimed || !same { return 0 }
	if !remove { return 3 }
	return if retire { 4 } else { 0 }
}
