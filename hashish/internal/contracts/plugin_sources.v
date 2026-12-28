module contracts

// Pi effective.ts. Layers are 0 absent, 1 app, 2 file, 3 administrator.
// Selection precedes admission. A blocked override never exposes a weaker one.
pub fn source_layer(app bool, file bool, admin bool) int
	ensures
		(result == 3) == admin
		(result == 2) == (!admin && file)
		(result == 1) == (!admin && !file && app)
		(result == 0) == (!admin && !file && !app)
		result >= 0 && result <= 3
{
	if admin { return 3 }
	if file { return 2 }
	if app { return 1 }
	return 0
}

// 0 dropped, 1 current, 2 exact recovery, 3 changed, 4 unshadowed.
// A target only stands for the request and layer that committed it.
pub fn source_case(layer int, previous int, approved bool, target bool, matches bool, complete bool) int
	ensures
		result >= 0 && result <= 4
		(result == 0) == (layer < 1 || layer > 3)
		(result == 4) == (layer >= 1 && layer <= 3 && approved &&
			(previous == 0 || (layer == 1 && previous == 2)))
		(result == 1) == (layer >= 1 && layer <= 3 && previous == layer &&
			!target && matches && complete)
		(result == 2) == (layer >= 1 && layer <= 3 && previous == layer &&
			(target || (matches && !complete)))
		result != 3 || (previous != layer || (!target && !matches))
{
	if layer < 1 || layer > 3 { return 0 }
	if approved && (previous == 0 || (layer == 1 && previous == 2)) { return 4 }
	if previous != layer { return 3 }
	if target { return 2 }
	if !matches { return 3 }
	if complete { return 1 }
	return 2
}

// Check source ownership separately from artifact identity. An interrupted
// installation, provisional copy or failed load never serves as a candidate.
pub fn source_whole(owner bool, artifact bool, installed bool, provisional bool, failed bool) bool
	ensures
		result == (owner && artifact && installed && !provisional && !failed)
{
	if provisional || failed { return false }
	return owner && artifact && installed
}

// No promotion of an owner's installation to an administrator's. On
// unshadowing only the exact app approval may survive from the file.
pub fn source_running(admitted bool, complete bool, promoted bool, unshadowed bool, exact bool) bool
	ensures
		result == (admitted && complete && !promoted && (!unshadowed || exact))
		!result || !unshadowed || exact
{
	if !admitted || !complete || promoted { return false }
	return !unshadowed || exact
}

// The artifact alone does not suffice to replace a reviewed candidate.
// Recheck the same metadata, admission and all projected name claims.
pub fn source_candidate(admitted bool, exact bool, whole bool, unique bool, chosen bool) bool
	ensures
		result == (admitted && exact && whole && unique && chosen)
{
	return admitted && exact && whole && unique && chosen
}

// Keep only a same-layer, still valid route when the new installation
// cannot be published. A former file copy can never be an app fallback.
pub fn source_fallback(layer int, previous int, running bool, valid bool) bool
	ensures
		result == (layer >= 1 && layer <= 3 && previous == layer && running && valid)
		!result || previous == layer
{
	if layer < 1 || layer > 3 || previous != layer { return false }
	return running && valid
}

// 0 remove a dropped record, 1 stop and retain the target, 2 current,
// 3 adopt an identical installed copy, 4 publish a replacement.
pub fn source_action(layer int, eligible bool, linked bool, same_layer bool, same_request bool) int
	ensures
		result >= 0 && result <= 4
		(result == 0) == (layer < 1 || layer > 3)
		(result == 1) == (layer >= 1 && layer <= 3 && !eligible)
		(result == 2) == (layer >= 1 && layer <= 3 && eligible && linked && same_layer && same_request)
		(result == 3) == (layer >= 1 && layer <= 3 && eligible && linked && (!same_layer || !same_request))
		(result == 4) == (layer >= 1 && layer <= 3 && eligible && !linked)
{
	if layer < 1 || layer > 3 { return 0 }
	if !eligible { return 1 }
	if !linked { return 4 }
	if same_layer && same_request { return 2 }
	return 3
}

// The first commit records intent, the second publishes a validated
// projection. Reserve both revisions up front. A stale preview cannot write.
pub fn source_begin(revision int, reviewed bool, changed bool) int
	ensures
		(result == -1) == (!reviewed || revision < 0 || revision > 2147483645)
		result == -1 || (changed && result == revision + 1) || (!changed && result == revision)
		result >= -1 && result <= 2147483646
{
	if !reviewed || revision < 0 || revision > 2147483645 { return -1 }
	if !changed { return revision }
	return revision + 1
}

pub fn source_finish(revision int, expected int, pending bool, same_inputs bool) int
	ensures
		(result > 0) == (revision > 0 && revision < 2147483647 && revision == expected && pending && same_inputs)
		result == 0 || result == revision + 1
		result >= 0
{
	if !pending || !same_inputs || revision != expected { return 0 }
	if revision <= 0 || revision >= 2147483647 { return 0 }
	return revision + 1
}
