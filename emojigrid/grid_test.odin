package emojigrid

import "core:testing"
import "gui:widgets"

// cell 10, header 6, pad 2; width 44 -> 4 columns.
//   A "a" [0,5):  header y 2, rows y 8 (0..3) and 18 (4)        height 26
//   B ""  [5,7):  row y 28 (5, 6)                              height 10
//   C "c" [7,7):  empty, no header                             height 0
//   D "d" [7,16): header y 38, rows y 44, 54, 64 (15)          height 36
// content height 2 + 26 + 10 + 36 + 2 = 76
@(private = "file")
M :: Metrics{10, 6, 2}
@(private = "file")
W :: f32(44)
@(private = "file")
SECS := [?]Section{{"a", 0, 5}, {"", 5, 7}, {"c", 7, 7}, {"d", 7, 16}}

@(private = "file")
sel :: proc(selected: int, scroll: f32 = 0) -> State {
	return {scroll_y = scroll, hover = -1, selected = selected}
}

@(test)
columns_from_width :: proc(t: ^testing.T) {
	testing.expect_value(t, columns(M, 44), 4)
	testing.expect_value(t, columns(M, 43.9), 3)
	testing.expect_value(t, columns(M, 5), 1)
	testing.expect_value(t, columns({}, 100), 1)
}

@(test)
heights_and_section_positions :: proc(t: ^testing.T) {
	testing.expect_value(t, content_height(SECS[:], M, W), 76)
	testing.expect_value(t, section_y(SECS[:], M, W, 0), 2)
	testing.expect_value(t, section_y(SECS[:], M, W, 1), 28)
	testing.expect_value(t, section_y(SECS[:], M, W, 2), 38)
	testing.expect_value(t, section_y(SECS[:], M, W, 3), 38)
	testing.expect_value(t, max_scroll(SECS[:], M, W, 20), 56)
	testing.expect_value(t, max_scroll(SECS[:], M, W, 200), 0)
	// 2 columns: A 6+30, B 10, D 6+50
	testing.expect_value(t, content_height(SECS[:], M, 24), 106)
	testing.expect_value(t, section_y(SECS[:], M, 24, 3), 48)
	testing.expect_value(t, content_height({}, M, W), 4)
}

@(test)
rects_and_hit_testing :: proc(t: ^testing.T) {
	r, ok := item_rect(SECS[:], M, W, 4)
	testing.expect(t, ok)
	testing.expect_value(t, r, Rect{2, 18, 10, 10})
	r, _ = item_rect(SECS[:], M, W, 6)
	testing.expect_value(t, r, Rect{12, 28, 10, 10})
	r, _ = item_rect(SECS[:], M, W, 15)
	testing.expect_value(t, r, Rect{2, 64, 10, 10})
	r, _ = item_rect(SECS[:], M, 24, 15) // 2 columns: D row 4
	testing.expect_value(t, r, Rect{2, 94, 10, 10})
	_, ok = item_rect(SECS[:], M, W, 16)
	testing.expect(t, !ok)

	testing.expect_value(t, index_at(SECS[:], M, W, {3, 9}), 0)
	testing.expect_value(t, index_at(SECS[:], M, W, {41.9, 17.9}), 3)
	testing.expect_value(t, index_at(SECS[:], M, W, {3, 3}), -1) // header
	testing.expect_value(t, index_at(SECS[:], M, W, {1, 9}), -1) // left padding
	testing.expect_value(t, index_at(SECS[:], M, W, {43, 9}), -1) // right padding
	testing.expect_value(t, index_at(SECS[:], M, W, {12.5, 18.5}), -1) // empty cell of a short row
	testing.expect_value(t, index_at(SECS[:], M, W, {12.5, 30}), 6)
	testing.expect_value(t, index_at(SECS[:], M, W, {3, 40}), -1) // D header
	testing.expect_value(t, index_at(SECS[:], M, W, {3, 70}), 15)
	testing.expect_value(t, index_at(SECS[:], M, W, {3, 75}), -1) // bottom padding
	testing.expect_value(t, index_at(SECS[:], M, W, {3, -1}), -1)
}

@(private = "file")
collect :: proc(scroll, view_h: f32, width := W) -> (rows: [16]Row, n: int, first_y: f32) {
	it := visible_rows(SECS[:], M, width, scroll, view_h)
	first_y = it.y
	for row in next_row(&it) {
		rows[n] = row
		n += 1
	}
	return
}

