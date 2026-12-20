package backend

// Text through FreeType + HarfBuzz, built from source (third_party/freetype,
// third_party/harfbuzz), tuned for crisp text at 1x:
// - fonts at FT_Set_Char_Size(size * density, 72 dpi);
// - FreeType's autohinter, light mode (FT_LOAD_FLAGS): heights (baseline, x-height, horizontal
//   stems) snap to whole pixels, glyph shapes keep their horizontal proportions;
// - whole-pixel pen positions: HarfBuzz shapes with the hinted advances (a sub-font whose
//   h_advance is ft_advance), GPOS kerning on top, each pen position rounded and nudged by the
//   autohinter's lsb/rsb deltas (even spacing between hinted glyphs);
// - the baseline sits `ascent` below the run's top, ascent = ceil(ascender * y_scale); ink left of
//   or above the origin shifts the run (Shaped_Box), so nothing is drawn outside the measured box;
// - coverage goes through a contrast curve that depends on the text's brightness
//   (Contrast): light text (on dark) gets thinner edges, dark text (on light) firmer ones, grays
//   stay as they are. Each glyph is rasterized once per contrast class it is drawn in;
// - coverage is drawn as white + alpha from an atlas texture, tinted by the vertex colour,
//   SDL_BLENDMODE_BLEND, nearest sampling (glyphs are drawn 1:1).
//
// Bounded memory (see docs/ALLOCATORS.md): a fixed number of faces; a shape cache of
// FT_SHAPE_CAP runs whose glyphs live in one fixed array (FT_SHAPE_BYTES), cleared all at once
// when full; one atlas texture, cleared (and refilled as glyphs are drawn) when full; fixed
// vertex buffers. After warm-up, drawing allocates nothing: one hb_buffer is reused, FreeType
// reuses its glyph slot, coverage goes straight into the atlas.

import "core:c"
import "core:log"
import "core:math"
import "gui:glyphatlas"
import ft "gui:c/freetype"
import hb "gui:c/harfbuzz"
import sdl "vendor:sdl3"

FT_ATLAS_SIZE :: 1024 // atlas texture, pixels per side
FT_SHAPE_CAP :: 2048 // shaped runs in the cache
FT_SHAPE_BUCKETS :: 4096 // power of two, > FT_SHAPE_CAP
FT_SHAPE_BYTES :: 4 * 1024 * 1024 // glyphs of all cached runs
FT_SHAPE_GLYPHS :: FT_SHAPE_BYTES / size_of(Shaped_Glyph)
FT_GLYPH_SLOTS :: 16384 // power of two; glyph map (open addressing)
FT_GLYPH_CAP :: FT_GLYPH_SLOTS / 2 // glyphs in the map before it is cleared with the atlas
FT_BOX_CACHE :: 1024 // glyph boxes per face; power of two, direct mapped
FT_MAX_GLYPH_PX :: 256 // larger glyph bitmaps are not drawn
FT_LOAD_FLAGS :: ft.LOAD_TARGET_LIGHT | ft.LOAD_FORCE_AUTOHINT
// Coverage exponents (alpha' = alpha^e) per contrast class: chosen by comparing renderings of
// the themes' text at 12-19 px.
FT_CONTRAST_LIGHT_TEXT :: 1.25
FT_CONTRAST_DARK_TEXT :: 0.8
FT_MAX_QUADS :: 1024 // per RenderGeometry call

Ft_Face :: struct {
	ft:      ft.Face,
	blob:    hb.Blob, // over the font bytes in text_state.arena (no copy)
	hb_face: hb.Face,
	parent:  hb.Font, // HarfBuzz's own font functions (cmap, GSUB/GPOS), 26.6 pixel units
	font:    hb.Font, // sub-font of parent with ft_advance
	ascent:  i32, // pixels
	boxes:   [FT_BOX_CACHE]Glyph_Box,
}

// One glyph of a shaped run; 26.6 units relative to the run's origin.
Shaped_Glyph :: struct {
	id:   u32,
	x, y: i32, // pen position + offset; y is up (HarfBuzz)
}

