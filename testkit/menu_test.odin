package testkit

import "core:testing"
import "gui:widgets"
import clay "deps:clay"

MENU_HOVER :: clay.Color{40, 40, 40, 255}

@(private = "file")
menu_build :: proc(h: ^H) {
	st := widgets.Menu_Style {
		popup = {bg = {20, 20, 20, 255}, border = {50, 50, 50, 255}, radius = 6},
		width = 180,
		padding = 6,
		item_h = 30,
		item_pad_x = 10,
		font = {id = 0, size = 14, line_h = 18},
		text = {255, 255, 255, 255},
		danger = {255, 0, 0, 255},
		disabled = {100, 100, 100, 255},
		hover_bg = MENU_HOVER,
		item_radius = 4,
		z = 20,
	}
	if clay.UI(clay.ID("root"))({layout = {sizing = {clay.SizingGrow(), clay.SizingGrow()}}}) {
		if clay.UI(clay.ID("menu"))(widgets.menu_at(st, {10, 10})) {
			widgets.menu_item(st, &h.inp, clay.ID("item1"), "One")
			widgets.menu_item(st, &h.inp, clay.ID("item2"), "Two")
			widgets.menu_item(st, &h.inp, clay.ID("item3"), "Three")
		}
	}
}

// Hovering an item highlights exactly that item: menu_item must ask about its own id, not the
// panel's (which is hovered whenever the pointer is anywhere over the menu).
@(test)
menu_hover_highlights_one_item :: proc(t: ^testing.T) {
	h := h_open(t, {300, 300})
	h_frame(h, menu_build)
	h_frame(h)
	h_move(h, {50, 60}) // the middle item: y 46..76
	hovered := 0
	for r in h.rects {
		if r.color == MENU_HOVER {hovered += 1}
	}
	testing.expect_value(t, hovered, 1)
}
