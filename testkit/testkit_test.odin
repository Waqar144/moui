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

EDIT_LINES :: "l1\nl2\nl3\nl4\nl5\nl6\nl7\nl8\nl9\nl10\nl11\nl12"
EDIT_LINE_H :: 20

Edits_State :: struct {
	edits: [2]widgets.Text_Edit,
	shown: int,
}

// One of two multi-line edits, both under the id "edit" (like a chat composer per session).
@(private = "file")
build_edits :: proc(h: ^H) {
	s := (^Edits_State)(h.user)
	st := widgets.Text_Edit_Style {
		font = {id = 0, size = 14, line_h = EDIT_LINE_H},
		text = {255, 255, 255, 255},
		scrollbar = {thumb = {200, 0, 0, 200}, thumb_hot = {0, 200, 0, 200}, width = 6, min_len = 24, margin = 2, offset_x = 7},
	}
	te := &s.edits[s.shown]
	widgets.te_mouse(te, &h.inp)
	widgets.te_handle_input(te, &h.inp)
	if clay.UI(clay.ID("root"))({layout = {sizing = {clay.SizingFixed(200), clay.SizingFit()}}}) {
		widgets.text_edit_view(&st, te, "edit", true, "")
	}
}

// The wheel scrolls a multi-line edit; it stays there until the caret or the text changes.
@(test)
wheel_scrolls_a_multiline_edit :: proc(t: ^testing.T) {
	s: Edits_State
	s.edits = {{multiline = true}, {multiline = true}}
	defer for &te in s.edits {widgets.te_destroy(&te)}
	for &te in s.edits {widgets.te_set(&te, EDIT_LINES)}
	h := h_open(t)
	h.user = &s
	h_frame(h, build_edits)
	h_frame(h)
	te := &s.edits[0]
	edit := clay.ID("edit")
	bottom := f32(12 - widgets.TEXT_EDIT_MAX_LINES) * EDIT_LINE_H
	testing.expect_value(t, te.scroll_y, bottom) // the caret is on the last line

	h_wheel(h, 3, edit) // 10 px per unit
	testing.expect_value(t, te.scroll_y, bottom - 30)
	h_frame(h)
	testing.expect_value(t, te.scroll_y, bottom - 30)
	h_wheel(h, 100, edit) // clamped
	h_frame(h)
	testing.expect_value(t, te.scroll_y, 0)
	testing.expect(t, h_has_text(h, "l1") && !h_has_text(h, "l12"), "first lines drawn")

	// clicks hit the lines as scrolled
	box, _ := h_element(h, edit)
	h_wheel(h, -2, edit)
	h_click_at(h, {box.x + 1, box.y + 5}) // 25 px into the text: second line
	testing.expect_value(t, widgets.te_caret(te), 3)
	testing.expect_value(t, te.scroll_y, 20)

	// another edit under the same id has its own position
	s.shown = 1
	h_frame(h)
	h_frame(h)
	testing.expect_value(t, s.edits[1].scroll_y, bottom)
	s.shown = 0
	h_frame(h)
	h_frame(h)
	testing.expect_value(t, te.scroll_y, 20)

	// typing and caret keys show the caret again (also when it cannot move), copying does not
	h_key(h, .End, ctrl = true)
	testing.expect_value(t, te.scroll_y, bottom)
	h_wheel(h, 100, edit)
	h_key(h, .C, ctrl = true)
	testing.expect_value(t, te.scroll_y, 0)
	h_key(h, .End, ctrl = true)
	testing.expect_value(t, te.scroll_y, bottom)
	h_wheel(h, 100, edit)
	h_type(h, "x")
	testing.expect_value(t, te.scroll_y, bottom)

	// less text: nothing left to scroll
	widgets.te_set(te, "one")
	h_frame(h)
	h_wheel(h, -5, edit)
	h_frame(h)
	testing.expect_value(t, te.scroll_y, 0)
}

// The thumb of the edit's scrollbar: position, fade, and dragging it (which leaves the caret alone).
@(test)
scrollbar_of_a_multiline_edit :: proc(t: ^testing.T) {
	s: Edits_State
	s.edits[0] = {multiline = true}
	te := &s.edits[0]
	defer widgets.te_destroy(te)
	widgets.te_set(te, "one")
	h := h_open(t)
	h.user = &s
	h.time = 100
	h_frame(h, build_edits)
	edit := clay.ID("edit")
	h_move(h, {50, 5})
	h_frame(h)
	testing.expect(t, !te.bar.laid_out, "one line: no thumb")
	_, waits := widgets.scrollbar_next_wake(&te.bar, h.time)
	testing.expect(t, !waits && !widgets.scrollbar_busy(&te.bar, h.time), "and nothing to wait for")

	widgets.te_set(te, EDIT_LINES)
	h_move(h, {500, 500})
	h_frame(h)
	box, _ := h_element(h, edit)
	thumb :: proc(h: ^H, te: ^widgets.Text_Edit) -> clay.BoundingBox {
		for r in h.rects {if r.box.width == 6 {return r.box}}
		return {}
	}
	// 160 of 240 px shown: 2/3 of the 156 px track, at its end; right of the text
	b := thumb(h, te)
	testing.expect_value(t, b, clay.BoundingBox{box.x + box.width + 1, box.y + 54, 6, 104})

	// fades out, waking once for it
	at, ok := widgets.scrollbar_next_wake(&te.bar, h.time)
	testing.expect(t, ok && at > h.time && at <= h.time + widgets.SCROLLBAR_HOLD_S, "wakes for the fade")
	h.time = at + widgets.SCROLLBAR_FADE_S / 2
	h_frame(h)
	testing.expect(t, widgets.scrollbar_busy(&te.bar, h.time), "fading")
	h.time = at + 1
	h_frame(h)
	_, ok = widgets.scrollbar_next_wake(&te.bar, h.time)
	testing.expect(t, !ok && !widgets.scrollbar_busy(&te.bar, h.time), "idle once faded")
	testing.expect_value(t, widgets.scrollbar_opacity(&te.bar, h.time), 0)
	h_move(h, {50, 50})
	testing.expect_value(t, widgets.scrollbar_opacity(&te.bar, h.time), 1) // back when the pointer moves over the text

	// dragged half its way up, then past the top
	caret := widgets.te_caret(te)
	h_drag(h, {b.x + 3, b.y + 50}, {b.x + 3, b.y + 24})
	testing.expect_value(t, te.scroll_y, 40)
	h_drag(h, {b.x + 3, b.y + 24}, {20, -300}) // over the text: no selection
	testing.expect_value(t, te.scroll_y, 0)
	testing.expect_value(t, widgets.te_caret(te), caret)
	testing.expect(t, !widgets.te_has_selection(te) && !te.bar.dragging)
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
