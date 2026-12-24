module main

// Keep an addressed page fixed while the transcript grows. At the live
// edge a paused reader may gain another page, never lose the first row.
pub fn transcript_end(count int, total int, first int, end int, page int, follow bool) int {
	if follow || count < total || first < 0 || first >= end || end > total || page <= 0 {
		return count
	}
	if end < total { return end }
	if count - first <= page * 2 { return count }
	if end - first >= page * 2 { return end }
	return first + page * 2
}

// Reader motion in a transcript, matching Roam's plain-list and edges.
// Event 0 is a scroll, 1 an upward gesture, 2 a pointer lift. The result
// is 0 to keep the reader's place, 1 to follow, 2 to pin a bounced end.
// Absent write coordinates are NaN, so neither range check matches.
pub fn transcript_scroll(event int, follow bool, height f64, client f64, top f64, last f64,
	reversed bool, gesture bool, programmatic f64, pinned_from f64) int {
	end := if reversed { 0.0 } else { height - client }
	distance := end - top
	if event == 1 {
		return int(follow && height - client <= 4)
	}
	if event == 2 {
		return int(follow || distance <= 4)
	}
	up := last - top
	bounced := last > end
	ours := top - programmatic >= -1 && top - programmatic <= 1
	reader := gesture && !ours
	unpinned := !ours && !reader && top - pinned_from >= -1 && top - pinned_from <= 1
	// A small step up leaves the end, even within the normal 4 px tolerance.
	at_end := if up > 0 && !bounced { distance < 1 } else { distance <= 4 }
	if follow && !at_end {
		if unpinned { return 2 }
		if !ours && !bounced && ((reader && up > 0) || up >= 2) { return 0 }
	}
	return int(follow || (reader && at_end))
}

// A pane has one named keyboard target. Keep the title and column labels
// visible and page through the remaining space. The browser clamps deltas
// at both scroll limits. Zero leaves the keystroke to its owner.
pub fn pane_scroll(key int, height int, viewport int, heading int, modified bool, composing bool,
	key_code int, prevented bool) int {
	if modified || !key_available(composing, key_code, prevented) || height < 1 || viewport < 1
		|| viewport > height || heading < 0 || heading >= viewport {
		return 0
	}
	if key == 3 { return -height } // Home
	if key == 4 { return height } // End
	page := viewport - heading
	if key == 1 { return -page } // Page Up
	if key == 2 { return page } // Page Down
	return 0
}
