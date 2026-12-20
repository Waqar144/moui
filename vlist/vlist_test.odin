package vlist

import "core:testing"

mk :: proc(n: int, h: f32, c: ^Cache) -> []Item {
	items := make([]Item, n, context.temp_allocator)
	for &it, i in items {
		it.key, it.sig = u32(i + 1), 0
		if h > 0 {cache_put(c, it.key, 0, h)}
	}
	return items
}

@(test)
test_empty :: proc(t: ^testing.T) {
	c: Cache
	defer cache_destroy(&c)
	items := mk(0, 0, &c)
	testing.expect_value(t, resolve_heights(&c, items), 0)
	r := visible_range(items, 0, 500, 500, 100)
	testing.expect(t, r.last < r.first)
	testing.expect_value(t, r.total, 0)
	_, ok := anchor_scroll_y(items, 1, 0, 0)
	testing.expect(t, !ok)
}

@(test)
test_all_unknown :: proc(t: ^testing.T) {
	c: Cache
	defer cache_destroy(&c)
	items := mk(10, 0, &c)
	total := resolve_heights(&c, items)
	testing.expect_value(t, total, 10 * DEFAULT_ESTIMATE)
	for it in items {testing.expect(t, !it.known)}
	r := visible_range(items, 0, 100, 0, 100)
	testing.expect_value(t, r.first, 0)
	testing.expect_value(t, r.last, 1) // 72 + 72 > 100
	testing.expect_value(t, r.bottom_spacer, 8 * DEFAULT_ESTIMATE)
}

@(test)
test_unknown_use_mean :: proc(t: ^testing.T) {
	c: Cache
	defer cache_destroy(&c)
	items := mk(4, 0, &c)
	cache_put(&c, 1, 0, 40)
	cache_put(&c, 2, 0, 60)
	total := resolve_heights(&c, items)
	testing.expect_value(t, items[2].h, 50)
	testing.expect_value(t, total, 40 + 60 + 50 + 50)
}

@(test)
test_range_middle :: proc(t: ^testing.T) {
	c: Cache
	defer cache_destroy(&c)
	items := mk(100, 50, &c)
	resolve_heights(&c, items)
	// Viewport 1000..1300 (items 20..25), margin 300 -> 700..1600 (items 14..31).
	r := visible_range(items, 1000, 300, 300, 1000)
	testing.expect_value(t, r.first, 14)
	testing.expect_value(t, r.last, 31)
	testing.expect_value(t, r.top_spacer, 14 * 50)
	testing.expect_value(t, r.bottom_spacer, f32(100 - 32) * 50)
	testing.expect_value(t, r.top_spacer + r.bottom_spacer + f32(r.last - r.first + 1) * 50, r.total)
}

@(test)
test_range_cap :: proc(t: ^testing.T) {
	c: Cache
	defer cache_destroy(&c)
	items := mk(100, 50, &c)
	resolve_heights(&c, items)
	r := visible_range(items, 1000, 300, 1500, 10)
	testing.expect_value(t, r.last - r.first + 1, 10)
	testing.expect(t, r.first <= 20 && r.last >= 25) // visible block kept
}

@(test)
test_viewport_taller_than_content :: proc(t: ^testing.T) {
	c: Cache
	defer cache_destroy(&c)
	items := mk(3, 50, &c)
	resolve_heights(&c, items)
	r := visible_range(items, 0, 2000, 2000, 100)
	testing.expect_value(t, r.first, 0)
	testing.expect_value(t, r.last, 2)
	testing.expect_value(t, r.top_spacer + r.bottom_spacer, 0)
	testing.expect_value(t, bottom_view_top(r.total, 2000), 0)
	testing.expect_value(t, pin_scroll_y(2000, r.total + 20), 0)
	testing.expect(t, at_bottom(0, 2000, 170))
}

@(test)
test_view_past_content :: proc(t: ^testing.T) {
	c: Cache
	defer cache_destroy(&c)
	items := mk(5, 50, &c)
	resolve_heights(&c, items)
	r := visible_range(items, 10000, 300, 300, 100)
	testing.expect_value(t, r.first, 4)
	testing.expect_value(t, r.last, 4)
	r = visible_range(items, -10000, 300, 300, 100)
	testing.expect_value(t, r.first, 0)
}

@(test)
test_pin_to_bottom_and_append :: proc(t: ^testing.T) {
	c: Cache
	defer cache_destroy(&c)
	items := mk(100, 50, &c)
	total := resolve_heights(&c, items)
	view_h: f32 = 600
	vt := bottom_view_top(total, view_h)
	r := visible_range(items, vt, view_h, view_h, 1000)
	testing.expect_value(t, r.last, 99)
	testing.expect_value(t, r.bottom_spacer, 0)
	y := pin_scroll_y(view_h, total + 20)
	testing.expect(t, at_bottom(y, view_h, total + 20))
	// A new, unmeasured message is appended: estimate = mean = 50; still pinned after fix.
	more := mk(0, 0, &c)
	_ = more
	items2 := make([]Item, 101, context.temp_allocator)
	copy(items2, items)
	items2[100] = {
		key = 1000,
	}
	total2 := resolve_heights(&c, items2)
	testing.expect_value(t, total2, total + 50)
	testing.expect(t, !at_bottom(y, view_h, total2 + 20))
	y2 := pin_scroll_y(view_h, total2 + 20)
	testing.expect(t, at_bottom(y2, view_h, total2 + 20))
}