Shape_Entry :: struct {
	key:          u64,
	n:            u32, // text length
	start, count: i32, // in ft_shaped
	box:          Shaped_Box,
	chain:        i32, // bucket chain (index, -1 = end)
}

// A run's box (like SDL_ttf's TTF_Size_Internal): the glyphs' bitmaps and the advance; ink left
// of or above the origin shifts the whole run right / down.
Shaped_Box :: struct {
	width:          i32, // pixels
	shift_x, shift_y: i32, // pixels
}

// Hinted metrics of a glyph: bitmap box as FT_Load_Glyph presets it (no rendering needed),
// advance and the autohinter's side bearing changes.
Glyph_Box :: struct {
	glyph:     u32, // glyph id + 1; 0 = empty
	left, top: i16,
	w, h:      u16,
	advance:   i32, // 26.6, whole pixels
	lsb, rsb:  i16, // 26.6 (lsb_delta, rsb_delta)
}

// Contrast class of a glyph rasterization (part of its atlas key).
Contrast :: enum u8 {
	Light_Text, // on a dark background
	Mid_Text, // grays: low contrast either way, coverage as is
	Dark_Text,
}

Glyph_Entry :: struct {
	key:        u64, // 0 = empty slot
	x, y, w, h: u16, // in the atlas; w = 0: nothing to draw (space, failed)
	left, top:  i16, // bitmap offset from the pen position / baseline
}

@(private)
ft_state: struct {
	library:      ft.Library,
	faces:        [MAX_FONTS]Ft_Face,
	n_faces:      int,
	face_of:      [MAX_FONTS]i32, // font id -> faces index
	funcs:        hb.Font_Funcs, // ft_advance
	buffer:       hb.Buffer, // reused for every run
	shapes:       [FT_SHAPE_CAP]Shape_Entry,
	n_shapes:     int,
	buckets:      [FT_SHAPE_BUCKETS]i32,
	n_glyphs:     int, // used in ft_shaped
	atlas:        glyphatlas.Atlas,
	tex:          ^sdl.Texture,
	n_map:        int, // used in ft_glyph_map
	atlas_clears: int,
	shape_clears: int,
	n_quads:      int, // pending in ft_verts
	inited:       bool,
}

// Large fixed buffers.
@(private)
ft_shaped: [FT_SHAPE_GLYPHS]Shaped_Glyph
@(private)
ft_glyph_map: [FT_GLYPH_SLOTS]Glyph_Entry
@(private = "file")
ft_verts: [FT_MAX_QUADS * 4]sdl.Vertex
@(private = "file")
ft_indices: [FT_MAX_QUADS * 6]c.int
@(private = "file")
ft_upload: [FT_MAX_GLYPH_PX * FT_MAX_GLYPH_PX]u32
@(private = "file")
ft_contrast: [Contrast][256]u8 // coverage -> alpha

// Hinted advance of `glyph` (HarfBuzz font function; font_data = ^Ft_Face).
@(private = "file")
ft_advance :: proc "c" (_: hb.Font, font_data: rawptr, glyph: hb.Codepoint, _: rawptr) -> hb.Position {
	return glyph_box((^Ft_Face)(font_data), glyph).advance
}

// FT_MulFix: a * b / 65536, rounded.
@(private = "file")
mul_fix :: proc(a, b: i64) -> i64 {
	ab := a * b
	return (ab + 0x8000 - i64(ab < 0)) >> 16
}

@(private = "file")
ceil26 :: proc(x: i64) -> i64 {return ((x + 63) & ~i64(63)) / 64}

