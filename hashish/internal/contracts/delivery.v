module contracts

pub const delivery_min_coverage = 80
pub const delivery_max_latency_ms = 500

// Only admitted identity mechanisms count. Unknown strings cannot be
// treated as proof of authentication even if nonempty.
pub fn delivery_security(auth string, critical int) (identity_ok bool, critical_ok bool)
	ensures
		identity_ok == (auth == 'oauth2' || auth == 'oidc' || auth == 'mtls' || auth == 'api-key')
		critical_ok == (critical == 0)
{
	configured := auth == 'oauth2' || auth == 'oidc' || auth == 'mtls' || auth == 'api-key'
	return configured, critical == 0
}

pub fn delivery_transport(exposed bool, gateway bool, tls bool, mutual bool) (gateway_ok bool, tls_ok bool)
	ensures
		gateway_ok == (!exposed || gateway)
		tls_ok == ((!exposed && !mutual) || tls)
{
	return !exposed || gateway, tls || (!exposed && !mutual)
}

// Count only completed passing tests. A zero-failure report with no
// observations cannot satisfy the test gate.
pub fn delivery_tests(tests int, failed int) (observed bool, clean bool)
	ensures
		observed == (tests > 0)
		clean == (failed == 0)
{
	return tests >= 1, failed == 0
}

pub fn delivery_metrics(coverage int, latency_ms int) (coverage_ok bool, latency_ok bool)
	ensures
		coverage_ok == (coverage >= 80 && coverage <= 100)
		latency_ok == (latency_ms >= 0 && latency_ms <= 500)
{
	return coverage >= delivery_min_coverage && coverage <= 100,
		latency_ms >= 0 && latency_ms <= delivery_max_latency_ms
}

// Each operation needs one route selector and one handler binding. The
// caller verifies their exact indexes before reporting these counts.
pub fn delivery_mappings(operations int, routes int, bindings int) bool
	ensures
		result == (operations > 0 && operations <= 256 && operations == routes && routes == bindings)
{
	if operations < 1 || operations > 256 { return false }
	return routes == operations && bindings == operations
}

pub fn delivery_exit(mapped bool, gateway bool, tls bool, identity bool, critical bool,
	observed bool, clean bool, coverage bool, latency bool) bool
	ensures
		result == (mapped && gateway && tls && identity && critical && observed && clean && coverage && latency)
{
	if !mapped || !gateway || !tls || !identity || !critical { return false }
	return observed && clean && coverage && latency
}

pub fn delivery_ready(total int, ready int, issues int) bool
	ensures
		result == (total > 0 && total <= 256 && ready == total && issues == 0)
{
	return total >= 1 && total <= 256 && ready == total && issues == 0
}
