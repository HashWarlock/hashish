module contracts

// Device hints are optional presentation input on interactive map reads.
// 0 legacy response, 1 localized response, -1 malformed request.
pub fn web_languages(present bool, array bool, count int) int
	ensures
		(result == 0) == !present
		(result == 1) == (present && array && count >= 0 && count <= 16)
		(result == -1) == (present && (!array || count < 0 || count > 16))
{
	if !present { return 0 }
	if !array || count < 0 || count > 16 { return -1 }
	return 1
}

// Never accept arbitrary page text, paths or scripts as language hints.
pub fn web_language_tag(text bool, size int, ascii bool) bool
	ensures
		result == (text && size >= 1 && size <= 255 && ascii)
{
	return text && ascii && size > 0 && size <= 255
}

// 1 stored choice, 2 device, 3 English, 4 first available catalog.
// Both inputs refer to matches after script and region resolution.
pub fn language_source(saved bool, device bool, english bool, empty bool) int
	ensures
		result >= 1 && result <= 4
		(result == 1) == saved
		(result == 2) == (!saved && device)
		(result == 3) == (!saved && !device && (english || empty))
		(result == 4) == (!saved && !device && !english && !empty)
{
	if saved { return 1 }
	if device { return 2 }
	if empty || english { return 3 }
	return 4
}

// Controls need an authorized reader and both compatible snapshots.
// Device defaults remain usable when the private store cannot be read.
pub fn web_controls(authorized bool, snapshot bool, language i64, theme i64) bool
	ensures
		result == (authorized && snapshot && language == 1 && theme == 1)
{
	return authorized && snapshot && theme == 1 && language == 1
}

// A missing catalog must not erase the person's choice. State 2 displays
// the unavailable tag alongside the valid choices and the reset action.
pub fn web_choice(picked bool, offered bool) int
	ensures
		result >= 0 && result <= 2
		(result == 0) == !picked
		(result == 1) == (picked && offered)
		(result == 2) == (picked && !offered)
{
	if !picked { return 0 }
	if offered { return 1 }
	return 2
}

// The only overrides the page may receive are light and dark.
pub fn web_scheme(enabled bool, light bool, dark bool) int
	ensures
		result >= 0 && result <= 2
		(result == 0) == (!enabled || light == dark)
		(result == 1) == (enabled && light && !dark)
		(result == 2) == (enabled && !light && dark)
{
	if !enabled || light == dark { return 0 }
	if light { return 1 }
	return 2
}
