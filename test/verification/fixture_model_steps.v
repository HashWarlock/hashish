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

fn image_processor_restart(generation int, setup bool, ready bool) bool
	ensures
		!result
{
	current := fixture_processor_generation(true, ready, true, setup, generation)
	return fixture_model_current(generation, current, true)
}

fn image_processor_shutdown(generation int, setup bool, ready bool, restarting bool) bool
	ensures
		!result
{
	current := fixture_processor_generation(false, ready, restarting, setup, generation)
	return fixture_model_current(generation, current, true)
}

fn image_processor_replaced(generation int, live bool, ready bool) bool
	ensures
		!result
{
	current := fixture_processor_generation(live, ready, false, false, generation)
	return fixture_model_current(generation, current, false)
}

fn image_processor_published(generation int) bool
	requires
		generation > 0
		generation < 2147483647
	ensures
		result
{
	warming := fixture_processor_generation(true, false, true, true, generation)
	active := fixture_processor_generation(true, true, false, false, generation + 1)
	return fixture_model_current(warming, active, true)
}
