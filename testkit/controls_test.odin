package testkit

import "core:testing"
import clay "deps:clay"
import "gui:widgets"

@(test)
test_toggle_switch :: proc(t: ^testing.T) {
	State :: struct {
		on:      bool,
		enabled: bool,
		toggles: int,
		st:      widgets.Toggle_Style,
	}
	dark := widgets.theme_dark()
	s := State{on = false, enabled = true, st = widgets.toggle_style(&dark)}

	h := h_open(t, {300, 200})
	h.user = &s
	h.build = proc(h: ^H) {
		s := (^State)(h.user)
		if clay.UI(clay.ID("root"))({layout = {sizing = {clay.SizingGrow(), clay.SizingGrow()}}}) {
			if toggled, _ := widgets.toggle_switch(s.st, &h.inp, clay.ID("tog"), s.on, s.enabled); toggled {
				s.on = !s.on
				s.toggles += 1
			}
		}
	}
	h_frame(h)

	testing.expect(t, h_click(h, clay.ID("tog")))
	testing.expect(t, s.on, "first click should turn toggle on")
	testing.expect_value(t, s.toggles, 1)

	testing.expect(t, h_click(h, clay.ID("tog")))
	testing.expect(t, !s.on, "second click should turn toggle off")
	testing.expect_value(t, s.toggles, 2)

	// Disabled toggle ignores clicks.
	s.enabled = false
	h_frame(h)
	testing.expect(t, h_click(h, clay.ID("tog")))
	testing.expect(t, !s.on, "disabled toggle should stay off")
	testing.expect_value(t, s.toggles, 2)
}

@(test)
test_segmented_control :: proc(t: ^testing.T) {
	State :: struct {
		selected: int,
		changes:  int,
		st:       widgets.Segmented_Style,
	}
	dark := widgets.theme_dark()
	font := widgets.Text_Font{id = 0, size = 13, line_h = 18}
	s := State{selected = 0, st = widgets.segmented_style(&dark, font)}

	h := h_open(t, {400, 200})
	h.user = &s
	h.build = proc(h: ^H) {
		s := (^State)(h.user)
		labels := []string{"Dark", "Light", "System"}
		if clay.UI(clay.ID("root"))({layout = {sizing = {clay.SizingGrow(), clay.SizingGrow()}}}) {
			if next, changed, _ := widgets.segmented_control(s.st, &h.inp, "mode", labels, s.selected); changed {
				s.selected = next
				s.changes += 1
			}
		}
	}
	h_frame(h)

	testing.expect(t, h_click(h, clay.ID("mode", 2)))
	testing.expect_value(t, s.selected, 1)
	testing.expect_value(t, s.changes, 1)

	// Clicking already-selected segment does not report change.
	testing.expect(t, h_click(h, clay.ID("mode", 2)))
	testing.expect_value(t, s.selected, 1)
	testing.expect_value(t, s.changes, 1)

	testing.expect(t, h_click(h, clay.ID("mode", 3)))
	testing.expect_value(t, s.selected, 2)
	testing.expect_value(t, s.changes, 2)
}

@(test)
test_popup_button :: proc(t: ^testing.T) {
	State :: struct {
		open:   bool,
		clicks: int,
		st:     widgets.Popup_Button_Style,
	}
	dark := widgets.theme_dark()
	font := widgets.Text_Font{id = 0, size = 13, line_h = 18}
	s := State{st = widgets.popup_button_style(&dark, font, font)}

	h := h_open(t, {400, 200})
	h.user = &s
	h.build = proc(h: ^H) {
		s := (^State)(h.user)
		if clay.UI(clay.ID("root"))({layout = {sizing = {clay.SizingGrow(), clay.SizingGrow()}}}) {
			if clicked, _ := widgets.popup_button(s.st, &h.inp, clay.ID("pop"), "Chime", "v", s.open); clicked {
				s.open = !s.open
				s.clicks += 1
			}
		}
	}
	h_frame(h)
	testing.expect(t, h_has_text(h, "Chime"), "shows the chosen option")
	box, _ := h_element(h, clay.ID("pop"))
	testing.expect_value(t, box.height, f32(widgets.CONTROL_H))

	testing.expect(t, h_click(h, clay.ID("pop")))
	testing.expect(t, s.open && s.clicks == 1, "a click asks to open the menu")
	testing.expect(t, h_click(h, clay.ID("pop")))
	testing.expect(t, !s.open && s.clicks == 2, "a second click asks to close it")
}

