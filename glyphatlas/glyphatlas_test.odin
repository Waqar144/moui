package glyphatlas

import "core:testing"

@(private = "file")
overlaps :: proc(a, b: Rect) -> bool {
	// Compared with padding: a glyph's padding must not hold another glyph either.
	return a.x < b.x + b.w + PADDING && b.x < a.x + a.w + PADDING && a.y < b.y + b.h + PADDING && b.y < a.y + a.h + PADDING
}

@(test)
fills_without_overlap_until_full :: proc(t: ^testing.T) {
	a := make_atlas(128, 128)
	rects: [dynamic]Rect
	defer delete(rects)
	sizes := [?][2]int{{7, 12}, {9, 14}, {5, 5}, {12, 18}, {3, 13}, {10, 10}, {8, 21}}
	for i := 0;; i += 1 {
		s := sizes[i % len(sizes)]
		r, ok := insert(&a, s[0], s[1])
		if !ok {break}
		testing.expect_value(t, r.w, s[0])
		testing.expect_value(t, r.h, s[1])
		testing.expectf(t, r.x >= 0 && r.y >= 0 && r.x + r.w + PADDING <= 128 && r.y + r.h + PADDING <= 128, "%v outside", r)
		for o in rects {
			testing.expectf(t, !overlaps(o, r), "%v overlaps %v", r, o)
		}
		append(&rects, r)
	}
	// About half the area or more is used (shelves waste some).
	area := 0
	for r in rects {area += (r.w + PADDING) * (r.h + PADDING)}
	testing.expectf(t, area > 128 * 128 / 2, "only %d of %d px used by %d rects", area, 128 * 128, len(rects))
}

@(test)
clear_starts_over :: proc(t: ^testing.T) {
	a := make_atlas(32, 32)
	n := 0
	for {
		if _, ok := insert(&a, 10, 10); !ok {break}
		n += 1
	}
	testing.expect_value(t, n, 4) // 11 x 11 with padding: 2 per row, 2 rows
	clear(&a)
	r, ok := insert(&a, 10, 10)
	testing.expect(t, ok)
	testing.expect_value(t, r, Rect{0, 0, 10, 10})
}

@(test)
oversized_and_empty :: proc(t: ^testing.T) {
	a := make_atlas(64, 64)
	_, ok := insert(&a, 64, 10) // no room for the padding
	testing.expect(t, !ok)
	_, ok = insert(&a, 10, 100)
	testing.expect(t, !ok)
	r: Rect
	r, ok = insert(&a, 0, 0) // a space: nothing to store
	testing.expect(t, ok)
	testing.expect_value(t, r.w * r.h, 0)
	testing.expect_value(t, a.n, 0)
}

@(test)
shelves_are_reused_by_similar_heights :: proc(t: ^testing.T) {
	a := make_atlas(256, 256)
	r1, _ := insert(&a, 10, 20)
	r2, _ := insert(&a, 10, 18) // fits the 21 px shelf
	r3, _ := insert(&a, 10, 6) // too small for it: own shelf
	testing.expect_value(t, r2.y, r1.y)
	testing.expect(t, r3.y != r1.y)
	testing.expect_value(t, a.n, 2)
}
