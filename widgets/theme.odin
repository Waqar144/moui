package widgets

import clay "deps:clay"

// Opt-in built-in design tokens and style builders. Widgets keep taking their *_Style structs
// directly so apps with custom palettes are unaffected.
Theme :: struct {
	// Surfaces
	bg:              clay.Color,
	bg_elevated:     clay.Color,
	bg_sunken:       clay.Color,
	bg_sidebar:      clay.Color,
	hover:           clay.Color,
	selected:        clay.Color,
	pressed:         clay.Color,

	// Text
	text:            clay.Color,
	text_secondary:  clay.Color,
	text_muted:      clay.Color,

	// Borders
	border:          clay.Color,
	border_subtle:   clay.Color,
	input_border:    clay.Color,

	// Controls (push buttons, pop-ups, segmented controls, switches, sliders)
	control:         clay.Color, // push button fill
	control_hover:   clay.Color,
	control_press:   clay.Color,
	control_edge:    clay.Color, // hairline around a control ({} = none)
	well:            clay.Color, // segmented control and hover well behind borderless controls
	control_on:      clay.Color, // the selected segment
	track:           clay.Color, // switch off-track and slider track
	knob:            clay.Color, // switch thumb and slider knob

	// Accent & Semantic
	accent:          clay.Color,
	accent_hover:    clay.Color,
	accent_press:    clay.Color,
	accent_text:     clay.Color,
	danger:          clay.Color,
	warn:            clay.Color,
	success:         clay.Color,

	// Elevation
	shadow_color:    clay.Color,
	shadow_blur:     f32,
	shadow_offset_y: f32,

	// Metrics
	radius_sm:       f32,
	radius_md:       f32,
	radius_lg:       f32,
	radius_pill:     f32,
	control_h:       f32,
}

theme_dark :: proc "contextless" () -> Theme {
	return {
		bg              = {26, 27, 30, 255}, // #1A1B1E
		bg_elevated     = {34, 36, 40, 255}, // #222428
		bg_sunken       = {18, 19, 22, 255}, // #121316
		bg_sidebar      = {20, 21, 24, 255}, // #141518
		hover           = {255, 255, 255, 16},
		selected        = {255, 255, 255, 26},
		pressed         = {255, 255, 255, 34},
		text            = {235, 237, 240, 255},
		text_secondary  = {163, 168, 178, 255},
		text_muted      = {118, 123, 134, 255},
		border          = {255, 255, 255, 28},
		border_subtle   = {255, 255, 255, 14},
		input_border    = {255, 255, 255, 36},
		control         = {255, 255, 255, 41},
		control_hover   = {255, 255, 255, 54},
		control_press   = {255, 255, 255, 26},
		control_edge    = {},
		well            = {255, 255, 255, 18},
		control_on      = {99, 99, 102, 255}, // #636366
		track           = {255, 255, 255, 36},
		knob            = {255, 255, 255, 255},
		accent          = {10, 132, 255, 255},
		accent_hover    = {48, 152, 255, 255},
		accent_press    = {0, 111, 224, 255},
		accent_text     = {255, 255, 255, 255},
		danger          = {255, 69, 58, 255},
		warn            = {255, 214, 10, 255},
		success         = {48, 209, 88, 255},
		shadow_color    = {0, 0, 0, 115},
		shadow_blur     = 16,
		shadow_offset_y = 6,
		radius_sm       = 6,
		radius_md       = 8,
		radius_lg       = 14,
		radius_pill     = 999,
		control_h       = 30,
	}
}

theme_light :: proc "contextless" () -> Theme {
	return {
		bg              = {255, 255, 255, 255}, // #FFFFFF
		bg_elevated     = {255, 255, 255, 255}, // #FFFFFF
		bg_sunken       = {236, 238, 242, 255}, // #ECEEF2
		bg_sidebar      = {245, 246, 248, 255}, // #F5F6F8
		hover           = {0, 0, 0, 12},
		selected        = {0, 0, 0, 20},
		pressed         = {0, 0, 0, 28},
		text            = {28, 30, 34, 255},
		text_secondary  = {92, 98, 110, 255},
		text_muted      = {134, 140, 152, 255},
		border          = {0, 0, 0, 24},
		border_subtle   = {0, 0, 0, 12},
		input_border    = {0, 0, 0, 34},
		control         = {255, 255, 255, 255},
		control_hover   = {250, 250, 250, 255},
		control_press   = {235, 235, 237, 255},
		control_edge    = {0, 0, 0, 34},
		well            = {0, 0, 0, 15},
		control_on      = {255, 255, 255, 255},
		track           = {0, 0, 0, 26},
		knob            = {255, 255, 255, 255},
		accent          = {0, 122, 255, 255},
		accent_hover    = {0, 102, 214, 255},
		accent_press    = {0, 82, 173, 255},
		accent_text     = {255, 255, 255, 255},
		danger          = {255, 59, 48, 255},
		warn            = {255, 159, 10, 255},
		success         = {40, 205, 65, 255},
		shadow_color    = {0, 0, 0, 48},
		shadow_blur     = 16,
		shadow_offset_y = 6,
		radius_sm       = 6,
		radius_md       = 8,
		radius_lg       = 14,
		radius_pill     = 999,
		control_h       = 30,
	}
}

