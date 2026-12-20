package widgets

import clay "deps:clay"

// Popup and modal surfaces: the background/border/radius of a floating panel, and a modal's
// dimmed backdrop and centred panel. Layout, floating and ids come from the caller; the fade-in
// overlay too (`{}` = none).

// Elevation shadow attached to ElementDeclaration.userData by popup_panel and modal_panel.
// Renderers draw it behind the element's rectangle. Lives in context.temp_allocator until render.
Panel_Shadow :: struct {
	color:    clay.Color,
	blur:     f32,
	offset_y: f32,
}

@(private = "file")
panel_shadow :: proc(color: clay.Color, blur, offset_y: f32) -> rawptr {
	if color.a <= 0 || blur <= 0 {return nil}
	s := new(Panel_Shadow, context.temp_allocator)
	s^ = {color, blur, offset_y}
	return s
}

Popup_Style :: struct {
	bg:              clay.Color,
	border:          clay.Color,
	radius:          f32, // normal corner radius
	radius_small:    f32, // when `small` is true (tooltips, toolbars)
	shadow_color:    clay.Color, // {} or blur == 0: no shadow
	shadow_blur:     f32,
	shadow_offset_y: f32,
}

// Floating popup panel (menus, pickers, autocomplete lists): theme background, rounded box,
// 1 px border, and optional elevation shadow.
popup_panel :: proc(
	st: Popup_Style,
	layout: clay.LayoutConfig,
	floating: clay.FloatingElementConfig,
	small := false, // tooltips, toolbars: the small corner radius
	overlay := clay.Color{}, // fade-in colour
) -> clay.ElementDeclaration {
	return {
		layout = layout,
		floating = floating,
		overlayColor = overlay,
		backgroundColor = st.bg,
		cornerRadius = clay.CornerRadiusAll(st.radius_small if small else st.radius),
		border = {color = st.border, width = clay.BorderOutside(1)},
		userData = panel_shadow(st.shadow_color, st.shadow_blur, st.shadow_offset_y),
	}
}

Modal_Style :: struct {
	bg:              clay.Color,
	border:          clay.Color,
	radius:          f32,
	padding:         u16,
	dim:             clay.Color, // backdrop colour
	shadow_color:    clay.Color, // {} or blur == 0: no shadow
	shadow_blur:     f32,
	shadow_offset_y: f32,
}

// A modal's dimmed backdrop over the whole window at `z`; it takes all pointer input and centres
// its child, the panel (modal_panel).
modal_backdrop :: proc(
	st: Modal_Style,
	screen: [2]f32,
	z: i16,
	overlay := clay.Color{},
) -> clay.ElementDeclaration {
	return {
		overlayColor = overlay,
		layout = {
			sizing = {clay.SizingFixed(screen.x), clay.SizingFixed(screen.y)},
			childAlignment = {.Center, .Center},
		},
		floating = {
			attachTo = .Root,
			attachment = {element = .LeftTop, parent = .LeftTop},
			zIndex = z,
			pointerCaptureMode = .Capture,
		},
		backgroundColor = st.dim,
	}
}

// The modal's panel: `w` wide, sized to its content.
modal_panel :: proc(st: Modal_Style, w: f32, gap: u16) -> clay.ElementDeclaration {
	return {
		layout = {
			sizing = {clay.SizingFixed(w), clay.SizingFit()},
			layoutDirection = .TopToBottom,
			padding = clay.PaddingAll(st.padding),
			childGap = gap,
		},
		backgroundColor = st.bg,
		cornerRadius = clay.CornerRadiusAll(st.radius),
		border = {color = st.border, width = clay.BorderOutside(1)},
		userData = panel_shadow(st.shadow_color, st.shadow_blur, st.shadow_offset_y),
	}
}

// Places a popup of `size` beside `anchor` inside `window` with margin `gap`: prefers the right
// of `anchor`, flips left if that would overflow, and clamps both axes inside the window.
popup_position :: proc(anchor: clay.BoundingBox, size, window: [2]f32, gap: f32 = 8) -> [2]f32 {
	x := anchor.x + anchor.width + gap
	if x + size.x > window.x - gap {
		x = anchor.x - size.x - gap
	}
	max_x := max(gap, window.x - size.x - gap)
	max_y := max(gap, window.y - size.y - gap)
	return {clamp(x, gap, max_x), clamp(anchor.y, gap, max_y)}
}
