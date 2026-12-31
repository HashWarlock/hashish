module mcpclient

// Pi file-credentials.ts (MIT, docs/vroom/PI-LICENSE). A server can
// suggest where to look. It cannot extend the host's list of destinations.
import hashish.internal.contracts
import sync

struct BearerChallenge {
	metadata string
	scope    string
}

pub fn (_ BearerChallenge) str() string { return '[private MCP challenge]' }

// Only the two hints needed for discovery survive parsing. Do not cache
// arbitrary headers, error descriptions or a server's reflected bearer.
fn bearer_challenge(headers []string) !BearerChallenge {
	if headers.len == 0 { return BearerChallenge{} }
	if headers.len != 1 || headers[0].len > 4096 || !headers[0].bytes().all(it >= 32 && it <= 126) {
		return error(refused)
	}
	text := headers[0].trim_space()
	if text.to_lower_ascii() == 'bearer' { return BearerChallenge{} }
	if text.len <= 7 || text[..7].to_lower_ascii() != 'bearer ' { return error(refused) }
	mut rest := text[7..].trim_space()
	mut fields := map[string]string{}
	for rest.len > 0 {
		key, raw := rest.split_once('=') or { return error(refused) }
		name := key.trim_space().to_lower_ascii()
		if name.len == 0 || !name.bytes().all(it.is_alnum() || it in [45, 95]) ||
			name in fields || fields.len >= 16 { return error(refused) }
		value := raw.trim_space()
		if !value.starts_with('"') { return error(refused) }
		body, tail := value[1..].split_once('"') or { return error(refused) }
		if body.contains('\\') { return error(refused) }
		fields[name] = body
		rest = tail.trim_space()
		if rest == '' { break }
		if !rest.starts_with(',') { return error(refused) }
		rest = rest[1..].trim_space()
		if rest == '' { return error(refused) }
	}
	return BearerChallenge{fields['resource_metadata'], fields['scope']}
}

@[heap]
struct ChallengeList {
mut:
	gate   &sync.Mutex = sync.new_mutex()
	order  []string
	values map[string]BearerChallenge
}

fn (mut c ChallengeList) forget_locked(key string) {
	i := c.order.index(key)
	if i >= 0 { c.order.delete(i) }
	c.values.delete(key)
}

fn (mut c ChallengeList) remember(key string, value BearerChallenge) {
	c.gate.lock()
	defer { c.gate.unlock() }
	action := contracts.mcp_challenge_edit(c.order.len, key in c.values, key != '')
	match action {
		1 { c.forget_locked(key) }
		2 {}
		3 { c.forget_locked(c.order[0]) }
		else { return }
	}
	c.order << key
	c.values[key] = value
}

fn (mut c ChallengeList) forget(key string) {
	c.gate.lock()
	defer { c.gate.unlock() }
	c.forget_locked(key)
}

fn (mut c ChallengeList) get(key string) ?BearerChallenge {
	c.gate.lock()
	defer { c.gate.unlock() }
	return c.values[key] or { return none }
}

fn (l FileLogin) forget_challenge() {
	if account := l.managed {
		mut cache := account.cache
		cache.forget(account.key)
	}
}

fn (l FileLogin) challenged(headers []string, token string) {
	if account := l.managed {
		if headers.len == 0 { return }
		mut cache := account.cache
		cache.forget(account.key)
		if token != '' && headers.any(it.contains(token)) { return }
		challenge := bearer_challenge(headers) or { return }
		if account.provider.accepts(challenge) { cache.remember(account.key, challenge) }
	}
}
