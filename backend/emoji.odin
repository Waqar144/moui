package backend

// Color emoji. Text is split into runs: plain runs go through text.odin; each emoji cluster is
// shaped with HarfBuzz (flags, keycaps, skin tones and ZWJ sequences become one ligature glyph),
// drawn at the target pixel size and cached as a small texture (direct-mapped, fixed capacity).
// Every cluster advances by EMOJI_ADVANCE em. Two font formats:
// - COLRv1 (the bundled Noto Color Emoji, vector): HarfBuzz's raster library draws the glyph;
// - CBDT (bitmap, e.g. a distribution's Noto Color Emoji, the fallback): each glyph is a PNG at
//   the 109 px strike, taken straight from the font bytes (hb_ot_color_glyph_reference_png),
//   decoded with stb_image and shrunk with stb_image_resize2 (vendor:stb/image).
// Either way the glyph's box (advance x ascender..descender, 1.25 x 1.17 em in Noto) fills the
// texture.

import "core:c"
import "core:hash"
import "core:log"
import "core:unicode/utf8"
import hb "gui:c/harfbuzz"
import sdl "vendor:sdl3"
import stbi "vendor:stb/image"

EMOJI_NATIVE_SIZE :: 109 // strike size of Noto Color Emoji
EMOJI_ADVANCE :: 1.2 // cluster width in em
EMOJI_HEIGHT :: 1.15 // drawn height in em
EMOJI_CACHE_CAP :: 512 // power of two
EMOJI_MAX_PX :: 96 // larger targets are not drawn

// The emoji font as HarfBuzz objects over the font bytes in text_state.arena (not copied).
Emoji_Font :: struct {
	blob:   hb.Blob,
	face:   hb.Face,
	font:   hb.Font, // nil: no emoji font
	buffer: hb.Buffer, // reused for every cluster (keeps its capacity)
	paint:  hb.Raster_Paint, // COLRv1 font; nil: CBDT (PNG glyphs)
	box:    [2]f32, // COLRv1: ascender, descender (font units)
}

Emoji_Entry :: struct {
	key: u64,
	n:   u32,
	tex: ^sdl.Texture, // nil: tried and failed (or empty slot)
	set: bool,
}

emoji_cache: [EMOJI_CACHE_CAP]Emoji_Entry

// Opens text_state.emoji_path; text_state.emoji.font stays nil on failure.
emoji_font_open :: proc() {
	data, ok := font_file(text_state.emoji_path)
	if !ok {return}
	e := &text_state.emoji
	e.blob = hb.blob_from_bytes(data)
	e.face = hb.face_create(e.blob, 0)
	colr := hb.ot_color_has_paint(e.face) != 0
	if !colr && hb.ot_color_has_png(e.face) == 0 {
		log.warn("text: the emoji font has neither COLRv1 nor PNG glyphs, emoji will not render")
		emoji_font_close()
		return
	}
	e.font = hb.font_create(e.face) // scale: font units
	e.buffer = hb.buffer_create()
	if colr {
		e.paint = hb.raster_paint_create_or_fail()
		fe: hb.Font_Extents
		if e.paint == nil || hb.font_get_h_extents(e.font, &fe) == 0 || fe.ascender <= fe.descender {
			log.warn("text: cannot set up the COLRv1 emoji font, emoji will not render")
			emoji_font_close()
			return
		}
		e.box = {f32(fe.ascender), f32(fe.descender)}
	} else {
		hb.font_set_ppem(e.font, EMOJI_NATIVE_SIZE, EMOJI_NATIVE_SIZE)
	}
}

emoji_font_close :: proc() {
	e := &text_state.emoji
	if e.paint != nil {hb.raster_paint_destroy(e.paint)}
	if e.buffer != nil {hb.buffer_destroy(e.buffer)}
	if e.font != nil {hb.font_destroy(e.font)}
	if e.face != nil {hb.face_destroy(e.face)}
	if e.blob != nil {hb.blob_destroy(e.blob)}
	e^ = {}
}

