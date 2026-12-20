// A grid of equal square cells grouped into titled sections (the emoji picker's category view
// and its search results). This file is the pure part: geometry, visible rows, hit testing,
// keyboard navigation and scrolling. No Clay, no allocation. `layout.odin` draws it with Clay.
//
// Content coordinates: y = 0 is the top of the content (scroll_y = 0 shows it); x = 0 is the
// left edge of the grid. The content is `pad` from every edge. Each non-empty section is an
// optional header row (`header_h`, when it has a title) and ceil(n / cols) item rows of
// height `cell`; empty sections take no space (not even their header).
//
// Sections are in display order and their item ranges must not overlap; an index that is in
// no section is not shown. Item indices are what hover/selected/picked refer to.
package emojigrid

import "core:math"
import "gui:widgets"

Section :: struct {
	title:  string, // "" = no header row
	lo, hi: int, // item index range [lo, hi)
}

Metrics :: struct {
	cell:     f32, // side of a square cell
	header_h: f32, // height of a section header row
	pad:      f32, // padding around the content
}

State :: struct {
	scroll_y: f32, // >= 0, distance from the content top to the viewport top
	hover:    int, // item under the pointer (-1: none); set every frame by `update`
	selected: int, // keyboard selection (-1: none)
}

Rect :: struct {
	x, y, w, h: f32,
}

// The zero State selects item 0: start from this one (or call `reset`).
STATE_INIT :: State {
	hover    = -1,
	selected = -1,
}

// The item set changed (new search query): back to the top, nothing selected.
reset :: proc(st: ^State) {
	st^ = STATE_INIT
}

columns :: proc(m: Metrics, width: f32) -> int {
	if m.cell <= 0 {return 1}
	return max(1, int(math.floor((width - 2 * m.pad) / m.cell)))
}

@(private)
section_lines :: proc(sec: Section, cols: int) -> int {
	n := sec.hi - sec.lo
	if n <= 0 {return 0}
	return (n + cols - 1) / cols
}

@(private)
header_of :: proc(sec: Section, m: Metrics) -> f32 {
	return m.header_h if sec.title != "" else 0
}

@(private)
section_height :: proc(sec: Section, m: Metrics, cols: int) -> f32 {
	lines := section_lines(sec, cols)
	if lines == 0 {return 0}
	return header_of(sec, m) + f32(lines) * m.cell
}

content_height :: proc(sections: []Section, m: Metrics, width: f32) -> f32 {
	cols := columns(m, width)
	h := 2 * m.pad
	for sec in sections {h += section_height(sec, m, cols)}
	return h
}

max_scroll :: proc(sections: []Section, m: Metrics, width, view_h: f32) -> f32 {
	return max(0, content_height(sections, m, width) - view_h)
}

clamp_scroll :: proc(st: ^State, sections: []Section, m: Metrics, width, view_h: f32) {
	st.scroll_y = clamp(st.scroll_y, 0, max_scroll(sections, m, width, view_h))
}

// Content y of section i's top (its header, or its first item row). Empty sections have zero
// height, so they share the y of the next one.
section_y :: proc(sections: []Section, m: Metrics, width: f32, i: int) -> f32 {
	cols := columns(m, width)
	y := m.pad
	for sec in sections[:clamp(i, 0, len(sections))] {y += section_height(sec, m, cols)}
	return y
}

// Tab click: put section i at the top of the viewport (clamped).
scroll_to_section :: proc(st: ^State, sections: []Section, m: Metrics, width, view_h: f32, i: int) {
	st.scroll_y = section_y(sections, m, width, i) if i > 0 else 0
	clamp_scroll(st, sections, m, width, view_h)
}

// The section shown at the top of the viewport (the tab to highlight): the last non-empty
// section starting at or above scroll_y (+ half a cell, so a tab jump lands on its own tab).
// -1 when there are no items.
section_at_scroll :: proc(sections: []Section, m: Metrics, width, scroll_y: f32) -> int {
	cols := columns(m, width)
	y := m.pad
	found := -1
	for sec, i in sections {
		h := section_height(sec, m, cols)
		if h == 0 {continue}
		if found >= 0 && y > scroll_y + m.cell / 2 {break}
		found = i
		y += h
	}
	return found
}

// Section holding `index` and its position k within it.
locate :: proc(sections: []Section, index: int) -> (s, k: int, ok: bool) {
	for sec, i in sections {
		if index >= sec.lo && index < sec.hi {return i, index - sec.lo, true}
	}
	return -1, -1, false
}

item_rect :: proc(sections: []Section, m: Metrics, width: f32, index: int) -> (r: Rect, ok: bool) {
	s, k := locate(sections, index) or_return
	cols := columns(m, width)
	y := section_y(sections, m, width, s) + header_of(sections[s], m) + f32(k / cols) * m.cell
	return {m.pad + f32(k % cols) * m.cell, y, m.cell, m.cell}, true
}

