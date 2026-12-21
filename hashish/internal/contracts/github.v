module contracts

// Prefer an explicit token, then the GitHub CLI's own credential store.
// A malformed token must never cause a fallback to another identity.
pub const github_deny = 0
pub const github_bearer = 1
pub const github_keychain = 2
pub const github_public = 3

pub fn github_route(token_size int, printable bool, signed_in bool, allow_public bool) int
	ensures
		result >= 0 && result <= 3
		(result == 1) == (token_size > 0 && token_size <= 4000 && printable)
		(result == 2) == (token_size == 0 && signed_in)
		(result == 3) == (token_size == 0 && !signed_in && allow_public)
		token_size == 0 || result == 0 || result == 1
{
	if token_size == 0 {
		if signed_in {
			return github_keychain
		}
		if allow_public {
			return github_public
		}
	} else if token_size > 0 && token_size <= 4000 && printable {
		return github_bearer
	}
	return github_deny
}
