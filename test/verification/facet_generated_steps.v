module contracts

fn facet_generated_total(count int, remaining int, raw int, out int, text bool) int
	ensures
		result < 0 || (count >= 0 && count <= 510 && raw >= 0 && out > 0)
		result < 0 || (result + raw + out == remaining && result < remaining)
		count < 511 || result < 0
		text || result == -1
{
	left := fixture_input_budget(count, remaining, raw, false, true)
	if left < 0 { return -1 }
	return fixture_render_budget(count + 1, left, out, text)
}

fn facet_generated_approve(known bool, safe bool, reserved bool, alias bool, cached bool,
	duplicate bool) int
	ensures
		(result > 0) == (known && safe && !reserved && !alias && !duplicate)
		!reserved || result == 0
		!alias || result == 0
{
	plan := fixture_recipe(known, true, duplicate, 0, 1)
	source := fixture_recipe_source(safe, reserved, false, alias)
	return fixture_facet_start(true, plan && source, true, cached, false)
}

fn facet_generated_publish(known bool, missing bool, present bool, inputs bool, output bool,
	edited bool, allowed bool) bool
	ensures
		result == (known && !missing && present && inputs && output && !edited && allowed)
		inputs || !result
		output || !result
		!edited || !result
{
	ready := fixture_import_ready(known, missing)
	use := fixture_render_use(ready, true, present, inputs, output)
	return fixture_facet_release(true, allowed, !edited, use == 1, false, false)
}

fn facet_generated_retry(inputs bool, output bool, missing bool, cached bool, pending bool) int
	ensures
		(result > 0) == (inputs && output && !missing)
		result != 1 || (cached && output && inputs)
		result != 2 || (pending && output && inputs)
{
	dirty := fixture_facet_dirty(true, true, inputs && output, missing)
	return fixture_facet_start(true, true, !dirty, cached, pending)
}
