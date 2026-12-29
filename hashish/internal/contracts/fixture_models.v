module contracts

// 0 catalog, 1 a single image, 2 a batch of questions. A prompt size
// is in bytes. A batch size counts questions, including the empty batch.
pub fn fixture_model_allowed(available bool, registered bool, operation int, id string, size int) bool
	ensures
		!result || (available && registered && size >= 0)
		!result || operation >= 0 && operation <= 2
		!result || operation != 0 || (id == '' && size == 0)
		!result || operation != 1 || (id == 'faux-image' && size <= 32768)
		!result || operation != 2 || (id == 'faux-classifier' && size <= 64)
		result == (available && registered && ((operation == 0 && id == '' && size == 0)
			|| (operation == 1 && id == 'faux-image' && size >= 0 && size <= 32768)
			|| (operation == 2 && id == 'faux-classifier' && size >= 0 && size <= 64)))
{
	if !available || !registered || size < 0 { return false }
	if operation == 0 { return id == '' && size == 0 }
	if operation == 1 { return id == 'faux-image' && size <= 32768 }
	return operation == 2 && id == 'faux-classifier' && size <= 64
}

pub fn fixture_model_current(started int, current int, allowed bool) bool
	ensures
		result == (started > 0 && started == current && allowed)
{
	return started > 0 && started == current && allowed
}