@(private)
ft_init :: proc(renderer: ^sdl.Renderer) -> bool {
	err: ft.Error
	ft_state.library, err = ft.new_library()
	if err != 0 {
		log.errorf("freetype: init failed (error %d)", err)
		return false
	}
	ft_state.funcs = hb.font_funcs_create()
	hb.font_funcs_set_glyph_h_advance_func(ft_state.funcs, ft_advance, nil, nil)
	hb.font_funcs_make_immutable(ft_state.funcs)
	ft_state.buffer = hb.buffer_create()
	ft_state.tex = sdl.CreateTexture(renderer, .RGBA32, .STATIC, FT_ATLAS_SIZE, FT_ATLAS_SIZE)
	if ft_state.tex == nil {
		log.errorf("text: atlas texture: %s", sdl.GetError())
		hb.buffer_destroy(ft_state.buffer)
		hb.font_funcs_destroy(ft_state.funcs)
		ft.Done_Library(ft_state.library)
		ft_state = {}
		return false
	}
	_ = sdl.SetTextureBlendMode(ft_state.tex, sdl.BLENDMODE_BLEND)
	_ = sdl.SetTextureScaleMode(ft_state.tex, .NEAREST)
	ft_state.atlas = glyphatlas.make_atlas(FT_ATLAS_SIZE, FT_ATLAS_SIZE)
	exps := [Contrast]f64 {
		.Light_Text = FT_CONTRAST_LIGHT_TEXT,
		.Mid_Text   = 1,
		.Dark_Text  = FT_CONTRAST_DARK_TEXT,
	}
	for &lut, k in ft_contrast {
		for &v, i in lut {v = u8(math.round(math.pow(f64(i) / 255, exps[k]) * 255))}
	}
	for q in 0 ..< FT_MAX_QUADS {
		v := c.int(q * 4)
		copy(ft_indices[q * 6:][:6], []c.int{v, v + 1, v + 2, v, v + 2, v + 3})
	}
	ft_state.inited = true
	ft_clear()
	return true
}

@(private)
ft_shutdown :: proc() {
	if !ft_state.inited {return}
	ft_close()
	if ft_state.tex != nil {sdl.DestroyTexture(ft_state.tex)}
	hb.buffer_destroy(ft_state.buffer)
	hb.font_funcs_destroy(ft_state.funcs)
	ft.Done_Library(ft_state.library)
	ft_state = {}
}

// Opens text_state's fonts at `density`. On failure no face is left open (ft_shape draws nothing).
@(private)
ft_open :: proc(assets: string, density: f32) -> bool {
	if !ft_open_faces(assets, density) {
		ft_close()
		return false
	}
	return true
}

@(private = "file")
ft_open_faces :: proc(assets: string, density: f32) -> bool {
	for id in 0 ..< text_state.n_fonts {
		if prev := font_shared_with(id); prev >= 0 {
			ft_state.face_of[id] = ft_state.face_of[prev]
			continue
		}
		data := font_def_file(assets, id) or_return
		f := &ft_state.faces[ft_state.n_faces]
		f^ = {}
		if e := ft.New_Memory_Face(ft_state.library, raw_data(data), ft.Long(len(data)), 0, &f.ft); e != 0 {
			log.errorf("assets: could not open font %s (FreeType error %d)", text_state.defs[id].path, e)
			return false
		}
		ft_state.face_of[id] = i32(ft_state.n_faces)
		ft_state.n_faces += 1
		size := ft.Pos(math.round(text_state.defs[id].size * density * 64))
		if e := ft.Set_Char_Size(f.ft, 0, size, 72, 72); e != 0 {
			log.errorf("assets: font %s: size %d/64 (FreeType error %d)", text_state.defs[id].path, size, e)
			return false
		}
		m := f.ft.size.metrics
		f.ascent = i32(ceil26(mul_fix(i64(f.ft.ascender), i64(m.y_scale))))
		// HarfBuzz in 26.6 pixel units, like hb_ft_font_changed.
		upem := i64(f.ft.units_per_em)
		xs, ys := c.int((i64(m.x_scale) * upem + 1 << 15) >> 16), c.int((i64(m.y_scale) * upem + 1 << 15) >> 16)
		f.blob = hb.blob_from_bytes(data)
		f.hb_face = hb.face_create(f.blob, 0)
		f.parent = hb.font_create(f.hb_face)
		hb.font_set_scale(f.parent, xs, ys)
		hb.font_set_ppem(f.parent, c.uint(m.x_ppem), c.uint(m.y_ppem))
		f.font = hb.font_create_sub_font(f.parent)
		hb.font_set_funcs(f.font, ft_state.funcs, f, nil)
	}
	return true
}

