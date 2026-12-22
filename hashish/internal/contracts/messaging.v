module contracts

// Count one match per declared key present with the required JSON type.
// Equal map sizes alone would allow a missing field replaced by another.
pub fn message_shape(declared int, supplied int, matches int) bool
	ensures
		result == (declared > 0 && supplied == declared && matches == declared)
{
	return declared > 0 && supplied == declared && matches == supplied
}

// At delivery compare the trusted route and schema with the envelope,
// and recompute both the payload digest and the complete message ID.
pub fn message_admitted(address_valid bool, same_route bool, timestamp i64,
	same_schema bool, same_payload bool, same_id bool) bool
	ensures
		result == (address_valid && same_route && timestamp > 0 && same_schema
			&& same_payload && same_id)
{
	if !address_valid || !same_route || timestamp <= 0 {
		return false
	}
	return same_schema && same_payload && same_id
}
