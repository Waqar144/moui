package testkit

import "core:fmt"
import "core:os"
import "core:testing"
import "gui:widgets"
import clay "deps:clay"

// These tests share Clay's global context: build.py runs this package single-threaded.

LIST_LINES :: 10

State :: struct {
	clicks:     int,
	field:      widgets.Text_Edit,
	down_seen:  int,
	last_mouse: [2]f32,
}

// Two texts, an OK button, and a 50 px high scroll list of 10 lines (12.5 px each).
@(private = "file")
build_ui :: proc(h: ^H) {
	s := (^State)(h.user)
	st := widgets.Button_Style {
		font   = {id = 0, size = 14, line_h = 18},
		fg     = {255, 255, 255, 255},
		bg     = {10, 20, 30, 255},
		height = 28,
		pad_x  = 10,
	}
	if h.inp.mouse_down {
		s.down_seen += 1
		s.last_mouse = h.inp.mouse
	}
	widgets.te_handle_input(&s.field, &h.inp)
	root := clay.ElementDeclaration {
		layout = {sizing = {clay.SizingGrow(), clay.SizingGrow()}, layoutDirection = .TopToBottom},
	}
	if clay.UI(clay.ID("root"))(root) {
		clay.Text("hello", {fontSize = 14})
		clay.Text("wörld", {fontSize = 20})
		if clicked, _ := widgets.button(st, &h.inp, clay.ID("ok"), "OK"); clicked {s.clicks += 1}
		// GetScrollOffset must be evaluated inside the open element: keep the declaration in the call.
		if clay.UI(clay.ID("list"))(
			{
				layout = {sizing = {clay.SizingFixed(100), clay.SizingFixed(50)}, layoutDirection = .TopToBottom},
				clip = {vertical = true, childOffset = clay.GetScrollOffset()},
			},
		) {
			for i in 0 ..< LIST_LINES {
				clay.Text(fmt.tprintf("line %d", i), {fontSize = 10})
			}
		}
	}
}

@(test)
measurer_is_deterministic :: proc(t: ^testing.T) {
	h := h_open(t)
	testing.expect_value(t, measure(0, 14, "hello"), 35)
	testing.expect_value(t, measure(3, 20, "wörld"), 50) // runes, not bytes
	testing.expect_value(t, widgets.measure_string(0, 10, "abcd"), 20) // installed for widgets
	testing.expect_value(t, line_height(16), 20)
	_ = h
}

@(test)
frame_records_texts_and_boxes :: proc(t: ^testing.T) {
	s: State
	h := h_open(t)
	h.user = &s
	h_frame(h, build_ui)
	texts := h_texts(h)
	testing.expect(t, len(texts) >= 12, "hello, wörld, OK and 10 lines")
	testing.expect_value(t, texts[0], "hello")
	testing.expect_value(t, texts[1], "wörld")
	box, ok := h_find_text(h, "hello")
	testing.expect(t, ok)
	testing.expect_value(t, box.width, 35) // 5 runes * 14 * 0.5
	testing.expect_value(t, box.height, 17.5)
	wbox, _ := h_find_text(h, "wörld")
	testing.expect_value(t, wbox.y, box.y + box.height) // laid out below
	testing.expect_value(t, wbox.width, 50)
	testing.expect(t, h_has_text(h, "OK"))
	testing.expect(t, !h_has_text(h, "nope"))
	list, found := h_element(h, clay.ID("list"))
	testing.expect(t, found)
	testing.expect_value(t, list.height, 50)
	_, found = h_element(h, clay.ID("missing"))
	testing.expect(t, !found)
	testing.expect(t, len(h.rects) > 0, "the button background")
}

@(test)
clicks :: proc(t: ^testing.T) {
	s: State
	h := h_open(t)
	h.user = &s
	h_frame(h, build_ui)
	testing.expect(t, h_click_text(h, "OK"))
	testing.expect_value(t, s.clicks, 1)
	testing.expect(t, h_click(h, clay.ID("ok")))
	testing.expect_value(t, s.clicks, 2)
	box, _ := h_element(h, clay.ID("ok"))
	h_click_at(h, {box.x + 1, box.y + 1})
	testing.expect_value(t, s.clicks, 3)
	h_click_at(h, {700, 500}) // empty space
	testing.expect_value(t, s.clicks, 3)
}