// Item under content point p, or -1 (padding, header, empty cell of a short row).
index_at :: proc(sections: []Section, m: Metrics, width: f32, p: [2]f32) -> int {
	cols := columns(m, width)
	if m.cell <= 0 || p.x < m.pad {return -1}
	col := int((p.x - m.pad) / m.cell)
	if col >= cols {return -1}
	y := m.pad
	for sec in sections {
		h := section_height(sec, m, cols)
		if p.y >= y && p.y < y + h {
			yy := p.y - y - header_of(sec, m)
			if yy < 0 {return -1}
			idx := sec.lo + int(yy / m.cell) * cols + col
			return idx if idx < sec.hi else -1
		}
		y += h
	}
	return -1
}

// ---------------------------------------------------------------------------
// Visible rows
// ---------------------------------------------------------------------------

Row :: struct {
	section: int,
	line:    int, // -1: header row; else the item row within the section
	y, h:    f32, // content coordinates
	lo, hi:  int, // item rows: the items of this row (lo == hi for headers)
}

Row_Iter :: struct {
	sections: []Section,
	m:        Metrics,
	cols:     int,
	s, line:  int,
	y:        f32, // top of the next row
	y_end:    f32,
}

// Rows intersecting [scroll_y, scroll_y + view_h), top to bottom:
//   it := visible_rows(...); first_y := it.y; for row in next_row(&it) {...}
// `it.y` before the first next_row is the top of the first visible row.
visible_rows :: proc(sections: []Section, m: Metrics, width, scroll_y, view_h: f32) -> Row_Iter {
	it := Row_Iter {
		sections = sections,
		m        = m,
		cols     = columns(m, width),
		y        = m.pad,
		y_end    = scroll_y + view_h,
	}
	for it.s < len(sections) {
		sec := sections[it.s]
		h := section_height(sec, m, it.cols)
		if h > 0 && it.y + h > scroll_y {break}
		it.y += h
		it.s += 1
	}
	if it.s >= len(sections) {return it}
	sec := sections[it.s]
	it.line = -1 if sec.title != "" else 0
	if it.line < 0 && it.y + m.header_h <= scroll_y {
		it.y += m.header_h
		it.line = 0
	}
	if it.line >= 0 && m.cell > 0 && it.y + m.cell <= scroll_y {
		skip := min(int((scroll_y - it.y) / m.cell), section_lines(sec, it.cols) - 1)
		it.line += skip
		it.y += f32(skip) * m.cell
	}
	return it
}

next_row :: proc(it: ^Row_Iter) -> (row: Row, ok: bool) {
	for it.s < len(it.sections) && it.y < it.y_end {
		sec := it.sections[it.s]
		lines := section_lines(sec, it.cols)
		if lines == 0 || it.line >= lines {
			it.s += 1
			if it.s < len(it.sections) {it.line = -1 if it.sections[it.s].title != "" else 0}
			continue
		}
		if it.line < 0 {
			row = {it.s, -1, it.y, it.m.header_h, sec.lo, sec.lo}
			it.y += it.m.header_h
			it.line = 0
			return row, true
		}
		lo := sec.lo + it.line * it.cols
		row = {it.s, it.line, it.y, it.m.cell, lo, min(lo + it.cols, sec.hi)}
		it.y += it.m.cell
		it.line += 1
		return row, true
	}
	return {}, false
}

// ---------------------------------------------------------------------------
// Navigation
// ---------------------------------------------------------------------------

@(private)
nonempty_after :: proc(sections: []Section, s: int) -> int {
	for i in s + 1 ..< len(sections) {
		if sections[i].hi > sections[i].lo {return i}
	}
	return -1
}

@(private)
nonempty_before :: proc(sections: []Section, s: int) -> int {
	for i := s - 1; i >= 0; i -= 1 {
		if sections[i].hi > sections[i].lo {return i}
	}
	return -1
}

@(private)
first_item :: proc(sections: []Section) -> int {
	s := nonempty_after(sections, -1)
	return sections[s].lo if s >= 0 else -1
}

@(private)
last_item :: proc(sections: []Section) -> int {
	s := nonempty_before(sections, len(sections))
	return sections[s].hi - 1 if s >= 0 else -1
}

// One step; returns `index` itself at an edge.
@(private)
step :: proc(sections: []Section, cols, index: int, key: widgets.Key) -> int {
	s, k, ok := locate(sections, index)
	if !ok {return index}
	sec := sections[s]
	n := sec.hi - sec.lo
	line, col := k / cols, k % cols
	#partial switch key {
	case .Right:
		if k + 1 < n {return index + 1}
		if t := nonempty_after(sections, s); t >= 0 {return sections[t].lo}
	case .Left:
		if k > 0 {return index - 1}
		if t := nonempty_before(sections, s); t >= 0 {return sections[t].hi - 1}
	case .Down:
		if line + 1 < section_lines(sec, cols) {return sec.lo + min((line + 1) * cols + col, n - 1)}
		if t := nonempty_after(sections, s);
		   t >= 0 {return sections[t].lo + min(col, sections[t].hi - sections[t].lo - 1)}
	case .Up:
		if line > 0 {return index - cols}
		if t := nonempty_before(sections, s); t >= 0 {
			ts := sections[t]
			last := section_lines(ts, cols) - 1
			return ts.lo + min(last * cols + col, ts.hi - ts.lo - 1)
		}
	}
	return index
}