emoji_cache_clear :: proc() {
	for &e in emoji_cache {
		if e.tex != nil {sdl.DestroyTexture(e.tex)}
		e = {}
	}
}

@(private = "file")
is_emoji_base :: proc(r: rune) -> bool {
	switch {
	case r >= 0x1F000 && r <= 0x1FAFF:
		return true
	case r >= 0x2600 && r <= 0x27BF:
		return r != 0x2713 && r != 0x2714
	case r == 0x2B50 || r == 0x2B55 || r == 0x2B1B || r == 0x2B1C || r == 0x25FD || r == 0x25FE:
		return true
	case r == 0x231A || r == 0x231B || (r >= 0x23E9 && r <= 0x23F3):
		return true
	}
	return false
}

@(private = "file")
is_keycap_base :: proc(r: rune) -> bool {return (r >= '0' && r <= '9') || r == '#' || r == '*'}

// An emoji cluster starts at text[pos:]: an emoji base, a keycap ([0-9#*], optional VS16, U+20E3),
// or a non-ASCII symbol followed by VS16 (emoji presentation of a text-default symbol, like ©️ ↔️ ‼️).
@(private = "file")
emoji_start :: proc(text: string, pos: int) -> bool {
	r, n := utf8.decode_rune_in_string(text[pos:])
	if is_emoji_base(r) {return true}
	keycap := is_keycap_base(r)
	if (r < 0xA9 && !keycap) || is_cluster_extra(r) || r == 0x200D || pos + n >= len(text) {return false}
	r2, n2 := utf8.decode_rune_in_string(text[pos + n:])
	if !keycap {return r2 == 0xFE0F}
	if r2 == 0x20E3 {return true}
	if r2 != 0xFE0F || pos + n + n2 >= len(text) {return false}
	r3, _ := utf8.decode_rune_in_string(text[pos + n + n2:])
	return r3 == 0x20E3
}

@(private = "file")
is_regional :: proc(r: rune) -> bool {return r >= 0x1F1E6 && r <= 0x1F1FF}

@(private = "file")
is_cluster_extra :: proc(r: rune) -> bool {
	return r == 0xFE0F || r == 0x20E3 || (r >= 0x1F3FB && r <= 0x1F3FF) || (r >= 0xE0020 && r <= 0xE007F)
}

// Every emoji contains a byte >= 0xE2 (U+2600.. is E2 98.., U+1F000.. is F0 9F.., VS16 is EF B8 8F,
// U+20E3 is E2 83 A3); a sequence like ©️ or 1️⃣ starts one rune before it.
has_emoji :: proc(text: string) -> bool {
	for i in 0 ..< len(text) {
		if text[i] < 0xE2 {continue}
		pos := i
		if pos > 0 {
			pos -= 1 // the byte before is ASCII or the last byte of a 2-byte rune
			if text[pos] >= 0x80 && pos > 0 {pos -= 1}
		}
		for pos < len(text) {
			if emoji_start(text, pos) {return true}
			_, n := utf8.decode_rune_in_string(text[pos:])
			pos += n
		}
		return false
	}
	return false
}

// End of the emoji cluster starting at `pos` (emoji_start(text, pos) holds).
@(private = "file")
cluster_end :: proc(text: string, pos: int) -> int {
	r, n := utf8.decode_rune_in_string(text[pos:])
	end := pos + n
	if is_regional(r) {
		if r2, n2 := utf8.decode_rune_in_string(text[end:]); end < len(text) && is_regional(r2) {end += n2}
	}
	for end < len(text) {
		r2, n2 := utf8.decode_rune_in_string(text[end:])
		if is_cluster_extra(r2) {
			end += n2
		} else if r2 == 0x200D {
			end += n2
			if end < len(text) && emoji_start(text, end) {
				_, n3 := utf8.decode_rune_in_string(text[end:])
				end += n3
			}
		} else {
			break
		}
	}
	return end
}

