module roomregistry

import hashish.internal.contracts

// T is the panel's typed parse result, including any remaining inner path.
// Keep replacement separate from its segments. Replacing by [] and leaving
// the current address alone are different host operations.
pub struct HostedPiece[T] {
pub:
	value       T
	replace     bool
	replacement []string
}

pub fn hosted_piece[T](piece []string, parse fn ([]string) ?T, format fn (T) []string) !HostedPiece[T] {
	if value := parse(piece) {
		return HostedPiece[T]{ value: value }
	}
	start := parse([]string{})
	action := contracts.transcript_side_route(true, piece.len == 0, false, start != none)
	if action < 0 { return error(refused) }
	value := start or { return error(refused) }
	return HostedPiece[T]{ value: value, replace: action == 1, replacement: format(value) }
}

pub fn bare_piece(piece []string) bool {
	return contracts.transcript_side_route(false, piece.len == 0, false, false) == 1
}