@(private)
ft_close :: proc() {
	ft_clear()
	for &f in ft_state.faces[:ft_state.n_faces] {
		if f.font != nil {hb.font_destroy(f.font)}
		if f.parent != nil {hb.font_destroy(f.parent)}
		if f.hb_face != nil {hb.face_destroy(f.hb_face)}
		if f.blob != nil {hb.blob_destroy(f.blob)}
		if f.ft != nil {ft.Done_Face(f.ft)}
		f = {}
	}
	ft_state.n_faces = 0
}

@(private = "file")
shape_cache_reset :: proc() {
	ft_state.n_shapes = 0
	ft_state.n_glyphs = 0
	for &b in ft_state.buckets {b = -1}
}

// Pending quads drawn, then the atlas and glyph map emptied.
@(private = "file")
atlas_reset :: proc() {
	flush_quads()
	glyphatlas.clear(&ft_state.atlas)
	for &e in ft_glyph_map {e = {}}
	ft_state.n_map = 0
}

// Forgets every shaped run and every glyph in the atlas.
@(private)
ft_clear :: proc() {
	if !ft_state.inited {return}
	shape_cache_reset()
	atlas_reset()
}

// The run `text` in font `font_id`, shaped (cached).
@(private)
ft_shape :: proc(font_id: u16, size: u16, text: string) -> (glyphs: []Shaped_Glyph, box: Shaped_Box, ok: bool) {
	if !ft_state.inited || ft_state.n_faces == 0 {return}
	key := text_key(font_id, size, text)
	for b := ft_state.buckets[key & (FT_SHAPE_BUCKETS - 1)]; b >= 0; {
		e := &ft_state.shapes[b]
		if e.key == key && e.n == u32(len(text)) {return ft_shaped[e.start:][:e.count], e.box, true}
		b = e.chain
	}
	f := &ft_state.faces[ft_state.face_of[font_id]]
	buf := ft_state.buffer
	hb.buffer_reset(buf)
	hb.buffer_add_utf8(buf, raw_data(text), c.int(len(text)), 0, c.int(len(text)))
	hb.buffer_guess_segment_properties(buf)
	hb.shape(f.font, buf, nil, 0)
	infos, pos := hb.glyphs(buf)
	n := min(len(infos), FT_SHAPE_GLYPHS) // longer: drawn cut off
	if ft_state.n_shapes == FT_SHAPE_CAP || ft_state.n_glyphs + n > FT_SHAPE_GLYPHS {
		shape_cache_reset()
		ft_state.shape_clears += 1
	}
	start := ft_state.n_glyphs
	x: i32 // pen, whole pixels
	prev_rsb: i32
	min_x, max_x, min_y: i32
	for i in 0 ..< n {
		gb := glyph_box(f, infos[i].codepoint)
		// The autohinter moved this glyph's left edge and the previous one's right edge: take
		// a pixel off / add one when the gap between them changed by half a pixel or more.
		if i > 0 {
			if d := prev_rsb - i32(gb.lsb); d > 32 {x -= 64} else if d < -31 {x += 64}
		}
		prev_rsb = i32(gb.rsb)
		g := Shaped_Glyph{infos[i].codepoint, x + round26(pos[i].x_offset), round26(pos[i].y_offset)}
		ft_shaped[start + i] = g
		x += round26(pos[i].x_advance) // hinted advance + kerning
		gx := g.x >> 6 + i32(gb.left)
		gy := (f.ascent * 64 - g.y) >> 6 - i32(gb.top)
		min_x, max_x, min_y = min(min_x, gx), max(max_x, gx + i32(gb.w)), min(min_y, gy)
	}
	max_x = max(max_x, x >> 6)
	box = {max_x - min_x, -min_x, -min_y}
	ft_state.n_glyphs += n
	idx := i32(ft_state.n_shapes)
	ft_state.n_shapes += 1
	slot := &ft_state.buckets[key & (FT_SHAPE_BUCKETS - 1)]
	ft_state.shapes[idx] = {
		key     = key,
		n       = u32(len(text)),
		start   = i32(start),
		count   = i32(n),
		box     = box,
		chain   = slot^,
	}
	slot^ = idx
	return ft_shaped[start:][:n], box, true
}

