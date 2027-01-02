module mcpclient

// Pi problems.ts and own.ts (MIT, docs/vroom/PI-LICENSE). Do not pass
// arbitrary provider text, stderr, token values or addresses to a page.
import hashish.internal.contracts

pub struct ConnectionFailure {
pub:
	kind   string
	code   string
	status int
}

pub fn (_ ConnectionFailure) str() string { return '[private failure]' }

pub struct PublicProblem {
pub:
	key     string
	message string
	details string
}

const failure_keys = ['closed', 'httpStatus', 'notMcp', 'serverError', 'timedOut', 'exited',
	'noProgram', 'machineHttpUnsupported', 'unreachable', 'connectFailed']

fn code_family(code string) int {
	return match code {
		'ENOENT', 'EACCES' { 1 }
		'not_supported' { 2 }
		'EPROTO', 'ECONNREFUSED', 'ECONNRESET', 'ENOTFOUND', 'EAI_AGAIN', 'EHOSTUNREACH',
		'ENETUNREACH', 'ETIMEDOUT', 'UND_ERR_CONNECT_TIMEOUT', 'UND_ERR_SOCKET', 'CERT_HAS_EXPIRED',
		'DEPTH_ZERO_SELF_SIGNED_CERT', 'SELF_SIGNED_CERT_IN_CHAIN', 'UNABLE_TO_VERIFY_LEAF_SIGNATURE',
		'ERR_TLS_CERT_ALTNAME_INVALID' { 3 }
		else { 0 }
	}
}

// A missing problem and a successful connection have no warning. Keep
// only a recognized code or a fixed explanation as diagnostic detail.
pub fn connection_problem(status string, transport string, failure ConnectionFailure,
	translations map[string]string) !PublicProblem {
	if status !in ['connected','connecting','signIn','failed'] || transport !in ['http','stdio'] {
		return error(refused)
	}
	if !contracts.mcp_show_failure(status == 'connected', failure.kind != '') { return PublicProblem{} }
	category := match failure.kind {
		'expired' { 1 }
		'http' { 2 }
		'initialize' { 3 }
		'rpc' { 4 }
		'timeout' { 5 }
		'closed' { 6 }
		else { 0 }
	}
	family := code_family(failure.code)
	http := if failure.status in 100 .. 600 { failure.status } else { 0 }
	reason := contracts.mcp_failure_reason(category, http, transport == 'stdio', family, failure.kind == 'fetch')
	key := failure_keys[reason - 1]
	values := if reason == 2 { [http.str()] } else { []string{} }
	details := if family != 0 && category == 0 { failure.code }
		else if failure.kind == 'lost' { 'Session host disconnected.' }
		else { '' }
	return PublicProblem{key, mcp_message(key, values, translations)!, details}
}
