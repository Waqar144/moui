// Pure logic of the virtualised message list (no SDL / Clay): height cache, visible range,
// spacer sums, anchoring and edge triggers. The UI feeds it plain numbers measured from Clay
// and applies the results (see app/chat/ui.odin).
//
// Coordinates: `view_top` is the distance from the top of the first item to the top of the
// viewport; Clay scroll positions are `y <= 0` (content moves up as y decreases).
package vlist

import "core:math"

// A remembered height is valid only for the `sig` it was measured with (wrapping/grouping
// inputs such as text length, day separator, grouped header); a different sig = unknown.
Entry :: struct {
	h:   f32,
	sig: u32,
}

Cache :: struct {
	entries: map[u32]Entry, // message key -> measured height (heap, long-lived)
	width:   f32, // content width the heights were measured at
}

// Entries beyond this are dropped wholesale (messages scrolled out of the window linger).
CACHE_MAX_ENTRIES :: 4096
WIDTH_EPS :: 0.5
DEFAULT_ESTIMATE :: 72

cache_destroy :: proc(c: ^Cache) {
	delete(c.entries)
	c^ = {}
}

// Room switch.
cache_reset :: proc(c: ^Cache) {
	clear(&c.entries)
	c.width = 0
}

// Call with the current content width. Wrapping depends on it, so a change drops every
// height. Returns true if the cache was reset.
cache_set_width :: proc(c: ^Cache, width: f32) -> bool {
	if math.abs(width - c.width) <= WIDTH_EPS {return false}
	clear(&c.entries)
	c.width = width
	return true
}

cache_put :: proc(c: ^Cache, key, sig: u32, h: f32) {
	if c.entries == nil {c.entries = make(map[u32]Entry)}
	if len(c.entries) >= CACHE_MAX_ENTRIES {clear(&c.entries)}
	c.entries[key] = {h, sig}
}

cache_get :: proc(c: ^Cache, key, sig: u32) -> (h: f32, ok: bool) {
	e, found := c.entries[key]
	if !found || e.sig != sig {return 0, false}
	return e.h, true
}

Item :: struct {
	key:   u32,
	sig:   u32,
	est:   f32, // caller's height guess from the item's own content (0: none)
	h:     f32, // filled by resolve_heights
	known: bool, // h was measured (not estimated)
}

// Fill `h` of every item from the cache. Unknown items use their own `est`; without one, the
// mean of the known heights (DEFAULT_ESTIMATE if none are known). Prefer `est`: a mean moves
// whenever another item is measured, so every unmeasured item above the viewport changes
// height at once and anchoring chases a moving target (lists mixing tall and short items).
// Returns the total height.
resolve_heights :: proc(c: ^Cache, items: []Item) -> (total: f32) {
	sum: f32
	n := 0
	for &it in items {
		it.h, it.known = cache_get(c, it.key, it.sig)
		if it.known {
			sum += it.h
			n += 1
		}
	}
	est := f32(DEFAULT_ESTIMATE) if n == 0 else sum / f32(n)
	for &it in items {
		if !it.known {it.h = it.est if it.est > 0 else est}
		total += it.h
	}
	return
}

Range :: struct {
	first, last:   int, // inclusive; last < first when empty
	top_spacer:    f32, // summed heights of items [0, first)
	bottom_spacer: f32, // summed heights of items (last, n)
	total:         f32,
}

// Items to lay out: those intersecting [view_top, view_top + view_h] widened by `margin` on
// both sides, capped to `max_items` (trimming the end farthest from the viewport). Heights
// must be resolved. An empty list or a viewport past the content yields an empty/clamped range.
visible_range :: proc(items: []Item, view_top, view_h, margin: f32, max_items: int) -> (r: Range) {
	n := len(items)
	r.first, r.last = 0, -1
	for it in items {r.total += it.h}
	if n == 0 {return}
	lo, hi := view_top - margin, view_top + view_h + margin
	vis_first, vis_last := -1, -1 // strictly intersecting the viewport
	first, last := -1, -1
	y: f32
	for it, i in items {
		top, bottom := y, y + it.h
		y = bottom
		if bottom > lo && top < hi {
			if first < 0 {first = i}
			last = i
		}
		if bottom > view_top && top < view_top + view_h {
			if vis_first < 0 {vis_first = i}
			vis_last = i
		}
	}
	if first < 0 {
		// Viewport (and margin) entirely below or above the content: show the nearest end.
		first = n - 1 if view_top > 0 else 0
		last = first
		vis_first, vis_last = first, first
	}
	if vis_first < 0 {vis_first, vis_last = first, last}
	for last - first + 1 > max_items && max_items > 0 {
		// Trim whichever end is farther from the visible block, never the visible block.
		below := last - vis_last
		above := vis_first - first
		if below >= above && below > 0 {
			last -= 1
		} else if above > 0 {
			first += 1
		} else {
			break
		}
	}
	r.first, r.last = first, last
	for it, i in items {
		if i < first {r.top_spacer += it.h} else if i > last {r.bottom_spacer += it.h}
	}
	return
}

// Distance from the first item's top to the viewport top that shows the end of the list.
bottom_view_top :: proc(total, view_h: f32) -> f32 {
	return max(0, total - view_h)
}

// Scroll offset (<= 0) that puts the bottom of the content at the bottom of the viewport.
pin_scroll_y :: proc(view_h, content_h: f32) -> f32 {
	return min(0, view_h - content_h)
}

at_bottom :: proc(y, view_h, content_h: f32) -> bool {
	return content_h <= view_h + 1 || y <= view_h - content_h + 4
}

near_top :: proc(y, px: f32) -> bool {
	return -y < px
}

near_bottom :: proc(y, view_h, content_h, px: f32) -> bool {
	return -y > max(0, content_h - view_h) - px
}

// Offset of item `key`'s top from the first item's top, using the resolved heights.
offset_of :: proc(items: []Item, key: u32) -> (off: f32, ok: bool) {
	for it in items {
		if it.key == key {return off, true}
		off += it.h
	}
	return 0, false
}

// Scroll offset (<= 0) that places item `key` `want_rel` below the container top, given the
// content that precedes the first item (`lead`: padding + notes). Used right after items
// were prepended/trimmed so the anchor is inside the next layout's range.
anchor_scroll_y :: proc(items: []Item, key: u32, lead, want_rel: f32) -> (y: f32, ok: bool) {
	off := offset_of(items, key) or_return
	return min(0, want_rel - (lead + off)), true
}

// After a layout: the anchor is at `rel_new` but should be at `want`. Returns the corrected
// scroll offset (clamped to the content) and whether it moved enough to need a relayout.
anchor_correction :: proc(y, want, rel_new, view_h, content_h: f32) -> (new_y: f32, changed: bool) {
	new_y = clamp(y + want - rel_new, min(0, view_h - content_h), 0)
	changed = math.abs(new_y - y) > 0.5
	return
}

// `want_rel` for anchor_scroll_y / anchor_correction that centres an item of height `item_h` in
// the viewport (its top at the viewport top when it is taller than the viewport).
center_rel :: proc(view_h, item_h: f32) -> f32 {
	return max(0, (view_h - item_h) / 2)
}
