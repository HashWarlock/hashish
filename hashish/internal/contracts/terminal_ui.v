module contracts

// Pi terminals/tool-cards.tsx, side-commands.tsx and machine-terminals-part.tsx.
// MIT, docs/vroom/PI-LICENSE. These decisions receive facts from the trusted
// host. UI visibility cannot grant authority to a machine.

// 0 no link, 1 result details, 2 settled script subject.
pub fn card_source(open bool, side bool, details bool, subject bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (open && side && details)
		(result == 2) == (open && side && !details && subject)
		result == 0 || (open && side)
{
	if !open || !side { return 0 }
	if details { return 1 }
	if subject { return 2 }
	return 0
}

// 0 no text, 1 output, 2 error diagnostics, 3 nested error.
pub fn card_body(nested bool, output bool, failed bool, diagnostic bool, reason bool) int
	ensures
		result >= 0 && result <= 3
		(result == 1) == output
		(result == 2) == (!output && !nested && failed && diagnostic)
		(result == 3) == (!output && nested && reason)
{
	if output { return 1 }
	if nested && reason { return 3 }
	if !nested && failed && diagnostic { return 2 }
	return 0
}

// 0 no menu, 1 show pane, 2 also allow creating a terminal.
pub fn side_offers(current bool, held bool, located bool, usable bool, epoch i64) int
	ensures
		result >= 0 && result <= 2
		(result == 0) == !current
		(result == 2) == (current && held && located && usable && epoch > 0)
{
	if !current { return 0 }
	if held && located && usable && epoch > 0 { return 2 }
	return 1
}

pub fn side_accept(available bool, machine bool, folder bool, started i64, latest i64) bool
	ensures
		result == (available && machine && folder && started > 0 && latest == started)
		!result || latest > 0
{
	return available && machine && folder && started > 0 && latest == started
}

// A live, disclosed session is the only case in which the row links.
pub fn kept_session(owned bool, live bool, named bool) int
	ensures
		result >= 0 && result <= 3
		(result == 0) == !owned
		(result == 1) == (owned && live && named)
		(result == 2) == (owned && live && !named)
		(result == 3) == (owned && !live)
{
	if !owned { return 0 }
	if !live { return 3 }
	if !named { return 2 }
	return 1
}

// A confirmation remains valid through a label change. Removal,
// loss of edit rights, a new owner or a new program invalidates it.
pub fn kept_confirm(allowed bool, same bool, requested bool, epoch i64, current i64, start i64, seen i64) bool
	ensures
		result == (allowed && same && requested && epoch > 0 && epoch == current && start >= 0 && start == seen)
		!result || current > 0
		!result || seen >= 0
{
	return allowed && same && requested && epoch > 0 && epoch == current && start >= 0 && start == seen
}
