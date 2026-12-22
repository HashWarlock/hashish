module contracts

// Every new operation needs explicit approval both as a tool and as a
// versioned worker. No input can select a backend, process or credential.
pub fn extension_registration(enabled bool, listed bool, identifier bool, pinned bool, kind string,
	inputs int, outputs int, records bool) bool
	ensures
		result == (enabled && listed && identifier && pinned && inputs >= 0 && inputs <= 32
			&& outputs >= 1 && outputs <= 32 && (kind == 'tool'
			|| (inputs == 0 && (kind == 'exporter' || (kind == 'connector' && outputs == 1 && records)))))
{
	if !enabled || !listed || !identifier || !pinned || inputs < 0 || inputs > 32
		|| outputs < 1 || outputs > 32 {
		return false
	}
	if kind == 'tool' {
		return true
	}
	return inputs == 0 && (kind == 'exporter' || (kind == 'connector' && outputs == 1 && records))
}

// A read-only connector has exactly one consumer. Both its name and
// catalog.review must pass skill_decision, including all directive denials.
pub fn extension_composition(kind string, count int, second string, backend string) bool
	ensures
		result == (backend == '' && ((kind == 'connector' && count == 2 && second == 'catalog.review')
			|| ((kind == 'tool' || kind == 'exporter') && count == 1 && second == '')))
		!result || second != 'catalog.publish'
{
	if backend != '' {
		return false
	}
	if kind == 'connector' {
		return count == 2 && second == 'catalog.review'
	}
	return (kind == 'tool' || kind == 'exporter') && count == 1 && second == ''
}

pub fn extension_reply(fields int, protocol_one bool, expected_name bool, object_output bool) bool
	ensures
		result == (fields == 3 && protocol_one && expected_name && object_output)
{
	return fields == 3 && protocol_one && expected_name && object_output
}

// Recheck the principal before building any worker payload. In particular
// an empty identity must never select the unfiltered metrics query.
pub fn extension_scope(identified bool, same_principal bool, operation string, matches bool) bool
	ensures
		result == (identified && same_principal && operation != '' && matches)
{
	return identified && same_principal && operation != '' && matches
}
