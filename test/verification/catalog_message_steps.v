module contracts

// Admission of the local list is still gated by the namespace and arity
// checks applied to all surface messages.
pub fn catalog_list_step(known bool, same bool, local bool, count int, size int, valid bool, bytes int) bool
	ensures
		result == (known && same && count >= 1 && count <= 32 && local && size >= 0 && size <= 128 && valid && bytes >= 0 && bytes <= 4096)
{
	if count < 1 { return false }
	return surface_message(known, same, catalog_list(local, size, valid, bytes), count)
}

// Express the transition at the exact thousandth of a dollar. Check
// that the last visible cents cannot round into a three-digit dollar price.
pub fn catalog_price_step(mills int, cents i64, digit int) bool
	ensures
		result == (mills >= 0 && mills < 1000000 && cents >= 0 && cents < 100000 && digit >= 0 && digit <= 9 && mills == cents * 10 + digit)
{
	if mills < 0 || mills >= 1000000 || cents < 0 || cents >= 100000 || digit < 0 || digit > 9 { return false }
	if mills != cents * 10 + digit { return false }
	price := catalog_price(mills > 0, mills >= 10, mills >= 99995, mills >= 1000000)
	rounded := catalog_round(cents, digit)
	if price == 1 { return rounded >= 0 && rounded < 10000 }
	if price == 2 { return rounded >= 10000 }
	return price == 0 && mills > 0 && mills < 10
}

// The fixed arguments remain in range after a provider's trailing
// variable names have been gathered into one local list.
pub fn catalog_parameter_step(known bool, same bool, fixed int, rest bool, supplied int, index int) bool
	ensures
		result == (known && same && fixed >= 0 && fixed <= 32 && supplied >= fixed && supplied <= 32 && (rest || supplied == fixed) && index >= 0 && index < fixed)
		!result || index < supplied
{
	if !surface_message(known, same, true, supplied) { return false }
	if !catalog_arguments(fixed, rest, supplied) { return false }
	return index >= 0 && index < fixed
}
