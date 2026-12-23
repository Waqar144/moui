package testkit

import "core:strings"
import "core:testing"
import "gui:widgets"
import clay "deps:clay"

@(private = "file")
FONT :: widgets.Text_Font{id = 0, size = 13, line_h = 18}

@(test)
toast_shows_wraps_and_goes :: proc(t: ^testing.T) {
	State :: struct {
		toast: widgets.Toast,
		st:    widgets.Toast_Style,
	}
	dark := widgets.theme_dark()
	s := State{st = widgets.toast_style(&dark, FONT)}
	h := h_open(t, {300, 400})
	h.user = &s
	h_frame(h, proc(h: ^H) {
		s := (^State)(h.user)
		widgets.toast_view(s.st, &s.toast, &h.inp, clay.ID("toast"), .RightTop, {-12, 40})
	})
	testing.expect_value(t, len(h.rects), 0)

	widgets.toast_show(&s.toast, h.time, "Saved")
	h_frame(h)
	testing.expect(t, h_has_text(h, "Saved"))
	one_line, _ := h_element(h, clay.ID("toast"))
	testing.expect_value(t, one_line.x + one_line.width, 288)
	testing.expect_value(t, one_line.y, 40)

	// A long text wraps inside the window, with the margin on both sides.
	widgets.toast_show(&s.toast, h.time, "A text that is a good deal wider than this small window is")
	h_frame(h)
	box, _ := h_element(h, clay.ID("toast"))
	testing.expect(t, box.x >= 12 && box.x + box.width <= 288, "inside the margins")
	testing.expect(t, box.height > one_line.height, "wrapped")
	for x in h.texts {
		testing.expect(t, x.box.x >= box.x && x.box.x + x.box.width <= box.x + box.width, "text inside the toast")
	}

	h.time += widgets.TOAST_SECONDS
	h_frame(h)
	testing.expect_value(t, len(h.texts), 0)
	testing.expect(t, !widgets.toast_visible(&s.toast, h.time))
}

@(test)
toast_text_fades_and_cuts_at_a_rune :: proc(t: ^testing.T) {
	toast: widgets.Toast
	_, opacity := widgets.toast_text(&toast, 0)
	testing.expect_value(t, opacity, 0)
	widgets.toast_show(&toast, 10, "hi", 3)
	text: string
	text, opacity = widgets.toast_text(&toast, 11)
	testing.expect(t, text == "hi" && opacity == 1)
	_, opacity = widgets.toast_text(&toast, 12.5)
	testing.expect_value(t, opacity, 0.5)
	_, opacity = widgets.toast_text(&toast, 13)
	testing.expect_value(t, opacity, 0)

	long := strings.repeat("é", widgets.TOAST_MAX) // 2 bytes each, after 1: the limit is inside a rune
	defer delete(long)
	odd := strings.concatenate({"x", long})
	defer delete(odd)
	widgets.toast_show(&toast, 0, odd)
	text, _ = widgets.toast_text(&toast, 0)
	testing.expect_value(t, len(text), widgets.TOAST_MAX - 1)
	testing.expect(t, strings.has_prefix(odd, text))
}

@(test)
tooltip_sides :: proc(t: ^testing.T) {
	State :: struct {
		side: widgets.Tooltip_Side,
		st:   widgets.Tooltip_Style,
	}
	dark := widgets.theme_dark()
	s := State{st = widgets.tooltip_style(&dark, FONT)}
	h := h_open(t, {400, 300})
	h.user = &s
	h.build = proc(h: ^H) {
		s := (^State)(h.user)
		if clay.UI(clay.ID("root"))({layout = {padding = clay.PaddingAll(150)}}) {
			if clay.UI(clay.ID("anchor"))({layout = {sizing = {clay.SizingFixed(40), clay.SizingFixed(40)}}}) {
				widgets.tooltip(s.st, "Name", "hint", s.side)
			}
		}
	}
	for side in widgets.Tooltip_Side {
		s.side = side
		h_frame(h)
		name, ok := h_find_text(h, "Name")
		hint, has_hint := h_find_text(h, "hint")
		if !testing.expect(t, ok && has_hint && len(h.rects) == 1) {return}
		testing.expect(t, hint.y > name.y, "the hint is below")
		a, _ := h_element(h, clay.ID("anchor"))
		box := h.rects[0].box
		switch side {
		case .Above:
			testing.expect_value(t, box.y + box.height, a.y - s.st.gap)
			testing.expect_value(t, box.x + box.width / 2, a.x + a.width / 2)
		case .Above_End:
			testing.expect_value(t, box.y + box.height, a.y - s.st.gap)
			testing.expect_value(t, box.x + box.width, a.x + a.width)
		case .Right:
			testing.expect_value(t, box.x, a.x + a.width + s.st.gap)
			testing.expect_value(t, box.y + box.height / 2, a.y + a.height / 2)
		}
	}
}