// Next segment of `text` from `pos`: a plain run or one emoji cluster (drawn as one image).
next_segment :: proc(text: string, pos: int) -> (end: int, emoji: bool) {
	if emoji_start(text, pos) {return cluster_end(text, pos), true}
	_, n := utf8.decode_rune_in_string(text[pos:])
	end = pos + n
	for end < len(text) && !emoji_start(text, end) {
		_, n2 := utf8.decode_rune_in_string(text[end:])
		end += n2
	}
	return end, false
}

@(private = "file")
emoji_advance :: proc(size: u16) -> f32 {return f32(size) * EMOJI_ADVANCE}

// Renders `cluster` into `out` as tw x th RGBA pixels (straight alpha). False if the emoji
// font has no image for it (no font, unknown codepoint, .notdef).
@(private)
emoji_rgba :: proc(cluster: string, tw, th: int, out: []u8) -> bool {
	e := &text_state.emoji
	if e.font == nil || len(out) < tw * th * 4 {return false}
	hb.buffer_reset(e.buffer)
	hb.buffer_add_utf8(e.buffer, raw_data(cluster), c.int(len(cluster)), 0, c.int(len(cluster)))
	hb.buffer_guess_segment_properties(e.buffer)
	hb.shape(e.font, e.buffer, nil, 0)
	// A known sequence is one ligature glyph. An unknown one (e.g. a ZWJ sequence the font
	// lacks) stays several glyphs: draw the first.
	infos, _ := hb.glyphs(e.buffer)
	if len(infos) == 0 || infos[0].codepoint == 0 {return false}
	if e.paint != nil {return emoji_paint(infos[0].codepoint, tw, th, out)}
	png := hb.ot_color_glyph_reference_png(e.font, infos[0].codepoint)
	defer hb.blob_destroy(png)
	n: c.uint
	data := hb.blob_get_data(png, &n)
	if data == nil || n == 0 {return false}
	w, h, ch: c.int
	pixels := stbi.load_from_memory(data, c.int(n), &w, &h, &ch, 4)
	if pixels == nil {return false}
	defer stbi.image_free(pixels)
	resized := stbi.resize_uint8_srgb(pixels, auto_cast w, auto_cast h, i64(w) * 4, raw_data(out), auto_cast tw, auto_cast th, i64(tw) * 4, .RGBA)
	return resized != nil
}

// COLRv1: draws `glyph`'s box onto tw x th pixels; hb-raster's premultiplied BGRA (rows bottom-up)
// becomes straight RGBA, top row first.
@(private = "file")
emoji_paint :: proc(glyph: hb.Codepoint, tw, th: int, out: []u8) -> bool {
	e := &text_state.emoji
	adv := f32(hb.font_get_glyph_h_advance(e.font, glyph))
	if adv <= 0 {return false}
	sx, sy := f32(tw) / adv, f32(th) / (e.box[0] - e.box[1])
	hb.raster_paint_set_transform(e.paint, sx, 0, 0, sy, 0, -e.box[1] * sy)
	ext := hb.Raster_Extents{width = c.uint(tw), height = c.uint(th), stride = c.uint(tw * 4)}
	hb.raster_paint_set_extents(e.paint, &ext)
	if hb.raster_paint_glyph_or_fail(e.paint, e.font, glyph) == 0 {
		hb.raster_paint_clear(e.paint)
		return false
	}
	img := hb.raster_paint_render(e.paint)
	if img == nil {return false}
	defer hb.raster_paint_recycle_image(e.paint, img)
	got: hb.Raster_Extents
	hb.raster_image_get_extents(img, &got)
	src := hb.raster_image_get_buffer(img)
	if src == nil || int(got.width) != tw || int(got.height) != th {return false}
	for y in 0 ..< th {
		row := src[(th - 1 - y) * int(got.stride):]
		for x in 0 ..< tw {
			b, g, r, a := u32(row[x * 4]), u32(row[x * 4 + 1]), u32(row[x * 4 + 2]), u32(row[x * 4 + 3])
			o := out[(y * tw + x) * 4:]
			if a == 0 {
				o[0], o[1], o[2], o[3] = 0, 0, 0, 0
				continue
			}
			o[0], o[1], o[2], o[3] = u8(min(r * 255 / a, 255)), u8(min(g * 255 / a, 255)), u8(min(b * 255 / a, 255)), u8(a)
		}
	}
	return true
}

