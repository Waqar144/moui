package backend

// Text: fonts, measuring and drawing of runs without emoji (emoji.odin splits them off), with a
// bounded width cache for measuring. Shaping, rasterizing and drawing are in text_ft.odin
// (FreeType + HarfBuzz built from source, shape cache, glyph atlas). See docs/ALLOCATORS.md
// ("SDL / FreeType / HarfBuzz").
//
// Fonts are a list of Font_Def handed to text_init; a Clay fontId is an index into it.
//
// HiDPI: the UI works in logical units. Fonts are opened at `size * density` pixels so glyphs
// are crisp; measuring returns pixel width / density (logical). Drawing takes logical
// coordinates and multiplies them by the density.

import "core:hash"
import "core:log"
import "core:mem/virtual"
import "core:os"
import "core:path/filepath"
import "core:strings"
import sdl "vendor:sdl3"

MEASURE_CACHE_CAP :: 16384 // power of two; direct mapped
MAX_FONTS :: 64

// One font: file (relative to the assets dir given to text_init) and size in logical px.
// Entries with the same file and size share one opened font.
Font_Def :: struct {
	path: cstring,
	size: f32,
}

// Color emoji font: the copy build.py downloads into <assets>/fonts first, then system copies.
EMOJI_FONT_FILE :: "fonts/NotoColorEmoji.ttf"
EMOJI_FONT_PATHS :: [?]string{"/usr/share/fonts/noto/NotoColorEmoji.ttf", "/usr/share/fonts/truetype/noto/NotoColorEmoji.ttf"}

Measure_Entry :: struct {
	key: u64,
	n:   u32,
	w:   f32, // logical width
}

File_Bytes :: struct {
	path:   string,
	data:   []byte,
	mapped: bool, // data is a read-only file mapping (unmap_file), else it lives in text_state.arena
}

Text_State :: struct {
	arena:      virtual.Arena, // path strings (+ font file bytes if mapping failed): lifetime = app
	files:      [dynamic]File_Bytes,
	defs:       [MAX_FONTS]Font_Def, // paths cloned into `arena`
	n_fonts:    int,
	emoji_path: string,
	emoji:      Emoji_Font, // color emoji (see emoji.odin)
	renderer:   ^sdl.Renderer,
	density:    f32,
	resized:    bool, // a font's size changed since the fonts were opened (text_set_font_size)
	inited:     bool,
	draws:      int, // text draws since the last reset (stats)
}

text_state: Text_State
measure_cache: [MEASURE_CACHE_CAP]Measure_Entry

// Logical -> pixel factor used by the renderer (1 in tests / before init).
render_density :: proc() -> f32 {
	return text_state.density if text_state.density > 0 else 1
}

@(private)
text_key :: proc(font_id: u16, size: u16, text: string) -> u64 {
	seed := u64(font_id) << 32 | u64(size) << 16 | u64(len(text)) | 1 << 63
	return hash.fnv64a(transmute([]byte)text, seed)
}

// ---- fonts ----

// Bytes of the font file `path`, mapped read-only once (pages are loaded only when FreeType or
// HarfBuzz touch them: of the emoji font just the tables and the glyphs drawn). Falls back to
// reading the whole file into text_state.arena if mapping fails.
@(private)
font_file :: proc(path: string) -> (data: []byte, ok: bool) {
	for f in text_state.files {
		if f.path == path {return f.data, true}
	}
	a := virtual.arena_allocator(&text_state.arena)
	mapped := true
	bytes, merr := virtual.map_file_from_path(path, {.Read})
	if merr != nil || len(bytes) == 0 {
		if merr != nil {log.warnf("assets: could not map font %s (%v), reading it", path, merr)}
		mapped = false
		err: os.Error
		bytes, err = os.read_entire_file(path, a)
		if err != nil {
			log.errorf("assets: could not read font %s", path)
			return nil, false
		}
	}
	append(&text_state.files, File_Bytes{path = strings.clone(path, a), data = bytes, mapped = mapped})
	return bytes, true
}

// Unmaps the font files and forgets them; the FreeType faces and HarfBuzz blobs over them must be
// closed first. The arena (paths, read files) is destroyed by the caller.
@(private)
font_files_release :: proc() {
	for f in text_state.files {
		if f.mapped {virtual.unmap_file(f.data)}
	}
	delete(text_state.files)
	text_state.files = nil
}

// Bytes of font `id` (text_state.defs) under `assets`.
@(private)
font_def_file :: proc(assets: string, id: int) -> (data: []byte, ok: bool) {
	path, _ := filepath.join({assets, string(text_state.defs[id].path)}, context.temp_allocator)
	return font_file(path)
}

// First font id before `id` with the same file and size (they share one opened font), or -1.
@(private)
font_shared_with :: proc(id: int) -> int {
	def := text_state.defs[id]
	for prev, prev_id in text_state.defs[:id] {
		if prev.size == def.size && string(prev.path) == string(def.path) {return prev_id}
	}
	return -1
}

