package emojigrid

import "gui:widgets"
import clay "deps:clay"

// Pixels scrolled per wheel unit when Style.wheel_step is 0 (the app scrolls Clay containers by
// the same amount).
DEFAULT_WHEEL_STEP :: 40

Style :: struct {
	metrics:         Metrics,
	item_font:       u16,
	item_size:       u16,
	item_color:      clay.Color, // text color of the items (color emoji ignore it)
	header_font:     u16,
	header_size:     u16,
	header_color:    clay.Color,
	hover_bg:        clay.Color,
	selected_bg:     clay.Color,
	selected_border: clay.Color, // 1 px border of the selected cell; alpha 0 = none
	cell_radius:     f32,
	wheel_step:      f32, // pixels per wheel unit (0: DEFAULT_WHEEL_STEP)
	// Optional: lays out item `index` itself inside its centred cell (e.g. an image); false =
	// draw its text as usual.
	draw_item:       proc(index: int) -> bool,
}

// Clay id of the cell showing item `index` in the grid `id`.
cell_id :: proc(id: string, index: int) -> clay.ElementId {
	return clay.ID(id, u32(index + 1))
}

// Lays out the grid as a `width` x `height` element with Clay id `id` (static string), showing
// only the visible rows, and handles its input for this frame (see `update`). `keys` are the
// keys meant for the grid (the host leaves out what its search field consumes). The pointer
// is read against the previous frame's layout, like the other widgets. `items` and section
// titles are drawn as text (unless style.draw_item draws an item): they must stay alive until
// the frame is rendered.
// picked: item clicked or entered (-1: none); hovered: item under the pointer (-1: none).
grid :: proc(
	id: string,
	st: ^State,
	items: []string,
	sections: []Section,
	style: ^Style,
	inp: ^widgets.Input,
	keys: widgets.Keys,
	width, height: f32,
) -> (
	picked, hovered: int,
) {
	m := style.metrics
	cid := clay.ID(id)
	fi := Frame_Input {
		moved   = inp.mouse_moved,
		clicked = inp.clicked,
		keys    = keys,
	}
	if el := clay.GetElementData(cid); el.found && clay.PointerOver(cid) {
		fi.pointer_in = true
		fi.pointer = inp.mouse - {el.boundingBox.x, el.boundingBox.y}
		step := style.wheel_step if style.wheel_step > 0 else DEFAULT_WHEEL_STEP
		fi.wheel_dy = inp.wheel.y * step + inp.touch_scroll.y
	}
	picked = update(st, sections, m, width, height, fi)

	it := visible_rows(sections, m, width, st.scroll_y, height)
	pad := u16(m.pad)
	if clay.UI(cid)(
	{
		layout = {sizing = {clay.SizingFixed(width), clay.SizingFixed(height)}, layoutDirection = .TopToBottom},
		clip = {vertical = true, childOffset = {0, it.y - st.scroll_y}},
	},
	) {
		header_cfg := clay.TextElementConfig {
			fontId    = style.header_font,
			fontSize  = style.header_size,
			textColor = style.header_color,
			wrapMode  = .None,
		}
		item_cfg := clay.TextElementConfig {
			fontId    = style.item_font,
			fontSize  = style.item_size,
			textColor = style.item_color,
			wrapMode  = .None,
		}
		for row in next_row(&it) {
			if row.line < 0 {
				if clay.UI()(
				{
					layout = {
						sizing = {clay.SizingGrow(), clay.SizingFixed(row.h)},
						padding = {pad, pad, 0, 0},
						childAlignment = {y = .Center},
					},
				},
				) {
					clay.Text(sections[row.section].title, header_cfg)
				}
				continue
			}
			if clay.UI()(
			{layout = {sizing = {clay.SizingGrow(), clay.SizingFixed(row.h)}, padding = {pad, pad, 0, 0}}},
			) {
				for i in row.lo ..< row.hi {
					bg: clay.Color
					border: clay.BorderElementConfig
					if i == st.selected {
						bg = style.selected_bg
						if style.selected_border.a > 0 {border = {
								color = style.selected_border,
								width = clay.BorderOutside(1),
							}}
					} else if i == st.hover {
						bg = style.hover_bg
					}
					if clay.UI(cell_id(id, i))(
					{
						layout = {
							sizing = {clay.SizingFixed(m.cell), clay.SizingFixed(m.cell)},
							childAlignment = {.Center, .Center},
						},
						backgroundColor = bg,
						cornerRadius = clay.CornerRadiusAll(style.cell_radius),
						border = border,
					},
					) {
						drawn := style.draw_item != nil && style.draw_item(i)
						if !drawn && i >= 0 && i < len(items) {clay.Text(items[i], item_cfg)}
					}
				}
			}
		}
	}
	return picked, st.hover
}
