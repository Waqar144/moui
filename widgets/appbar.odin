package widgets

import clay "deps:clay"

// A top app bar: a full-width row above the content for window-level actions (buttons, or a
// search field). The bar provides only the height, colours and horizontal rhythm; the host
// opens it and draws the items inside.
//
//   if clay.UI(clay.ID("appbar"))(widgets.app_bar_config(style)) {
//   	widgets.button(...)
//   	widgets.app_bar_spacer() // right-align what follows
//   	...
//   }
//
// The host opens the element rather than a helper proc doing it: clay.UI is @(deferred_none),
// so a helper would close the bar at the end of its own body, before the caller's block draws
// anything into it.

App_Bar_Style :: struct {
	height: f32,
	pad_x:  u16, // space at the left and right ends
	gap:    u16, // space between items
	bg:     clay.Color,
	border: clay.Color, // the 1 px line along the bottom
}

// The bar element, opened by the host (`clay.UI(id)(app_bar_config(style))`). `id` must be unique.
app_bar_config :: proc(st: App_Bar_Style) -> clay.ElementDeclaration {
	return {
		layout = {
			sizing = {clay.SizingGrow(), clay.SizingFixed(st.height)},
			layoutDirection = .LeftToRight,
			childAlignment = {y = .Center},
			padding = {left = st.pad_x, right = st.pad_x},
			childGap = st.gap,
		},
		backgroundColor = st.bg,
		border = {color = st.border, width = {bottom = 1}},
	}
}

// Fills the bar's remaining width, pushing the following items to its right edge.
app_bar_spacer :: proc() {
	if clay.UI()({layout = {sizing = {clay.SizingGrow(), clay.SizingFixed(1)}}}) {}
}