// Pixel width of `text` in font `font_id` (see Shaped_Box).
@(private)
ft_measure :: proc(font_id: u16, size: u16, text: string) -> (px: f32, ok: bool) {
	_, box := ft_shape(font_id, size, text) or_return
	return f32(box.width), true
}

// x rounded to whole pixels (26.6).
@(private = "file")
round26 :: proc "contextless" (x: i32) -> i32 {return (x + 32) & ~i32(63)}

// Hinted metrics of glyph `id` (cached per face).
@(private = "file")
glyph_box :: proc "contextless" (f: ^Ft_Face, id: u32) -> Glyph_Box {
	b := &f.boxes[id & (FT_BOX_CACHE - 1)]
	if b.glyph == id + 1 {return b^}
	b^ = {
		glyph = id + 1,
	}
	if ft.Load_Glyph(f.ft, c.uint(id), FT_LOAD_FLAGS) == 0 {
		slot := f.ft.glyph
		b.left, b.top = i16(slot.bitmap_left), i16(slot.bitmap_top)
		b.w, b.h = u16(slot.bitmap.width), u16(slot.bitmap.rows)
		b.advance = round26(i32(slot.advance.x))
		b.lsb, b.rsb = i16(slot.lsb_delta), i16(slot.rsb_delta)
	}
	return b^
}

// Home slot of a glyph map key (Fibonacci hashing spreads neighbouring glyph ids).
@(private = "file")
glyph_slot :: proc(key: u64) -> u64 {return (key * 0x9E3779B97F4A7C15) >> (64 - 14)}
#assert(FT_GLYPH_SLOTS == 1 << 14)

// The atlas entry of glyph `id` of face `fi` for contrast class `k`, rasterized on first use.
@(private = "file")
glyph_entry :: proc(fi: i32, id: u32, k: Contrast) -> Glyph_Entry {
	key := u64(fi + 1) << 40 | u64(k) << 32 | u64(id)
	i := glyph_slot(key)
	for ft_glyph_map[i].key != 0 {
		if ft_glyph_map[i].key == key {return ft_glyph_map[i]}
		i = (i + 1) & (FT_GLYPH_SLOTS - 1)
	}
	if ft_state.n_map >= FT_GLYPH_CAP {
		log.debugf("text: glyph map full (%d glyphs), atlas cleared", ft_state.n_map)
		atlas_reset()
		ft_state.atlas_clears += 1
		i = glyph_slot(key)
	}
	e := Glyph_Entry {
		key = key,
	}
	defer {
		ft_glyph_map[i] = e
		ft_state.n_map += 1
	}
	face := ft_state.faces[fi].ft
	if ft.Load_Glyph(face, c.uint(id), FT_LOAD_FLAGS) != 0 {return e}
	slot := face.glyph
	if slot.format != .OUTLINE {return e}
	if ft.Render_Glyph(slot, .NORMAL) != 0 {return e}
	bm := slot.bitmap
	w, h := int(bm.width), int(bm.rows)
	if bm.pixel_mode != .GRAY || w == 0 || h == 0 || w > FT_MAX_GLYPH_PX || h > FT_MAX_GLYPH_PX {return e}
	r, ok := glyphatlas.insert(&ft_state.atlas, w, h)
	if !ok {
		log.debugf("text: atlas full (%d glyphs, %.0f%% of rows), cleared", ft_state.n_map, glyphatlas.used_rows(&ft_state.atlas) * 100)
		atlas_reset()
		ft_state.atlas_clears += 1
		i = glyph_slot(key)
		r, ok = glyphatlas.insert(&ft_state.atlas, w, h)
		if !ok {return e}
	}
	// White with the coverage (through the contrast curve) as alpha (RGBA32 = bytes R, G, B, A).
	lut := &ft_contrast[k]
	for y in 0 ..< h {
		row := bm.buffer[y * int(bm.pitch):]
		for x in 0 ..< w {ft_upload[y * w + x] = u32(lut[row[x]]) << 24 | 0x00FFFFFF}
	}
	rect := sdl.Rect{c.int(r.x), c.int(r.y), c.int(w), c.int(h)}
	_ = sdl.UpdateTexture(ft_state.tex, &rect, raw_data(ft_upload[:]), c.int(w * 4))
	e.x, e.y, e.w, e.h = u16(r.x), u16(r.y), u16(w), u16(h)
	e.left, e.top = i16(slot.bitmap_left), i16(slot.bitmap_top)
	return e
}