@(test)
test_slider :: proc(t: ^testing.T) {
	State :: struct {
		value:   f32,
		changes: int,
		st:      widgets.Slider_Style,
	}
	dark := widgets.theme_dark()
	s := State{value = 0.5, st = widgets.slider_style(&dark)}

	h := h_open(t, {400, 200})
	h.user = &s
	h.build = proc(h: ^H) {
		s := (^State)(h.user)
		if clay.UI(clay.ID("root"))({layout = {sizing = {clay.SizingGrow(), clay.SizingGrow()}}}) {
			if next, changed, _ := widgets.slider(s.st, &h.inp, clay.ID("vol"), s.value, clay.SizingFixed(218)); changed {
				s.value = next
				s.changes += 1
			}
		}
	}
	h_frame(h)
	h_frame(h) // the slider maps the pointer through the previous frame's box
	box, ok := h_element(h, clay.ID("vol"))
	testing.expect(t, ok)

	// Pressing at the centre leaves 0.5; at the left end goes to 0; past the right end to 1.
	h_click_at(h, {box.x + box.width / 2, box.y + box.height / 2})
	testing.expect_value(t, s.changes, 0)
	h_click_at(h, {box.x + 2, box.y + box.height / 2})
	testing.expect_value(t, s.value, f32(0))
	h_drag(h, {box.x + 2, box.y + box.height / 2}, {box.x + box.width - 1, box.y + box.height / 2})
	testing.expect_value(t, s.value, f32(1))

	// A press elsewhere does nothing.
	n := s.changes
	h_click_at(h, {box.x + box.width / 2, box.y + 100})
	testing.expect_value(t, s.changes, n)
}

@(test)
test_button_icon :: proc(t: ^testing.T) {
	State :: struct {
		enabled: bool,
		clicks:  int,
		st:      widgets.Button_Style,
	}
	dark := widgets.theme_dark()
	font := widgets.Text_Font {
		id     = 0,
		size   = 13,
		line_h = 18,
	}
	s := State {
		enabled = true,
		st      = widgets.button_style(&dark, font),
	}
	s.st.icon_font, s.st.icon_gap = font, 6

	h := h_open(t, {400, 200})
	h.user = &s
	h.build = proc(h: ^H) {
		s := (^State)(h.user)
		if clay.UI(clay.ID("root"))({layout = {sizing = {clay.SizingGrow(), clay.SizingGrow()}}}) {
			clicked, _ := widgets.button(s.st, &h.inp, clay.ID("btn"), "Open", enabled = s.enabled, icon = "+")
			if clicked {s.clicks += 1}
			widgets.button(s.st, &h.inp, clay.ID("plain"), "Open")
		}
	}
	h_frame(h)
	testing.expect(t, h_has_text(h, "+"), "shows the icon")
	btn, _ := h_element(h, clay.ID("btn"))
	plain, _ := h_element(h, clay.ID("plain"))
	testing.expect(t, btn.width > plain.width + 6, "the icon and the gap widen the button")

	testing.expect(t, h_click(h, clay.ID("btn")))
	testing.expect_value(t, s.clicks, 1)
	s.enabled = false
	h_frame(h)
	testing.expect(t, h_click(h, clay.ID("btn")))
	testing.expect_value(t, s.clicks, 1)
}