@(test)
visible_rows_cover_the_viewport_only :: proc(t: ^testing.T) {
	rows, n, first := collect(0, 20)
	testing.expect_value(t, first, 2)
	testing.expect_value(t, n, 3)
	testing.expect_value(t, rows[0], Row{0, -1, 2, 6, 0, 0})
	testing.expect_value(t, rows[1], Row{0, 0, 8, 10, 0, 4})
	testing.expect_value(t, rows[2], Row{0, 1, 18, 10, 4, 5})

	// starts inside B, skips the empty C (no header), stops before y 50
	rows, n, first = collect(30, 20)
	testing.expect_value(t, first, 28)
	testing.expect_value(t, n, 3)
	testing.expect_value(t, rows[0], Row{1, 0, 28, 10, 5, 7})
	testing.expect_value(t, rows[1], Row{3, -1, 38, 6, 7, 7})
	testing.expect_value(t, rows[2], Row{3, 0, 44, 10, 7, 11})

	// header scrolled away: starts at D's first row
	rows, n, first = collect(47, 30)
	testing.expect_value(t, first, 44)
	testing.expect_value(t, n, 3)
	testing.expect_value(t, rows[2], Row{3, 2, 64, 10, 15, 16})

	// skips whole rows inside a section; ends at the last row
	rows, n, first = collect(56, 20, 24) // 2 columns: D rows at 54, 64, 74, 84, 94
	testing.expect_value(t, first, 54)
	testing.expect_value(t, n, 3)
	testing.expect_value(t, rows[0], Row{3, 0, 54, 10, 7, 9})
	rows, n, first = collect(90, 20, 24)
	testing.expect_value(t, first, 84)
	testing.expect_value(t, n, 2)
	testing.expect_value(t, rows[1], Row{3, 4, 94, 10, 15, 16})

	_, n, _ = collect(500, 20)
	testing.expect_value(t, n, 0)
}

@(test)
section_at_scroll_and_tab_jumps :: proc(t: ^testing.T) {
	testing.expect_value(t, section_at_scroll(SECS[:], M, W, 0), 0)
	testing.expect_value(t, section_at_scroll(SECS[:], M, W, 27), 1)
	testing.expect_value(t, section_at_scroll(SECS[:], M, W, 30), 1)
	testing.expect_value(t, section_at_scroll(SECS[:], M, W, 38), 3) // C is empty
	testing.expect_value(t, section_at_scroll(SECS[:], M, W, 56), 3)
	testing.expect_value(t, section_at_scroll({}, M, W, 0), -1)

	st := sel(-1)
	scroll_to_section(&st, SECS[:], M, W, 20, 3)
	testing.expect_value(t, st.scroll_y, 38)
	testing.expect_value(t, section_at_scroll(SECS[:], M, W, st.scroll_y), 3)
	scroll_to_section(&st, SECS[:], M, W, 50, 3) // clamped to max 26
	testing.expect_value(t, st.scroll_y, 26)
	scroll_to_section(&st, SECS[:], M, W, 20, 0)
	testing.expect_value(t, st.scroll_y, 0)
}

@(private = "file")
nav :: proc(st: ^State, keys: widgets.Keys, view_h: f32 = 200) -> int {
	navigate(st, SECS[:], M, W, view_h, keys)
	return st.selected
}

@(private = "file")
press :: proc(from: int, keys: widgets.Keys) -> int {
	st := sel(from)
	return nav(&st, keys)
}

@(test)
left_right_cross_sections :: proc(t: ^testing.T) {
	testing.expect_value(t, press(4, {.Right}), 5)
	testing.expect_value(t, press(5, {.Left}), 4)
	testing.expect_value(t, press(6, {.Right}), 7) // over the empty section
	testing.expect_value(t, press(7, {.Left}), 6)
	testing.expect_value(t, press(0, {.Left}), 0)
	testing.expect_value(t, press(15, {.Right}), 15)
}

@(test)
up_down_keep_the_column :: proc(t: ^testing.T) {
	testing.expect_value(t, press(1, {.Down}), 4) // short row: clamped to its last item
	testing.expect_value(t, press(4, {.Down}), 5) // into B, column 0
	testing.expect_value(t, press(3, {.Down}), 4)
	testing.expect_value(t, press(6, {.Down}), 8) // B col 1 -> D col 1
	testing.expect_value(t, press(8, {.Up}), 6)
	testing.expect_value(t, press(5, {.Up}), 4) // A's last row, column 0
	testing.expect_value(t, press(10, {.Up}), 6) // B has 2 items: column 3 -> 1
	testing.expect_value(t, press(13, {.Up}), 9)
	testing.expect_value(t, press(0, {.Up}), 0)
	testing.expect_value(t, press(14, {.Down}), 15) // short last row
	testing.expect_value(t, press(15, {.Down}), 15)
	testing.expect_value(t, press(11, {.Down}), 15)
}

@(test)
page_home_end :: proc(t: ^testing.T) {
	testing.expect_value(t, press(9, {.Home}), 0)
	testing.expect_value(t, press(2, {.End}), 15)
	st := sel(0)
	testing.expect_value(t, nav(&st, {.Page_Down}, 20), 5) // 2 rows: 0 -> 4 -> 5
	testing.expect_value(t, nav(&st, {.Page_Up}, 20), 0) // 5 -> 4 -> 0
	testing.expect_value(t, nav(&st, {.Page_Down}, 1000), 15)
}

