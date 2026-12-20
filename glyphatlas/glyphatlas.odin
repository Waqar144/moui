// Shelf packer for a glyph atlas (pure, no SDL): rectangles go left to right on horizontal
// shelves; a new shelf opens below the last one. Nothing is freed individually: when a
// rectangle does not fit, the caller clears the whole atlas and starts over (glyphs are
// re-rasterized when next drawn). Every rectangle keeps PADDING empty pixels to its right and
// below, so linear filtering never bleeds a neighbour in.
package glyphatlas

PADDING :: 1
MAX_SHELVES :: 256

Shelf :: struct {
	y, h: int, // top and height (padding included)
	x:    int, // next free column
}

Atlas :: struct {
	w, h:    int,
	shelves: [MAX_SHELVES]Shelf,
	n:       int,
}

Rect :: struct {
	x, y, w, h: int,
}

make_atlas :: proc(w, h: int) -> Atlas {
	return {w = w, h = h}
}

clear :: proc(a: ^Atlas) {
	a.n = 0
}

// Space for a w x h rectangle, or ok = false if the atlas is full (or the rectangle is larger
// than the atlas). Empty rectangles take no space.
insert :: proc(a: ^Atlas, w, h: int) -> (r: Rect, ok: bool) {
	if w <= 0 || h <= 0 {return {0, 0, max(w, 0), max(h, 0)}, true}
	pw, ph := w + PADDING, h + PADDING
	if pw > a.w || ph > a.h {return {}, false}
	// Best fit: the shortest shelf that is tall enough and has room, not more than ~1.5x too
	// tall (a 40 px shelf full of 10 px glyphs would waste most of it).
	best := -1
	for s, i in a.shelves[:a.n] {
		if s.h < ph || s.h > ph + ph / 2 + 2 || a.w - s.x < pw {continue}
		if best < 0 || s.h < a.shelves[best].h {best = i}
	}
	if best < 0 {
		bottom := 0
		if a.n > 0 {bottom = a.shelves[a.n - 1].y + a.shelves[a.n - 1].h}
		if a.n == MAX_SHELVES || a.h - bottom < ph {return {}, false}
		a.shelves[a.n] = {
			y = bottom,
			h = ph,
		}
		best = a.n
		a.n += 1
	}
	s := &a.shelves[best]
	r = {s.x, s.y, w, h}
	s.x += pw
	return r, true
}

// Fraction of the atlas rows taken by shelves (0..1), for stats.
used_rows :: proc(a: ^Atlas) -> f32 {
	if a.n == 0 || a.h == 0 {return 0}
	last := a.shelves[a.n - 1]
	return f32(last.y + last.h) / f32(a.h)
}