// Forgets every shaped run, cached text object and measurement.
text_cache_clear :: proc() {
	ft_clear()
	for &m in measure_cache {m = {}}
	emoji_cache_clear()
}

// Path of the color emoji font (EMOJI_FONT_FILE under `assets`, else EMOJI_FONT_PATHS), or "".
find_emoji_font :: proc(assets: string, allocator := context.allocator) -> string {
	bundled, _ := filepath.join({assets, EMOJI_FONT_FILE}, context.temp_allocator)
	if os.exists(bundled) {return strings.clone(bundled, allocator)}
	for p in EMOJI_FONT_PATHS {
		if os.exists(p) {return strings.clone(p, allocator)}
	}
	return ""
}

// Fills text_state's font list and emoji font (no renderer needed).
@(private)
text_state_setup :: proc(assets: string, density: f32, fonts: []Font_Def) {
	for f, i in fonts {
		text_state.defs[i] = {strings.clone_to_cstring(string(f.path), virtual.arena_allocator(&text_state.arena)), f.size}
	}
	text_state.n_fonts = len(fonts)
	text_state.density = density
	text_state.emoji_path = find_emoji_font(assets, virtual.arena_allocator(&text_state.arena))
	if text_state.emoji_path == "" {
		log.info("text: no color emoji font found, emoji will not render")
	} else {
		emoji_font_open()
		log.infof("text: color emoji enabled (font opened: %v)", text_state.emoji.font != nil)
	}
}

// Opens `fonts` (fontId i = fonts[i], paths relative to `assets`) and the emoji font. Needs the
// SDL renderer.
text_init :: proc(renderer: ^sdl.Renderer, assets: string, density: f32, fonts: []Font_Def) -> bool {
	if len(fonts) > MAX_FONTS {
		log.errorf("text: %d fonts, at most %d", len(fonts), MAX_FONTS)
		return false
	}
	text_state_setup(assets, density, fonts)
	text_state.renderer = renderer
	text_state.inited = true // from here on text_shutdown frees what was set up
	if !ft_init(renderer) || !ft_open(assets, density) {
		text_shutdown()
		return false
	}
	text_cache_clear()
	log.infof("text: fonts ready (density %.2f)", density)
	return true
}

// Changes the size (logical px) of font `id`, e.g. to zoom a document. It takes effect at the next
// text_set_density, which reopens the fonts once for any number of changed sizes.
text_set_font_size :: proc(id: u16, size: f32) {
	if int(id) >= text_state.n_fonts || text_state.defs[id].size == size {return}
	text_state.defs[id].size = size
	text_state.resized = true
}

// Reopens the fonts if the window moved to a display with another pixel density or a font's size
// changed (text_set_font_size). Call between frames.
text_set_density :: proc(assets: string, density: f32) {
	if !text_state.inited || (density == text_state.density && !text_state.resized) {return}
	if density != text_state.density {log.infof("text: density %.2f -> %.2f", text_state.density, density)}
	text_state.resized = false
	text_cache_clear()
	text_state.density = density
	ft_close()
	if !ft_open(assets, density) {log.error("text: could not reopen fonts")}
}

text_shutdown :: proc() {
	if !text_state.inited {return}
	text_cache_clear()
	ft_shutdown()
	emoji_font_close()
	font_files_release()
	virtual.arena_destroy(&text_state.arena)
	text_state = {}
}

// ---- measuring and drawing ----

// Logical width of a run without emoji in the font `font_id`. The size is only part of the cache
// key: fonts are opened at their Font_Def size.
measure_plain :: proc(font_id: u16, size: u16, text: string) -> f32 {
	if len(text) == 0 {return 0}
	key := text_key(font_id, size, text)
	slot := &measure_cache[key & (MEASURE_CACHE_CAP - 1)]
	if slot.key == key && slot.n == u32(len(text)) {return slot.w}
	if int(font_id) >= text_state.n_fonts {return 0}
	px, ok := ft_measure(font_id, size, text)
	if !ok {return 0}
	logical := px / render_density()
	slot^ = {key, u32(len(text)), logical}
	return logical
}

// Draws a run without emoji with its top-left corner at logical (x, y).
draw_plain :: proc(font_id: u16, size: u16, text: string, x, y: f32, r, g, b, a: u8) {
	if len(text) == 0 || !text_state.inited || int(font_id) >= text_state.n_fonts {return}
	d := render_density()
	ft_draw(font_id, size, text, x * d, y * d, {r, g, b, a})
	text_state.draws += 1
}

// Memory held by the text implementation (bench / log).
Text_Memory :: struct {
	freetype_bytes, harfbuzz_bytes: int,
	shape_glyphs, atlas_glyphs:     int, // entries in use
	atlas_clears:                   int, // atlas full -> cleared, since init
}

text_memory :: proc() -> Text_Memory {
	return ft_memory()
}
