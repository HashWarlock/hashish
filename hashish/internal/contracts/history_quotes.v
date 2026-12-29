module contracts

// A committed page is one conversation, ascending and without duplicates.
pub fn history_entry_allowed(target i64, source i64, previous i64, entry i64) bool
	ensures
		result == (target > 0 && target == source && target <= 9007199254740991
			&& previous >= 0 && previous < entry && entry <= 9007199254740991)
{
	return target > 0 && target == source && target <= 9007199254740991 && previous >= 0
		&& previous < entry && entry <= 9007199254740991
}

// -2 invalid, -1 resume from this entry, otherwise how much text can
// follow the line prefix. Every rendered line includes a final newline.
pub fn quote_take(left int, prefix int, units int, first bool) int
	ensures
		result >= -2 && result <= 49999
		result != -2 || left < 0 || left > 50000 || prefix < 0 || prefix > 512 || units < 0
		result < 0 || (result <= units && result + prefix + 1 <= left)
		result < 0 || result == units || first
		result != -1 || units > left - prefix - 1
		result < 0 || result == units || result == left - prefix - 1
{
	if left < 0 || left > 50000 || prefix < 0 || prefix > 512 || units < 0 { return -2 }
	room := left - prefix - 1
	if units <= room { return units }
	if !first || room < 0 { return -1 }
	return room
}

pub fn quote_content_range(count int, chat bool, expansions int) (start int, end int)
	ensures
		(start == -1) == (end == -1)
		start == -1 || (start > 0 && end >= start && end <= count)
		start == -1 || !chat || start == 2
		start == -1 || chat || start == 1
		start == -1 || count - end == expansions
		start != -1 || expansions < 0 || count < 1 || (chat && count < 2)
			|| expansions > count - 1 || (chat && expansions > count - 2)
{
	first := if chat { 2 } else { 1 }
	if count < first || expansions < 0 || expansions > count - first { return -1, -1 }
	return first, count - expansions
}
