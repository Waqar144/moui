package testkit

import "core:testing"
import clay "deps:clay"
import "gui:widgets"

@(test)
test_panel_shadows :: proc(t: ^testing.T) {
	dark := widgets.theme_dark()
	ps := widgets.popup_style(&dark)
	ms := widgets.modal_style(&dark)
	plain := widgets.Popup_Style{bg = dark.bg_elevated, radius = 8}

	State :: struct {
		ps:    widgets.Popup_Style,
		ms:    widgets.Modal_Style,
		plain: widgets.Popup_Style,
	}
	st := State{ps, ms, plain}

	h := h_open(t, {400, 300})
	h.user = &st
	h.build = proc(h: ^H) {
		s := (^State)(h.user)
		if clay.UI(clay.ID("root"))({layout = {sizing = {clay.SizingGrow(), clay.SizingGrow()}}}) {
			if clay.UI(clay.ID("pop"))(
				widgets.popup_panel(
					s.ps,
					{sizing = {clay.SizingFixed(120), clay.SizingFixed(60)}},
					{attachTo = .Root, offset = {10, 10}, zIndex = 10},
				),
			) {}
			if clay.UI(clay.ID("mod"))(widgets.modal_panel(s.ms, 200, 8)) {}
			if clay.UI(clay.ID("plain"))(
				widgets.popup_panel(
					s.plain,
					{sizing = {clay.SizingFixed(100), clay.SizingFixed(40)}},
					{attachTo = .Root, offset = {200, 10}, zIndex = 10},
				),
			) {}
			l := widgets.draw_list_make()
			widgets.draw_shadow(l, 0, 0, 80, 30, 6, 12, 4, {0, 0, 0, 80})
			if clay.UI(clay.ID("custom"))(
				{layout = {sizing = {clay.SizingFixed(80), clay.SizingFixed(30)}}, custom = widgets.draw_list_custom(l)},
			) {}
		}
	}
	h_frame(h)

	testing.expect_value(t, len(h.shadows), 3)
	// Non-floating elements render first: modal_panel, custom draw_list, then floating popup_panel.
	testing.expect_value(t, h.shadows[0].radius, dark.radius_lg)
	testing.expect_value(t, h.shadows[0].blur, dark.shadow_blur)
	testing.expect_value(t, h.shadows[0].offset_y, dark.shadow_offset_y)
	testing.expect_value(t, h.shadows[1].radius, f32(6))
	testing.expect_value(t, h.shadows[1].blur, f32(12))
	testing.expect_value(t, h.shadows[2].radius, dark.radius_md)
	testing.expect_value(t, h.shadows[2].blur, dark.shadow_blur)
	testing.expect_value(t, h.shadows[2].offset_y, dark.shadow_offset_y)
}
