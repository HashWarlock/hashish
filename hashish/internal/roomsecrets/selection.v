module roomsecrets

// Port of Pi's vault-selection.ts and positionOf. See docs/vroom/PI-LICENSE.
import hashish.internal.contracts

const idle = 0
const reserved = 1
const verified = 2
const transferring = 3

struct Registration {
	vault       string
	fingerprint string
}

struct Selection {
	stage   int
	primary Registration
	other   Registration
}

pub struct Position {
pub:
	kind    string
	primary string
	target  string
	source  string
}

fn digest(value string) bool {
	return value.len == 64 && value.bytes().all(it.is_digit() || (it >= `a` && it <= `f`))
}

fn (s Selection) checked() !Selection {
	if !contracts.vault_selection_ok(s.stage, digest(s.primary.vault) && digest(s.primary.fingerprint),
		s.other == Registration{}, digest(s.other.vault) && s.other.vault != s.primary.vault,
		s.other.fingerprint == '', digest(s.other.fingerprint) && s.other.fingerprint != s.primary.fingerprint) {
		return refusal(denied)
	}
	return s
}

fn (s Selection) role(vault string) int {
	return contracts.vault_role(s.stage, s.primary.vault == vault, s.other.vault == vault)
}

fn (s Selection) key_for(vault string) !Registration {
	return match s.role(vault) {
		1 { s.primary }
		2 { s.other }
		else { return refusal(denied) }
	}
}

fn (s Selection) position() Position {
	return match s.stage {
		idle { Position{'idle', s.primary.vault, '', ''} }
		transferring { Position{'transferring', s.primary.vault, '', s.other.vault} }
		else { Position{'preparing', s.primary.vault, s.other.vault, ''} }
	}
}

fn (s Selection) advance(command int, target Registration, swept bool) !Selection {
	next := contracts.vault_advance(s.stage, command, target.vault != s.primary.vault,
		target.vault == s.other.vault, target.fingerprint != s.primary.fingerprint, swept)
	result := match next {
		idle { Selection{ primary: s.primary } }
		reserved, verified { Selection{next, s.primary, target} }
		transferring { Selection{next, s.other, s.primary} }
		else { return refusal(failed) }
	}
	return result.checked()!
}
