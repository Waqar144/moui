package emojigrid

import "core:testing"
import "gui:widgets"
import clay "deps:clay"

// The only test using Clay (its context is global): one grid at the screen origin.
@(private = "file")
clay_measure :: proc "c" (
	text: clay.StringSlice,
	config: ^clay.TextElementConfig,
	userData: rawptr,
) -> clay.Dimensions {
	return {width = f32(text.length) * 4, height = f32(config.fontSize)}
}

@(private = "file")
clay_errors: int

@(private = "file")
clay_error :: proc "c" (e: clay.ErrorData) {
	clay_errors += 1
}

@(private = "file")
frame :: proc(
	st: ^State,
	items: []string,
	secs: []Section,
	style: ^Style,
	inp: ^widgets.Input,
	keys: widgets.Keys = {},
) -> (
	picked, hovered: int,
) {
	clay.SetPointerState(inp.mouse, inp.mouse_down)
	clay.BeginLayout()
	picked, hovered = grid("grid", st, items, secs, style, inp, keys, 44, 20)
	clay.EndLayout(0)
	return
}

@(test)
grid_lays_out_visible_rows_and_reads_the_pointer :: proc(t: ^testing.T) {
	clay.SetMaxElementCount(256)
	mem := make([]byte, int(clay.MinMemorySize()))
	defer delete(mem)
	arena := clay.CreateArenaWithCapacityAndMemory(uint(len(mem)), raw_data(mem))
	clay.Initialize(arena, {200, 200}, {handler = clay_error})
	clay.SetMeasureTextFunction(clay_measure, nil)

	items: [16]string
	for &s in items {s = "ab"}
	secs := [?]Section{{"a", 0, 5}, {"", 5, 7}, {"c", 7, 7}, {"d", 7, 16}}
	style := Style {
		metrics     = {10, 6, 2},
		item_size   = 8,
		header_size = 6,
	}
	st := STATE_INIT
	st.scroll_y = 30
	inp := widgets.Input {
		mouse = {-50, -50},
	}

	frame(&st, items[:], secs[:], &style, &inp)
	// B's row (content y 28) is 2 px above the viewport; A is not laid out
	el := clay.GetElementData(cell_id("grid", 5))
	testing.expect(t, el.found)
	testing.expect_value(t, el.boundingBox, clay.BoundingBox{2, -2, 10, 10})
	el = clay.GetElementData(cell_id("grid", 7)) // D's first row at content y 44
	testing.expect_value(t, el.boundingBox, clay.BoundingBox{2, 14, 10, 10})
	testing.expect(t, !clay.GetElementData(cell_id("grid", 0)).found)
	testing.expect(t, !clay.GetElementData(cell_id("grid", 11)).found)

	// pointer over item 6 (view x 13, content y 35); click picks it
	inp.mouse, inp.mouse_moved, inp.clicked = {13, 5}, true, true
	picked, hovered := frame(&st, items[:], secs[:], &style, &inp)
	testing.expect_value(t, hovered, 6)
	testing.expect_value(t, picked, 6)
	testing.expect_value(t, st.selected, 6)

	// wheel over the grid scrolls (40 px per unit by default, clamped to 56)
	inp.mouse_moved, inp.clicked, inp.wheel = false, false, {0, -1}
	frame(&st, items[:], secs[:], &style, &inp)
	testing.expect_value(t, st.scroll_y, 56)
	testing.expect(t, clay.GetElementData(cell_id("grid", 15)).found)

	// keys: Home scrolls to the top and Enter picks
	inp.wheel = {}
	picked, _ = frame(&st, items[:], secs[:], &style, &inp, {.Home, .Enter})
	testing.expect_value(t, picked, 0)
	testing.expect_value(t, st.scroll_y, 0)

	testing.expect_value(t, clay_errors, 0)
}