@(test)
test_width_change_resets :: proc(t: ^testing.T) {
	c: Cache
	defer cache_destroy(&c)
	testing.expect(t, cache_set_width(&c, 800)) // first width
	cache_put(&c, 1, 0, 40)
	testing.expect(t, !cache_set_width(&c, 800.2)) // within epsilon
	_, ok := cache_get(&c, 1, 0)
	testing.expect(t, ok)
	testing.expect(t, cache_set_width(&c, 700))
	_, ok = cache_get(&c, 1, 0)
	testing.expect(t, !ok)
}

@(test)
test_room_switch_and_sig :: proc(t: ^testing.T) {
	c: Cache
	defer cache_destroy(&c)
	cache_put(&c, 1, 5, 40)
	_, ok := cache_get(&c, 1, 6) // text edited / grouping changed
	testing.expect(t, !ok)
	h, ok2 := cache_get(&c, 1, 5)
	testing.expect(t, ok2 && h == 40)
	cache_reset(&c)
	_, ok = cache_get(&c, 1, 5)
	testing.expect(t, !ok)
}

@(test)
test_prepend_anchor :: proc(t: ^testing.T) {
	c: Cache
	defer cache_destroy(&c)
	// 100 measured messages (keys 1..100); user is at item 0 (y = 0, near top). 100 older
	// unmeasured messages (keys 201..300) are prepended.
	old := mk(100, 50, &c)
	items := make([]Item, 200, context.temp_allocator)
	for i in 0 ..< 100 {items[i] = {
			key = u32(201 + i),
		}}
	copy(items[100:], old)
	resolve_heights(&c, items) // unknown = mean = 50
	// Anchor (key 1) was 10px below the container top.
	y, ok := anchor_scroll_y(items, 1, 8, 10)
	testing.expect(t, ok)
	testing.expect_value(t, y, -(8 + 100 * 50) + 10)
	// The anchor is inside the next range.
	r := visible_range(items, -y - 8, 600, 600, 1000)
	testing.expect(t, r.first <= 100 && r.last >= 100)
	// After layout the anchor is 30px off (estimates differ): corrected, relayout needed.
	ny, changed := anchor_correction(y, 10, 40, 600, 20000)
	testing.expect(t, changed)
	testing.expect_value(t, ny, y - 30)
	// Already in place: no relayout.
	_, changed = anchor_correction(y, 10, 10.2, 600, 20000)
	testing.expect(t, !changed)
	// Clamped at the top of the content (no overshoot).
	ny, _ = anchor_correction(-5, 10, -300, 600, 20000)
	testing.expect_value(t, ny, 0)
	// Prepend while not at top: user was at y=-3000, anchor item key 150 (in old region).
	ay, ok2 := anchor_scroll_y(items, 201 + 50, 8, 120)
	testing.expect(t, ok2)
	testing.expect_value(t, ay, 120 - (8 + 50 * 50))
	_, ok3 := anchor_scroll_y(items, 99999, 8, 0) // anchor trimmed away
	testing.expect(t, !ok3)
}

@(test)
test_edge_triggers :: proc(t: ^testing.T) {
	testing.expect(t, near_top(0, 200))
	testing.expect(t, near_top(-199, 200))
	testing.expect(t, !near_top(-200, 200))
	// content 5000, view 600: max scroll 4400
	testing.expect(t, near_bottom(-4300, 600, 5000, 200))
	testing.expect(t, !near_bottom(-4000, 600, 5000, 200))
	testing.expect(t, near_bottom(0, 600, 300, 200)) // short list: both edges
}

// An item's own estimate is used while unmeasured, independent of other measurements.
@(test)
test_own_estimates_do_not_follow_measurements :: proc(t: ^testing.T) {
	c: Cache
	defer cache_destroy(&c)
	items := []Item{{key = 1, est = 300}, {key = 2, est = 50}, {key = 3}}
	total := resolve_heights(&c, items)
	testing.expect_value(t, items[0].h, 300)
	testing.expect_value(t, items[1].h, 50)
	testing.expect_value(t, items[2].h, DEFAULT_ESTIMATE) // no estimate, nothing known
	testing.expect_value(t, total, 300 + 50 + DEFAULT_ESTIMATE)

	cache_put(&c, 3, 0, 1000) // a very tall item gets measured
	resolve_heights(&c, items)
	testing.expect_value(t, items[0].h, 300)
	testing.expect_value(t, items[1].h, 50)
	testing.expect_value(t, items[2].h, 1000)
}

@(test)
test_center_rel :: proc(t: ^testing.T) {
	testing.expect_value(t, center_rel(400, 100), 150)
	testing.expect_value(t, center_rel(400, 600), 0)
	items := []Item{{key = 1, h = 100}, {key = 2, h = 50}, {key = 3, h = 300}}
	// Item 3 centred in a 400 px viewport, 10 px lead: its top at 50 -> y = 50 - (10 + 150).
	y, ok := anchor_scroll_y(items, 3, 10, center_rel(400, 300))
	testing.expect(t, ok)
	testing.expect_value(t, y, -110)
}