// Push buttons, flat (macOS Sonoma): the accent fill for the default button, else the control
// fill with a hairline edge in light themes; 24px high with a 6px radius by default.
button_style :: proc(t: ^Theme, font: Text_Font, primary := false) -> Button_Style {
	if primary {
		return {
			font        = font,
			bg          = t.accent,
			bg_hover    = t.accent_hover,
			bg_press    = t.accent_press,
			fg          = t.accent_text,
			disabled_bg = t.well,
			disabled_fg = t.text_muted,
			radius      = t.radius_sm,
			height      = CONTROL_H,
			pad_x       = 12,
		}
	}
	return {
		font        = font,
		bg          = t.control,
		bg_hover    = t.control_hover,
		bg_press    = t.control_press,
		fg          = t.text,
		border      = t.control_edge,
		border_w    = 1 if t.control_edge != {} else 0,
		disabled_bg = t.well,
		disabled_fg = t.text_muted,
		radius      = t.radius_sm,
		height      = CONTROL_H,
		pad_x       = 12,
	}
}

// Height of the compact controls: push buttons, pop-ups, segmented controls.
CONTROL_H :: 24

// A pop-up button. Borderless (text and a chevron, a well on hover) for settings rows, the
// default; `bordered` draws it as a push button, for forms.
popup_button_style :: proc(t: ^Theme, font, chevron_font: Text_Font, bordered := false) -> Popup_Button_Style {
	st := Popup_Button_Style {
		font         = font,
		chevron_font = chevron_font,
		fg           = t.text_secondary,
		fg_hover     = t.text,
		chevron      = t.text_muted,
		bg_hover     = t.well,
		bg_press     = t.selected,
		radius       = t.radius_sm,
		height       = CONTROL_H,
		pad_x        = 6,
		gap          = 5,
	}
	if bordered {
		st.fg, st.bg, st.bg_hover, st.bg_press = t.text, t.control, t.control_hover, t.control_press
		st.border = t.control_edge
		st.pad_x = 8
	}
	return st
}

slider_style :: proc(t: ^Theme) -> Slider_Style {
	return {
		track    = t.track,
		fill     = t.accent,
		knob     = t.knob,
		knob_edge = {0, 0, 0, 40},
		height   = 20,
		track_h  = 4,
		knob_d   = 18,
	}
}

icon_button_style :: proc(t: ^Theme, font: Text_Font) -> Icon_Button_Style {
	return {
		font     = font,
		fg       = t.text_secondary,
		fg_hover = t.text,
		bg       = {},
		bg_hover = t.hover,
		bg_press = t.pressed,
		radius   = t.radius_sm,
	}
}

popup_style :: proc(t: ^Theme) -> Popup_Style {
	return {
		bg              = t.bg_elevated,
		border          = t.border,
		radius          = t.radius_md,
		radius_small    = t.radius_sm,
		shadow_color    = t.shadow_color,
		shadow_blur     = t.shadow_blur,
		shadow_offset_y = t.shadow_offset_y,
	}
}

toast_style :: proc(t: ^Theme, font: Text_Font) -> Toast_Style {
	return {popup = popup_style(t), font = font, text = t.text, pad_x = 16, pad_y = 8, max_w = 520, z = 10}
}

tooltip_style :: proc(t: ^Theme, font: Text_Font) -> Tooltip_Style {
	return {popup = popup_style(t), font = font, text = t.text, muted = t.text_muted, pad_x = 8, pad_y = 4, gap = 4, z = 30}
}

modal_style :: proc(t: ^Theme) -> Modal_Style {
	return {
		bg              = t.bg_elevated,
		border          = t.border,
		radius          = t.radius_lg,
		padding         = 16,
		dim             = {0, 0, 0, 140},
		shadow_color    = t.shadow_color,
		shadow_blur     = t.shadow_blur,
		shadow_offset_y = t.shadow_offset_y,
	}
}

menu_style :: proc(t: ^Theme, font: Text_Font, icon_font := Text_Font{}) -> Menu_Style {
	return {
		popup       = popup_style(t),
		width       = 200,
		padding     = 4,
		offset_y    = 4,
		z           = 100,
		item_h      = t.control_h,
		item_pad_x  = 10,
		font        = font,
		icon_font   = icon_font,
		icon_color  = t.text_secondary,
		icon_gap    = 8,
		text        = t.text,
		danger      = t.danger,
		disabled    = t.text_muted,
		hover_bg    = t.hover,
		item_radius = t.radius_sm,
	}
}

scrollbar_style :: proc(t: ^Theme) -> Scrollbar_Style {
	thumb, hot := t.text, t.text
	thumb.a, hot.a = 80, 140
	return {thumb = thumb, thumb_hot = hot, width = 6, min_len = 24, margin = 2}
}

text_edit_style :: proc(t: ^Theme, font: Text_Font) -> Text_Edit_Style {
	sel := t.accent
	sel.a = 90
	return {
		font      = font,
		text      = t.text,
		muted     = t.text_muted,
		selection = sel,
		scrollbar = scrollbar_style(t),
	}
}

app_bar_style :: proc(t: ^Theme) -> App_Bar_Style {
	return {
		height = 44,
		pad_x  = 12,
		gap    = 8,
		bg     = t.bg_sidebar,
		border = t.border_subtle,
	}
}

toggle_style :: proc(t: ^Theme) -> Toggle_Style {
	hover := t.track
	hover.a = min(hover.a + 16, 255)
	return {
		track_off       = t.track,
		track_on        = t.accent,
		track_off_hover = hover,
		track_on_hover  = t.accent_hover,
		thumb           = t.knob,
		disabled_track  = t.well,
		disabled_thumb  = t.text_muted,
		width           = 32,
		height          = 18,
		pad             = 1,
	}
}

// A grey well with the selected segment raised in control_on.
segmented_style :: proc(t: ^Theme, font: Text_Font) -> Segmented_Style {
	return {
		font        = font,
		bg          = t.well,
		active_bg   = t.control_on,
		hover_bg    = t.hover,
		fg          = t.text_secondary,
		active_fg   = t.text,
		radius      = 7,
		item_radius = 5,
		height      = CONTROL_H,
		pad         = 2,
		item_pad_x  = 12,
		gap         = 2,
	}
}
