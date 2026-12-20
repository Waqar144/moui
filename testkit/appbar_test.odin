package testkit

import "core:testing"
import "gui:widgets"
import clay "deps:clay"

@(private = "file")
appbar_build :: proc(h: ^H) {
	st := widgets.App_Bar_Style {
		height = 44,
		pad_x  = 12,
		gap    = 8,
		bg     = {30, 30, 30, 255},
		border = {60, 60, 60, 255},
	}
	if clay.UI(clay.ID("root"))(
	{layout = {sizing = {clay.SizingGrow(), clay.SizingGrow()}, layoutDirection = .TopToBottom}},
	) {
		if clay.UI(clay.ID("appbar"))(widgets.app_bar_config(st)) {
			if clay.UI(clay.ID("item"))(
			{layout = {sizing = {clay.SizingFixed(40), clay.SizingFixed(20)}}},
			) {}
		}
	}
}

// The host opens the bar and draws into it: its children must be inside the bar's box, not
// siblings below it (a wrapper that opened the element would close it before the block runs).
@(test)
app_bar_children_are_inside_it :: proc(t: ^testing.T) {
	h := h_open(t, {300, 300})
	h_frame(h, appbar_build)
	bar, bar_ok := h_element(h, clay.ID("appbar"))
	item, item_ok := h_element(h, clay.ID("item"))
	if !testing.expect(t, bar_ok && item_ok) {return}
	testing.expect_value(t, bar.height, f32(44))
	testing.expect_value(t, item.x, f32(12)) // pad_x, left-aligned
	testing.expect_value(t, item.y, f32(12)) // vertically centred: (44 - 20) / 2
	testing.expect(t, item.y + item.height <= bar.y + bar.height, "item is below the bar")
}