@(test)
first_key_without_selection :: proc(t: ^testing.T) {
	st := sel(-1, 30) // B is the first visible item row
	testing.expect_value(t, nav(&st, {.Down}, 20), 5)
	st = sel(-1)
	testing.expect_value(t, nav(&st, {.Right}, 20), 0)
	st = sel(-1)
	testing.expect_value(t, nav(&st, {.End}, 20), 15)
	testing.expect_value(t, st.scroll_y, 56)
	st = sel(-1)
	testing.expect(t, !navigate(&st, SECS[:], M, W, 20, {.Enter, .Tab}))
	testing.expect_value(t, st.selected, -1)
	empty := [?]Section{{"x", 0, 0}}
	st = sel(-1)
	navigate(&st, empty[:], M, W, 20, {.Down})
	testing.expect_value(t, st.selected, -1)
}

@(test)
selection_scrolls_into_view :: proc(t: ^testing.T) {
	st := sel(6)
	nav(&st, {.Down}, 20) // 8: row 44..54, its header from 38
	testing.expect_value(t, st.selected, 8)
	testing.expect_value(t, st.scroll_y, 34)
	nav(&st, {.Up}, 20) // 6: row 28..38
	testing.expect_value(t, st.scroll_y, 28)
	nav(&st, {.Up}, 20) // 4: row 18..28
	testing.expect_value(t, st.scroll_y, 18)
	nav(&st, {.Up}, 20) // 0: first row, header and top padding shown
	testing.expect_value(t, st.scroll_y, 0)
	nav(&st, {.End}, 20) // last row: down to the bottom padding
	testing.expect_value(t, st.scroll_y, 56)
	nav(&st, {.Up}, 20) // 11: row 54..64, still visible
	testing.expect_value(t, st.scroll_y, 54)
	nav(&st, {.Home}, 20)
	testing.expect_value(t, st.scroll_y, 0)
}

@(test)
update_wheel_hover_click_enter :: proc(t: ^testing.T) {
	st := sel(-1)
	// the wheel only scrolls with the pointer over the grid; clamped
	update(&st, SECS[:], M, W, 20, {wheel_dy = -40})
	testing.expect_value(t, st.scroll_y, 0)
	update(&st, SECS[:], M, W, 20, {pointer_in = true, pointer = {100, 100}, wheel_dy = -1000})
	testing.expect_value(t, st.scroll_y, 56)
	update(&st, SECS[:], M, W, 20, {pointer_in = true, wheel_dy = 26})
	testing.expect_value(t, st.scroll_y, 30)
	update(&st, SECS[:], M, W, 20, {pointer_in = true, wheel_dy = 1000})
	testing.expect_value(t, st.scroll_y, 0)

	// hover from the pointer (view coordinates + scroll); moving selects
	picked := update(&st, SECS[:], M, W, 20, {pointer_in = true, pointer = {12.5, 9}})
	testing.expect_value(t, picked, -1)
	testing.expect_value(t, st.hover, 1)
	testing.expect_value(t, st.selected, -1)
	update(&st, SECS[:], M, W, 20, {pointer_in = true, pointer = {12.5, 9}, moved = true})
	testing.expect_value(t, st.selected, 1)
	picked = update(&st, SECS[:], M, W, 20, {pointer_in = true, pointer = {22.5, 9}, clicked = true})
	testing.expect_value(t, picked, 2)
	testing.expect_value(t, st.selected, 2)
	// pointer outside the view: no hover even if the content point exists
	update(&st, SECS[:], M, W, 20, {pointer_in = true, pointer = {12.5, 25}})
	testing.expect_value(t, st.hover, -1)
	// a click on a header picks nothing
	picked = update(&st, SECS[:], M, W, 20, {pointer_in = true, pointer = {3, 3}, clicked = true})
	testing.expect_value(t, picked, -1)
	// scrolled: content y = pointer y + scroll
	st.scroll_y = 30
	update(&st, SECS[:], M, W, 20, {pointer_in = true, pointer = {3, 0}})
	testing.expect_value(t, st.hover, 5)

	// Enter picks the selection (after this frame's navigation)
	st = sel(3)
	picked = update(&st, SECS[:], M, W, 20, {keys = {.Enter}})
	testing.expect_value(t, picked, 3)
	picked = update(&st, SECS[:], M, W, 20, {keys = {.Right, .Enter}})
	testing.expect_value(t, picked, 4)
	st = sel(-1)
	picked = update(&st, SECS[:], M, W, 20, {keys = {.Enter}})
	testing.expect_value(t, picked, -1)
}

@(test)
item_set_changes :: proc(t: ^testing.T) {
	// a selection outside the new sections is dropped
	st := sel(12, 40)
	few := [?]Section{{"", 0, 3}}
	update(&st, few[:], M, W, 20, {})
	testing.expect_value(t, st.selected, -1)
	testing.expect_value(t, st.scroll_y, 0) // clamped: content fits
	st = sel(12, 40)
	reset(&st)
	testing.expect_value(t, st, STATE_INIT)
	testing.expect_value(t, st.hover, -1)
}
