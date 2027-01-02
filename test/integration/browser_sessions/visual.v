module main

import hashish.testing
import time

// Compare a text-free strip inside the fixture tile. CSS positions are
// integers, device scale is one, and no platform font pixels participate.
fn compare_tiles(root string) ! {
	timer := time.new_stopwatch()
	desk := testing.Viewport{}
	phone := testing.Viewport{width:390, height:844, phone:true, dark:true}
	normal := testing.browser_capture(root, 0, desk)!
	original := testing.browser_capture(root, 1, phone)!
	held := testing.browser_capture(root, 2, desk)!
	resized := testing.browser_capture(root, 3, phone)!
	fill := testing.PixelRegion{36,296,112,16}
	drag := normal.compare(held, region:fill)!
	assert !drag.matches && drag.changed == 1792 && drag.max_delta == 226
	assert drag.first_x == fill.x && drag.first_y == fill.y
	// No change to the margin next to the tile during capture.
	assert normal.compare(held, region:testing.PixelRegion{155,296,40,16})!.matches
	narrow := original.compare(resized, region:fill)!
	assert narrow.matches && narrow.changed == 0 && narrow.max_delta == 0
	eprintln('V tile pixels: held=${drag.changed}, resized=${narrow.changed}, decode and compare=${timer.elapsed().microseconds()} us')
}
