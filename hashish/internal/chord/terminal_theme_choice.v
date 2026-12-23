module chord

// Choice and retention decisions from packages/chord/src/surfaces/
// theme-choice.ts and preference.ts (MIT, docs/vroom/PI-LICENSE).
import encoding.utf8
import json2

pub const max_theme_choices = 10_000
pub const max_theme_id = 128

fn valid_theme_id(id string) bool {
	// Pi's schema counts Unicode code points, including non-BMP scalars
	// as one. Reject malformed UTF-8 and bound the allocation up front.
	return id.len <= 4 * max_theme_id && utf8.validate_str(id) && id.runes().len <= max_theme_id
}

pub fn valid_theme_pick(pick ThemePick) bool {
	if dark := pick.dark {
		if !valid_theme_id(dark) { return false }
	}
	if light := pick.light {
		if !valid_theme_id(light) { return false }
	}
	return true
}

// Decode a closed object. Both fields must be present; a null field
// selects the first contribution, while "" names a theme with an empty ID.
pub fn theme_choice(value json2.Any) !ThemePick {
	if value !is map[string]json2.Any { return error('Expected a theme choice') }
	if value.len != 2 { return error('Unexpected theme choice fields') }
	dark := value['dark'] or { return error('Missing dark theme choice') }
	light := value['light'] or { return error('Missing light theme choice') }
	if (dark !is string && dark !is json2.Null) || (light !is string && light !is json2.Null) {
		return error('Invalid theme choice')
	}
	pick := ThemePick{
		dark:  if dark is string { dark } else { none }
		light: if light is string { light } else { none }
	}
	if !valid_theme_pick(pick) { return error('Invalid theme ID') }
	return pick
}

// One store per trusted host. Principal keys are resolved by the owner,
// never by client data. The store has no disk or network access.
pub struct ThemeChoices {
mut:
	picks map[string]ThemePick
}

pub fn (s &ThemeChoices) pick(principal string) ThemePick {
	return s.picks['~' + principal] or { ThemePick{} }
}

pub fn (mut s ThemeChoices) choose(principal string, pick ThemePick) ! {
	if principal.len > 4096 || !utf8.validate_str(principal) || !valid_theme_pick(pick) {
		return error('Invalid theme choice')
	}
	store_key := '~' + principal
	// Insertion order tracks the most recent choice, including a
	// repeated choice. Reads do not change the retention order.
	s.picks.delete(store_key)
	s.picks[store_key] = pick
	if s.picks.len > max_theme_choices {
		first := s.picks.keys()[0]
		s.picks.delete(first)
	}
}