@(private = "file")
flush_quads :: proc() {
	if ft_state.n_quads == 0 {return}
	n := c.int(ft_state.n_quads)
	ft_state.n_quads = 0
	_ = sdl.RenderGeometry(text_state.renderer, ft_state.tex, raw_data(ft_verts[:]), n * 4, raw_data(ft_indices[:]), n * 6)
}

// Draws `text` with its top-left corner at pixel (px, py).
@(private)
ft_draw :: proc(font_id: u16, size: u16, text: string, px, py: f32, color: [4]u8) {
	glyphs, box, ok := ft_shape(font_id, size, text)
	if !ok {return}
	fi := ft_state.face_of[font_id]
	// The origin snaps to a whole pixel (the one a quad at the fractional origin would start at).
	baseline := (i32(math.ceil(py - 0.5)) + box.shift_y + ft_state.faces[fi].ascent) * 64 // 26.6
	ox := (i32(math.ceil(px - 0.5)) + box.shift_x) * 64
	col := sdl.FColor{f32(color.r) / 255, f32(color.g) / 255, f32(color.b) / 255, f32(color.a) / 255}
	k := contrast_of(color)
	S :: f32(1) / FT_ATLAS_SIZE
	for g in glyphs {
		pen := ox + g.x
		e := glyph_entry(fi, g.id, k)
		if e.w == 0 {continue}
		x0 := f32(pen >> 6 + i32(e.left))
		y0 := f32((baseline - g.y) >> 6 - i32(e.top))
		x1, y1 := x0 + f32(e.w), y0 + f32(e.h)
		u0, v0 := f32(e.x) * S, f32(e.y) * S
		u1, v1 := f32(e.x + e.w) * S, f32(e.y + e.h) * S
		q := ft_verts[ft_state.n_quads * 4:][:4]
		q[0] = {{x0, y0}, col, {u0, v0}}
		q[1] = {{x1, y0}, col, {u1, v0}}
		q[2] = {{x1, y1}, col, {u1, v1}}
		q[3] = {{x0, y1}, col, {u0, v1}}
		ft_state.n_quads += 1
		if ft_state.n_quads == FT_MAX_QUADS {flush_quads()}
	}
	flush_quads()
}

// Contrast class of text drawn in `color` (by its luma).
@(private)
contrast_of :: proc(color: [4]u8) -> Contrast {
	luma := (2126 * int(color.r) + 7152 * int(color.g) + 722 * int(color.b)) / 10000
	switch {
	case luma >= 176:
		return .Light_Text
	case luma >= 96:
		return .Mid_Text
	}
	return .Dark_Text
}

@(private)
ft_memory :: proc() -> Text_Memory {
	return {
		freetype_bytes = ft.memory_stats().live_bytes,
		harfbuzz_bytes = hb.memory_stats().live_bytes,
		shape_glyphs = ft_state.n_glyphs,
		atlas_glyphs = ft_state.n_map,
		atlas_clears = ft_state.atlas_clears,
	}
}
