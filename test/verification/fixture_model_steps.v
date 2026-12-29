module contracts

pub fn fixture_image_step(live bool, granted bool, bytes int, first int, last int) bool
	ensures
		result
{
	ok := fixture_model_allowed(live, granted, 1, 'faux-image', bytes)
	sent := fixture_model_current(first, last, ok)
	return !sent || (first == last && live && granted && bytes >= 0 && bytes <= 32768)
}

pub fn fixture_classifier_step(live bool, kind string, questions int, revision int) bool
	ensures
		result
{
	ok := fixture_model_allowed(live, true, 2, kind, questions)
	return !fixture_model_current(revision, revision, ok)
		|| (live && kind == 'faux-classifier' && questions >= 0 && questions <= 64)
}

pub fn fixture_stale_catalog_step(started int, ended int, registered bool) bool
	ensures
		result
{
	ok := fixture_model_allowed(true, registered, 0, '', 0)
	return fixture_model_current(started, ended, ok) == (registered && started > 0 && started == ended)
}