// Texture for one cluster at `size` (logical px); nil if it cannot be rendered.
@(private)
emoji_texture :: proc(cluster: string, size: u16) -> ^sdl.Texture {
	d := render_density()
	key := hash.fnv64a(transmute([]byte)cluster, u64(size) << 16 | u64(d * 100) | 1 << 62)
	e := &emoji_cache[key & (EMOJI_CACHE_CAP - 1)]
	if e.set && e.key == key && e.n == u32(len(cluster)) {return e.tex}
	if e.tex != nil {sdl.DestroyTexture(e.tex)}
	e^ = {
		key = key,
		n   = u32(len(cluster)),
		set = true,
	}
	tw, th := c.int(emoji_advance(size) * d + 0.5), c.int(f32(size) * EMOJI_HEIGHT * d + 0.5)
	if tw <= 0 || th <= 0 || tw > EMOJI_MAX_PX || th > EMOJI_MAX_PX {return nil}
	out: [EMOJI_MAX_PX * EMOJI_MAX_PX * 4]u8
	if !emoji_rgba(cluster, int(tw), int(th), out[:]) {return nil}
	tex := sdl.CreateTexture(text_state.renderer, .RGBA32, .STATIC, tw, th)
	if tex == nil {return nil}
	_ = sdl.UpdateTexture(tex, nil, raw_data(out[:]), tw * 4)
	_ = sdl.SetTextureScaleMode(tex, .LINEAR)
	_ = sdl.SetTextureBlendMode(tex, sdl.BLENDMODE_BLEND)
	e.tex = tex
	return tex
}

// Logical width of `text` in font `font_id`, emoji clusters included (a widgets.Text_Measurer).
measure_string :: proc(font_id: u16, size: u16, text: string) -> f32 {
	if !has_emoji(text) {return measure_plain(font_id, size, text)}
	w: f32
	for pos := 0; pos < len(text); {
		end, emoji := next_segment(text, pos)
		w += emoji_advance(size) if emoji else measure_plain(font_id, size, text[pos:end])
		pos = end
	}
	return w
}

// Draws `text` with its top-left corner at logical (x, y).
draw_text :: proc(font_id: u16, size: u16, text: string, x, y: f32, r, g, b, a: u8) {
	if !has_emoji(text) {
		draw_plain(font_id, size, text, x, y, r, g, b, a)
		return
	}
	d := render_density()
	cx := x
	for pos := 0; pos < len(text); {
		end, emoji := next_segment(text, pos)
		seg := text[pos:end]
		if emoji {
			if tex := emoji_texture(seg, size); tex != nil {
				// Centered in the text's line box (about 1.36 em tall).
				w, h := f32(tex.w), f32(tex.h)
				_ = sdl.SetTextureAlphaMod(tex, a)
				dst := sdl.FRect{f32(int(cx * d + 0.5)), f32(int((y + f32(size) * 0.1) * d + 0.5)), w, h}
				_ = sdl.RenderTexture(text_state.renderer, tex, nil, &dst)
			}
			cx += emoji_advance(size)
		} else {
			draw_plain(font_id, size, seg, cx, y, r, g, b, a)
			cx += measure_plain(font_id, size, seg)
		}
		pos = end
	}
}
