module contracts

// The local session and the durable owner must agree. An administrator
// with other rights cannot choose the account's remote exposure.
pub fn relay_manage(owner bool, present bool, granted bool, enabling bool, locked bool) bool
	ensures
		result == (owner && present && granted && (!enabling || !locked))
{
	if !present || !owner || !granted { return false }
	return !enabling || !locked
}

pub fn relay_live(enabled bool, connected bool, signed_in bool, allowed bool, generation i64, token i64) bool
	ensures
		result == (enabled && connected && signed_in && allowed && generation > 0 && token == generation)
{
	if !enabled || !connected || !signed_in || !allowed { return false }
	return token > 0 && token == generation
}

// Only non-owners with a live grant belong in the roster. Guest
// admissions are distinct from ordinary user identities.
pub fn relay_member(owner bool, user bool, guest bool, allowed bool, active bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (!owner && user && !guest && allowed && active)
		(result == 2) == (!owner && !user && guest && allowed && active)
{
	if !allowed || !active || owner || user == guest { return 0 }
	if guest { return 2 }
	return 1
}

pub fn relay_limit(users int, admissions int) bool
	ensures
		result == (users >= 0 && users <= 1000 && admissions >= 0 && admissions <= 10000)
{
	if users < 0 || admissions < 0 { return false }
	return users <= 1000 && admissions <= 10000
}

// 1 owner, 2 roster user, 3 active guest. Service identities may
// connect only as the registered account. Never accept a join here.
pub fn relay_principal(user bool, service bool, guest bool, organization bool, account bool, joining bool, approved bool) int
	ensures
		result >= 0 && result <= 3
		(result == 1) == (!joining && !guest && organization && account && user != service)
		(result == 2) == (!joining && user && !service && !guest && organization && !account && approved)
		(result == 3) == (!joining && !service && !user && guest && approved)
{
	if joining || (service && user) { return 0 }
	if guest {
		if !service && !user && approved { return 3 }
		return 0
	}
	if !organization { return 0 }
	if account && (user || service) { return 1 }
	if user && approved { return 2 }
	return 0
}

pub fn relay_channel(live bool, exact bool, permitted bool, in_use bool, open int) bool
	ensures
		result == (live && exact && permitted && !in_use && open >= 0 && open < 64)
{
	if !live || !permitted || !exact || in_use { return false }
	return open >= 0 && open < 64
}

// 0 refuse, 1 ticket, 2 fresh bearer. A header rejected before the
// upgrade must never lead to a request for a second credential.
pub fn relay_pair(ticket bool, length int, valid bool, rejected bool, retried bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (valid && ticket && length > 0 && length <= 256 && !rejected && !retried)
		(result == 2) == (valid && !retried && ((!ticket && length == 0 && !rejected) || (ticket && length > 0 && length <= 256 && rejected)))
{
	if !valid || retried { return 0 }
	if !ticket {
		if length == 0 && !rejected { return 2 }
		return 0
	}
	if length < 1 || length > 256 { return 0 }
	if rejected { return 2 }
	return 1
}

// Each direction charges a bounded frame before the send callback.
// A paused reader can resume only after explicit completion.
pub fn relay_send(live bool, allowed bool, paired bool, paused bool, pending int, size int) int
	ensures
		result >= -1 && result <= 33816576
		(result >= 0) == (live && allowed && paired && !paused && pending >= 0 && pending <= 262144 && size >= 0 && size <= 33554432)
		result < 0 || result == pending + size
{
	if !live || !allowed || !paired || paused { return -1 }
	if pending < 0 || pending > 262144 || size < 0 || size > 33554432 { return -1 }
	return pending + size
}

pub fn relay_credit(pending int, done int) int
	ensures
		result >= -1 && result <= 33816576
		(result >= 0) == (pending >= 0 && pending <= 33816576 && done >= 0 && done <= pending)
		result < 0 || result == pending - done
{
	if pending < 0 || pending > 33816576 || done < 0 || done > pending { return -1 }
	return pending - done
}

pub fn relay_close(code int) int
	ensures
		(result >= 1000 && result <= 1014 && result != 1004 && result != 1005 && result != 1006) || (result >= 3000 && result <= 4999)
		code != 1005 || result == 1000
		result == code || result == 1011 || code == 1005
		result != 1011 || code == 1011 || code < 1000 || code == 1004 || code == 1006 || (code > 1014 && code < 3000) || code > 4999
{
	if code == 1005 { return 1000 }
	if code >= 3000 && code <= 4999 { return code }
	if code >= 1000 && code <= 1014 && code != 1004 && code != 1006 { return code }
	return 1011
}

// Reject clock rollback. 0 wait, 1 ping, 2 lost.
pub fn relay_heartbeat(now i64, heard i64, pinged i64) int
	ensures
		result >= 0 && result <= 2
		(result == 2) == (heard < 0 || pinged < 0 || now < heard || now < pinged || now - heard >= 60000)
		(result == 1) == (heard >= 0 && pinged >= 0 && now >= heard && now >= pinged && now - heard < 60000 && now - heard >= 20000 && now - pinged >= 20000)
{
	if heard < 0 || pinged < 0 || now < heard || now < pinged { return 2 }
	if now - heard >= 60000 { return 2 }
	if now - heard >= 20000 && now - pinged >= 20000 { return 1 }
	return 0
}