@(test)
wheel_scrolls_the_list :: proc(t: ^testing.T) {
	s: State
	h := h_open(t)
	h.user = &s
	h_frame(h, build_ui)
	before, ok := h_find_text(h, "line 3")
	testing.expect(t, ok)
	testing.expect_value(t, h_scroll(h, clay.ID("list")).contentDimensions.height, 125)
	testing.expect(t, h_wheel(h, -2, clay.ID("list"))) // 10 px per unit
	h_frame(h)
	testing.expect_value(t, h_scroll(h, clay.ID("list")).scrollPosition.y, -20)
	after, _ := h_find_text(h, "line 3")
	testing.expect_value(t, after.y, before.y - 20)
	h_wheel(h, 50, [2]f32{10, 10}) // outside the list: no effect
	testing.expect_value(t, h_scroll(h, clay.ID("list")).scrollPosition.y, -20)
	h_wheel(h, -50, clay.ID("list")) // clamped to content - viewport
	h_frame(h)
	testing.expect_value(t, h_scroll(h, clay.ID("list")).scrollPosition.y, -75)
}

@(test)
typing_and_keys :: proc(t: ^testing.T) {
	s: State
	h := h_open(t)
	h.user = &s
	h_frame(h, build_ui)
	s.field.id = "f"
	h_type(h, "héllo wörld, this is longer than one frame")
	testing.expect_value(t, widgets.te_text(&s.field), "héllo wörld, this is longer than one frame")
	h_key(h, .Backspace)
	h_key(h, .Backspace, ctrl = true) // a word
	testing.expect_value(t, widgets.te_text(&s.field), "héllo wörld, this is longer than one ")
	h_key(h, .A, ctrl = true)
	h_type(h, "x")
	testing.expect_value(t, widgets.te_text(&s.field), "x")
	widgets.te_destroy(&s.field)
}

@(test)
drag_runs_press_moves_release :: proc(t: ^testing.T) {
	s: State
	h := h_open(t)
	h.user = &s
	h_frame(h, build_ui)
	h_drag(h, {10, 300}, {110, 340})
	testing.expect_value(t, s.down_seen, 5) // press + 4 moves
	testing.expect_value(t, s.last_mouse, [2]f32{110, 340})
	testing.expect_value(t, h.mouse, [2]f32{110, 340})
	testing.expect(t, !h.inp.mouse_down, "released")
}

@(test)
line_diff_is_compact :: proc(t: ^testing.T) {
	testing.expect_value(t, line_diff("a\nb\n", "a\nb"), "")
	testing.expect_value(t, line_diff("a\nb\nc", "a\nX\nc"), "  line 2:\n    want: b\n    got:  X\n")
	testing.expect_value(t, line_diff("a", "a\nb"), "  line 2:\n    want: <missing>\n    got:  b\n")
	many_w, many_g: [dynamic]u8
	many_w.allocator, many_g.allocator = context.temp_allocator, context.temp_allocator
	for _ in 0 ..< 8 {
		append(&many_w, "w\n")
		append(&many_g, "g\n")
	}
	d := line_diff(string(many_w[:]), string(many_g[:]))
	testing.expect(t, len(d) < 300 && contains(d, "line 5:") && !contains(d, "line 6:") && contains(d, "and 3 more"), d)
}

@(private = "file")
contains :: proc(s, sub: string) -> bool {
	for i in 0 ..= len(s) - len(sub) {
		if s[i:i + len(sub)] == sub {return true}
	}
	return false
}

@(test)
golden_round_trip :: proc(t: ^testing.T) {
	path :: "build/testkit_golden_test.txt"
	_ = os.make_directory_all("build")
	defer os.remove(path)
	testing.expect_value(t, os.write_entire_file(path, "one\ntwo\n"), nil)
	expect_golden(t, "one\ntwo", path) // trailing newline is ignored
	expect_golden(t, "one\ntwo\n", path)
}