// Scrolls so that item `index` is fully visible (with its header when it is in its section's
// first row, and with the content padding at either end).
scroll_into_view :: proc(st: ^State, sections: []Section, m: Metrics, width, view_h: f32, index: int) {
	r, ok := item_rect(sections, m, width, index)
	if !ok {return}
	s, k, _ := locate(sections, index)
	top := r.y
	if k < columns(m, width) {top -= header_of(sections[s], m)}
	if top <= m.pad {top = 0}
	bottom := r.y + r.h
	content := content_height(sections, m, width)
	if bottom >= content - m.pad {bottom = content}
	if top < st.scroll_y {
		st.scroll_y = top
	} else if bottom > st.scroll_y + view_h {
		st.scroll_y = bottom - view_h
	}
	clamp_scroll(st, sections, m, width, view_h)
}

NAV_KEYS :: widgets.Keys{.Left, .Right, .Up, .Down, .Page_Up, .Page_Down, .Home, .End}

// Applies the navigation keys in `keys` to st.selected (keeps it in view). Without a valid
// selection, the first key selects the first visible item (End: the last item). Returns true
// if the selection moved.
navigate :: proc(st: ^State, sections: []Section, m: Metrics, width, view_h: f32, keys: widgets.Keys) -> bool {
	if keys & NAV_KEYS == {} {return false}
	before := st.selected
	if _, _, ok := locate(sections, st.selected); !ok {
		st.selected = -1
		if .End in keys {
			st.selected = last_item(sections)
		} else {
			it := visible_rows(sections, m, width, st.scroll_y, view_h)
			for row in next_row(&it) {
				if row.hi > row.lo {
					st.selected = row.lo
					break
				}
			}
			if st.selected < 0 {st.selected = first_item(sections)}
		}
	} else {
		cols := columns(m, width)
		page := max(1, int(view_h / m.cell) if m.cell > 0 else 1)
		for key in widgets.Key.Left ..= widgets.Key.Page_Down {
			if key not_in keys {continue}
			#partial switch key {
			case .Page_Up:
				for _ in 0 ..< page {st.selected = step(sections, cols, st.selected, .Up)}
			case .Page_Down:
				for _ in 0 ..< page {st.selected = step(sections, cols, st.selected, .Down)}
			case:
				st.selected = step(sections, cols, st.selected, key)
			}
		}
		if .Home in keys {st.selected = first_item(sections)}
		if .End in keys {st.selected = last_item(sections)}
	}
	if st.selected >= 0 {scroll_into_view(st, sections, m, width, view_h, st.selected)}
	return st.selected != before
}

// ---------------------------------------------------------------------------
// One frame of input (pure; layout.odin feeds it from Clay and widgets.Input)
// ---------------------------------------------------------------------------

Frame_Input :: struct {
	pointer:    [2]f32, // relative to the top-left of the visible area
	pointer_in: bool, // the pointer is over the grid (and nothing covers it)
	moved:      bool, // the pointer moved this frame
	clicked:    bool, // left button pressed this frame
	wheel_dy:   f32, // pixels, positive = towards the top
	keys:       widgets.Keys, // keys meant for the grid (the host filters what its search field keeps)
}

// Wheel, navigation keys, hover, click and Enter. Moving the pointer over a cell also moves
// the selection there, so the keyboard continues from where the mouse is. Returns the picked
// item (click or Enter on the selection) or -1.
update :: proc(st: ^State, sections: []Section, m: Metrics, width, view_h: f32, fi: Frame_Input) -> (picked: int) {
	picked = -1
	if _, _, ok := locate(sections, st.selected); !ok {st.selected = -1}
	if fi.pointer_in && fi.wheel_dy != 0 {st.scroll_y -= fi.wheel_dy}
	clamp_scroll(st, sections, m, width, view_h)
	navigate(st, sections, m, width, view_h, fi.keys)
	st.hover = -1
	if fi.pointer_in && fi.pointer.x >= 0 && fi.pointer.y >= 0 && fi.pointer.x < width && fi.pointer.y < view_h {
		st.hover = index_at(sections, m, width, {fi.pointer.x, fi.pointer.y + st.scroll_y})
	}
	if st.hover >= 0 && fi.moved {st.selected = st.hover}
	if st.hover >= 0 && fi.clicked {
		st.selected = st.hover
		picked = st.hover
	} else if .Enter in fi.keys && st.selected >= 0 {
		picked = st.selected
	}
	return picked
}
