package widgets

import "core:testing"
import clay "deps:clay"

@(test)
test_theme_presets :: proc(t: ^testing.T) {
	dark := theme_dark()
	light := theme_light()

	testing.expect(t, dark.bg != light.bg, "dark and light backgrounds should differ")
	testing.expect(t, dark.text != light.text, "dark and light text colors should differ")
	testing.expect(t, dark.bg.r < dark.text.r, "dark theme text should be brighter than bg")
	testing.expect(t, light.bg.r > light.text.r, "light theme bg should be brighter than text")
	testing.expect(t, dark.accent.a == 255 && light.accent.a == 255, "accents should be opaque")
	testing.expect(t, dark.shadow_blur > 0 && dark.shadow_color.a > 0, "dark theme should define shadow")
	testing.expect(t, light.shadow_blur > 0 && light.shadow_color.a > 0, "light theme should define shadow")
	testing.expect(t, dark.radius_sm < dark.radius_md && dark.radius_md < dark.radius_lg, "radii should increase")
	testing.expect(t, dark.control_h > 0 && light.control_h > 0, "control height should be positive")
}

@(test)
test_theme_style_builders :: proc(t: ^testing.T) {
	dark := theme_dark()
	font := Text_Font{id = 0, size = 14, line_h = 20}
	icon_font := Text_Font{id = 1, size = 14, line_h = 20}

	btn := button_style(&dark, font)
	testing.expect_value(t, btn.bg, dark.control)
	testing.expect_value(t, btn.bg_hover, dark.control_hover)
	testing.expect_value(t, btn.fg, dark.text)
	testing.expect_value(t, btn.border_w, u16(0)) // dark: no edge
	testing.expect_value(t, btn.radius, dark.radius_sm)
	testing.expect_value(t, btn.height, f32(CONTROL_H))
	light := theme_light()
	lbtn := button_style(&light, font)
	testing.expect_value(t, lbtn.border, light.control_edge)
	testing.expect_value(t, lbtn.border_w, u16(1)) // light: a hairline edge on white

	pri := button_style(&dark, font, primary = true)
	testing.expect_value(t, pri.bg, dark.accent)
	testing.expect_value(t, pri.bg_hover, dark.accent_hover)
	testing.expect_value(t, pri.bg_press, dark.accent_press)
	testing.expect_value(t, pri.fg, dark.accent_text)
	testing.expect_value(t, pri.border_w, u16(0))

	ib := icon_button_style(&dark, icon_font)
	testing.expect_value(t, ib.fg, dark.text_secondary)
	testing.expect_value(t, ib.fg_hover, dark.text)
	testing.expect_value(t, ib.bg_hover, dark.hover)
	testing.expect_value(t, ib.radius, dark.radius_sm)

	ps := popup_style(&dark)
	testing.expect_value(t, ps.bg, dark.bg_elevated)
	testing.expect_value(t, ps.border, dark.border)
	testing.expect_value(t, ps.radius, dark.radius_md)
	testing.expect_value(t, ps.radius_small, dark.radius_sm)
	testing.expect_value(t, ps.shadow_color, dark.shadow_color)
	testing.expect_value(t, ps.shadow_blur, dark.shadow_blur)
	testing.expect_value(t, ps.shadow_offset_y, dark.shadow_offset_y)

	ms := modal_style(&dark)
	testing.expect_value(t, ms.bg, dark.bg_elevated)
	testing.expect_value(t, ms.border, dark.border)
	testing.expect_value(t, ms.radius, dark.radius_lg)
	testing.expect(t, ms.dim.a > 0, "modal backdrop should be tinted")
	testing.expect_value(t, ms.shadow_color, dark.shadow_color)
	testing.expect_value(t, ms.shadow_blur, dark.shadow_blur)
	testing.expect_value(t, ms.shadow_offset_y, dark.shadow_offset_y)

	mn := menu_style(&dark, font, icon_font)
	testing.expect_value(t, mn.text, dark.text)
	testing.expect_value(t, mn.danger, dark.danger)
	testing.expect_value(t, mn.disabled, dark.text_muted)
	testing.expect_value(t, mn.hover_bg, dark.hover)
	testing.expect_value(t, mn.item_radius, dark.radius_sm)
	testing.expect_value(t, mn.font, font)
	testing.expect_value(t, mn.icon_font, icon_font)

	te := text_edit_style(&dark, font)
	testing.expect_value(t, te.text, dark.text)
	testing.expect_value(t, te.muted, dark.text_muted)
	testing.expect(t, te.selection.a > 0 && te.selection.a < 255, "selection should be translucent")

	ab := app_bar_style(&dark)
	testing.expect_value(t, ab.bg, dark.bg_sidebar)
	testing.expect_value(t, ab.border, dark.border_subtle)
	testing.expect(t, ab.height > 0, "app bar height should be positive")

	tg := toggle_style(&dark)
	testing.expect_value(t, tg.track_on, dark.accent)
	testing.expect_value(t, tg.track_off, dark.track)
	testing.expect_value(t, tg.thumb, dark.knob)
	testing.expect(t, tg.width > tg.height && tg.height > 0, "toggle should be wider than tall")

	sg := segmented_style(&dark, font)
	testing.expect_value(t, sg.bg, dark.well)
	testing.expect_value(t, sg.active_bg, dark.control_on)
	testing.expect_value(t, sg.active_fg, dark.text)
	testing.expect_value(t, sg.fg, dark.text_secondary)
	testing.expect_value(t, sg.height, f32(CONTROL_H))

	pb := popup_button_style(&dark, font, icon_font)
	testing.expect_value(t, pb.bg, clay.Color{}) // borderless in settings rows
	testing.expect_value(t, pb.bg_hover, dark.well)
	pbb := popup_button_style(&dark, font, icon_font, bordered = true)
	testing.expect_value(t, pbb.bg, dark.control)

	sl := slider_style(&dark)
	testing.expect_value(t, sl.fill, dark.accent)
	testing.expect_value(t, sl.track, dark.track)
	testing.expect(t, sl.knob_d > sl.track_h, "the knob is larger than the track")
}
