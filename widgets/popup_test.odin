package widgets

import "core:testing"

@(test)
test_popup_position_places_right_and_flips_left :: proc(t: ^testing.T) {
	win := [2]f32{800, 600}
	size := [2]f32{240, 180}

	// Plenty of room on the right: place right of anchor.
	p := popup_position({x = 100, y = 120, width = 40, height = 40}, size, win, 8)
	testing.expect_value(t, p, [2]f32{148, 120})

	// Near right edge: flip to left of anchor.
	p = popup_position({x = 600, y = 120, width = 40, height = 40}, size, win, 8)
	testing.expect_value(t, p, [2]f32{352, 120})
}

@(test)
test_popup_position_clamps_edges :: proc(t: ^testing.T) {
	win := [2]f32{400, 300}
	size := [2]f32{240, 180}

	// Bottom overflow clamps up.
	p := popup_position({x = 20, y = 250, width = 30, height = 30}, size, win, 8)
	testing.expect_value(t, p, [2]f32{58, 112})

	// Top/left negative anchor clamps to gap.
	p = popup_position({x = -50, y = -20, width = 10, height = 10}, size, win, 8)
	testing.expect_value(t, p, [2]f32{8, 8})

	// Popup wider/taller than window clamps to gap without negative coords.
	p = popup_position({x = 10, y = 10, width = 20, height = 20}, {500, 400}, {300, 200}, 8)
	testing.expect_value(t, p, [2]f32{8, 8})
}
