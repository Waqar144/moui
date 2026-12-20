package backend

// Clay render commands -> SDL_Renderer. Layout and Clay commands are in logical units; every
// draw multiplies by the window's pixel density (render_density). Rounded shapes are triangle
// geometry with a ~1px anti-aliasing feather (outer vertices with alpha 0). Scratch buffers
// are fixed arrays: nothing is allocated per frame.
//
// Custom elements carry a widgets.Draw_List, replayed at the element's position (draw_list).
//
// Image elements: Clay's imageData is opaque to the renderer; the host's Image_Resolver turns
// it into an SDL texture and its size in pixels.
//
// Clay's overlayColor is drawn as opacity, not as a color mix: inside an element with an
// overlay, every color's alpha is multiplied by 1 - overlay.a / 255 (rgb ignored; nested
// overlays multiply). Used for fade-ins (widgets.overlay_opacity builds the value).

import "core:c"
import "core:math"
import clay "deps:clay"
import "gui:widgets"
import sdl "vendor:sdl3"

GEO_MAX_VERTS :: 512
GEO_MAX_INDICES :: 4096
SCISSOR_DEPTH :: 16
OVERLAY_DEPTH :: 16

@(private = "file")
faded :: proc(col: clay.Color, opacity: f32) -> clay.Color {
	return {col.r, col.g, col.b, col.a * opacity}
}

// Texture + size in pixels for a Clay image element's imageData (nil texture: not drawn).
Image_Resolver :: proc(image_data: rawptr) -> (tex: ^sdl.Texture, w, h: i32)

@(private = "file")
Geo :: struct {
	verts:   [GEO_MAX_VERTS]sdl.Vertex,
	indices: [GEO_MAX_INDICES]c.int,
	nv, ni:  int,
}

@(private = "file")
geo: Geo

@(private = "file")
fcolor :: proc(c: clay.Color, alpha_scale: f32 = 1) -> sdl.FColor {
	return {c.r / 255, c.g / 255, c.b / 255, c.a / 255 * alpha_scale}
}

@(private = "file")
geo_vertex :: proc(x, y: f32, col: sdl.FColor) -> c.int {
	geo.verts[geo.nv] = {
		position = {x, y},
		color    = col,
	}
	geo.nv += 1
	return c.int(geo.nv - 1)
}

@(private = "file")
geo_tri :: proc(a, b, d: c.int) {
	geo.indices[geo.ni], geo.indices[geo.ni + 1], geo.indices[geo.ni + 2] = a, b, d
	geo.ni += 3
}

@(private = "file")
geo_flush :: proc(r: ^sdl.Renderer) {
	if geo.ni > 0 {
		sdl.RenderGeometry(r, nil, raw_data(geo.verts[:]), c.int(geo.nv), raw_data(geo.indices[:]), c.int(geo.ni))
	}
	geo.nv, geo.ni = 0, 0
}

// Segments per quarter circle of `radius` pixels (~0.05px of deviation), 4..16.
@(private = "file")
arc_segments :: proc(radius: f32) -> int {
	if radius <= 1 {return 4}
	theta := 2 * math.acos(1 - 0.05 / radius)
	return clamp(int(math.ceil(math.PI / 2 / theta)), 4, 16)
}

// Clamps 4 corner radii {TL, TR, BR, BL} so adjacent corners never overlap (CSS scaling rule).
@(private = "file")
clamp_radii :: proc(w, h: f32, radii: [4]f32) -> [4]f32 {
	r := [4]f32{max(radii[0], 0), max(radii[1], 0), max(radii[2], 0), max(radii[3], 0)}
	if w <= 0 || h <= 0 {return {}}
	s := f32(1)
	if r[0] + r[1] > w {s = min(s, w / (r[0] + r[1]))}
	if r[3] + r[2] > w {s = min(s, w / (r[3] + r[2]))}
	if r[0] + r[3] > h {s = min(s, h / (r[0] + r[3]))}
	if r[1] + r[2] > h {s = min(s, h / (r[1] + r[2]))}
	return r * s
}

// Rounded rectangle in pixels, filled, with 4 independent corner radii {TL, TR, BR, BL} and a
// feathered edge centered on the true outline.
@(private = "file")
fill_rounded :: proc(r: ^sdl.Renderer, x0, y0, x1, y1: f32, radii: [4]f32, color: clay.Color) {
	rad := clamp_radii(x1 - x0, y1 - y0, radii)
	for &rc in rad {
		if rc < 0.75 {rc = 0}
	}
	max_r := max(rad[0], rad[1], rad[2], rad[3])
	if max_r == 0 {
		fill_rect_px(r, x0, y0, x1, y1, color)
		return
	}
	segs := arc_segments(max_r)
	npts := 4 * (segs + 1)
	full := fcolor(color)
	clear := full
	clear.a = 0
	cx, cy := (x0 + x1) / 2, (y0 + y1) / 2
	center := geo_vertex(cx, cy, full)
	first_in := c.int(geo.nv)
	// Corners clockwise on screen: TL (180..270 deg), TR (270..360), BR (0..90), BL (90..180).
	corners := [4][4]f32 {
		{x0 + rad[0], y0 + rad[0], rad[0], 180},
		{x1 - rad[1], y0 + rad[1], rad[1], 270},
		{x1 - rad[2], y1 - rad[2], rad[2], 0},
		{x0 + rad[3], y1 - rad[3], rad[3], 90},
	}
	for cn in corners {
		rc := cn[2]
		for s in 0 ..= segs {
			if rc < 0.75 {
				geo_vertex(cn[0], cn[1], full)
				continue
			}
			a := math.to_radians(cn[3] + 90 * f32(s) / f32(segs))
			nx, ny := math.cos(a), math.sin(a)
			px, py := cn[0] + rc * nx, cn[1] + rc * ny
			geo_vertex(px - 0.5 * nx, py - 0.5 * ny, full)
		}
	}
	first_out := c.int(geo.nv)
	for cn in corners {
		rc := cn[2]
		for s in 0 ..= segs {
			if rc < 0.75 {
				geo_vertex(cn[0], cn[1], full)
				continue
			}
			a := math.to_radians(cn[3] + 90 * f32(s) / f32(segs))
			nx, ny := math.cos(a), math.sin(a)
			px, py := cn[0] + rc * nx, cn[1] + rc * ny
			geo_vertex(px + 0.5 * nx, py + 0.5 * ny, clear)
		}
	}
	for i in 0 ..< npts {
		j := (i + 1) % npts
		geo_tri(center, first_in + c.int(i), first_in + c.int(j))
		geo_tri(first_in + c.int(i), first_in + c.int(j), first_out + c.int(j))
		geo_tri(first_in + c.int(i), first_out + c.int(j), first_out + c.int(i))
	}
	geo_flush(r)
}

// Soft drop shadow behind rounded rectangle [x0, y0, x1, y1] (pixel bounds), offset by
// `offset_y`. Draws 3 concentric feathered rings expanding outward by `blur` with smooth alpha
// falloff (1.0 -> 0.45 -> 0.14 -> 0 of color.a).
@(private = "file")
fill_shadow :: proc(r: ^sdl.Renderer, x0, y0, x1, y1, radius, blur, offset_y: f32, color: clay.Color) {
	if blur <= 0 || color.a <= 0 || x1 <= x0 || y1 <= y0 {return}
	sy0, sy1 := y0 + offset_y, y1 + offset_y
	rad := min(max(radius, 0), (x1 - x0) / 2, (sy1 - sy0) / 2)
	segs := arc_segments(rad + blur)
	npts := 4 * (segs + 1)

	expands := [4]f32{0, 0.35 * blur, 0.70 * blur, blur}
	alphas := [4]f32{1.0, 0.45, 0.14, 0.0}

	base := fcolor(color)
	cx, cy := (x0 + x1) / 2, (sy0 + sy1) / 2
	center := geo_vertex(cx, cy, base)

	ring_start: [4]c.int
	for ri in 0 ..< 4 {
		e := expands[ri]
		rr := rad + e
		col := base
		col.a *= alphas[ri]
		rx0, ry0, rx1, ry1 := x0 - e, sy0 - e, x1 + e, sy1 + e
		ring_start[ri] = c.int(geo.nv)
		// Corners clockwise on screen: TL (180..270), TR (270..360), BR (0..90), BL (90..180).
		corners := [4][3]f32 {
			{rx0 + rr, ry0 + rr, 180},
			{rx1 - rr, ry0 + rr, 270},
			{rx1 - rr, ry1 - rr, 0},
			{rx0 + rr, ry1 - rr, 90},
		}
		for cn in corners {
			for s in 0 ..= segs {
				a := math.to_radians(cn[2] + 90 * f32(s) / f32(segs))
				geo_vertex(cn[0] + rr * math.cos(a), cn[1] + rr * math.sin(a), col)
			}
		}
	}
	r0 := ring_start[0]
	for i in 0 ..< npts {
		j := (i + 1) % npts
		geo_tri(center, r0 + c.int(i), r0 + c.int(j))
	}
	for ri in 0 ..< 3 {
		a0, b0 := ring_start[ri], ring_start[ri + 1]
		for i in 0 ..< npts {
			j := (i + 1) % npts
			geo_tri(a0 + c.int(i), a0 + c.int(j), b0 + c.int(j))
			geo_tri(a0 + c.int(i), b0 + c.int(j), b0 + c.int(i))
		}
	}
	geo_flush(r)
}

// Continuous anti-aliased rounded-rectangle border inset into [x0, y0, x1, y1] (pixel bounds).
// `radii` is {topLeft, topRight, bottomRight, bottomLeft} in pixels; each must be >= `bw`.
@(private = "file")
stroke_rounded :: proc(r: ^sdl.Renderer, x0, y0, x1, y1: f32, radii: [4]f32, bw: f32, color: clay.Color) {
	w, h := x1 - x0, y1 - y0
	if w <= 0 || h <= 0 || bw <= 0 {return}
	max_r := min(w, h) / 2
	rad := [4]f32 {
		min(max(radii[0], 0), max_r),
		min(max(radii[1], 0), max_r),
		min(max(radii[2], 0), max_r),
		min(max(radii[3], 0), max_r),
	}
	if bw >= max_r {
		fill_rounded(r, x0, y0, x1, y1, rad, color)
		return
	}
	segs := arc_segments(max(rad[0], rad[1], rad[2], rad[3]))
	npts := 4 * (segs + 1)
	full := fcolor(color)
	clear := full
	clear.a = 0
	aa := min(f32(0.5), bw * 0.5)
	// Corners clockwise on screen: TL (180..270), TR (270..360), BR (0..90), BL (90..180).
	corners := [4][4]f32 {
		{x0 + rad[0], y0 + rad[0], rad[0], 180},
		{x1 - rad[1], y0 + rad[1], rad[1], 270},
		{x1 - rad[2], y1 - rad[2], rad[2], 0},
		{x0 + rad[3], y1 - rad[3], rad[3], 90},
	}
	for cn in corners {
		r_out := cn[2]
		r_in := max(r_out - bw, 0)
		r0 := r_out + 0.5
		r1 := max(r_out - aa, 0)
		r2 := min(r_in + aa, r1)
		r3 := max(r_in - 0.5, 0)
		for s in 0 ..= segs {
			a := math.to_radians(cn[3] + 90 * f32(s) / f32(segs))
			nx, ny := math.cos(a), math.sin(a)
			geo_vertex(cn[0] + r0 * nx, cn[1] + r0 * ny, clear)
			geo_vertex(cn[0] + r1 * nx, cn[1] + r1 * ny, full)
			geo_vertex(cn[0] + r2 * nx, cn[1] + r2 * ny, full)
			geo_vertex(cn[0] + r3 * nx, cn[1] + r3 * ny, clear)
		}
	}
	for i in 0 ..< npts {
		j := (i + 1) % npts
		bi, bj := c.int(i * 4), c.int(j * 4)
		for k in 0 ..< 3 {
			ki, kj := bi + c.int(k), bj + c.int(k)
			geo_tri(ki, kj, ki + 1)
			geo_tri(ki + 1, kj, kj + 1)
		}
	}
	geo_flush(r)
}

// Anti-aliased vector checkmark centred in [x0, y0, x1, y1] (pixel bounds), single non-overlapping mesh.
@(private = "file")
draw_checkmark :: proc(r: ^sdl.Renderer, x0, y0, x1, y1: f32, color: clay.Color) {
	w, h := x1 - x0, y1 - y0
	size := min(w, h)
	if size <= 2 || color.a <= 0 {return}
	ox := x0 + (w - size) * 0.5
	oy := y0 + (h - size) * 0.5

	// Three polyline vertices (A -> B -> C) inside the box.
	ax, ay := ox + size * 0.23, oy + size * 0.52
	bx, by := ox + size * 0.42, oy + size * 0.71
	cx, cy := ox + size * 0.77, oy + size * 0.30

	hw := max(size * 0.072, 0.75)
	aa := min(f32(0.5), hw * 0.5)
	r_in := hw - aa
	r_out := hw + aa

	d1x, d1y := bx - ax, by - ay
	l1 := math.hypot(d1x, d1y)
	d1x, d1y = d1x / l1, d1y / l1
	d2x, d2y := cx - bx, cy - by
	l2 := math.hypot(d2x, d2y)
	d2x, d2y = d2x / l2, d2y / l2

	// Outward (below V) and inward (above V) unit normals in screen coords (+y down).
	n1ox, n1oy := -d1y, d1x
	n2ox, n2oy := -d2y, d2x
	n1ix, n1iy := d1y, -d1x
	n2ix, n2iy := d2y, -d2x

	// Inner miter corner at B.
	mx, my := n1ix + n2ix, n1iy + n2iy
	ml := math.hypot(mx, my)
	ux, uy := mx / ml, my / ml
	cos_half := ux * n1ix + uy * n1iy

	cap_segs := clamp(arc_segments(hw) * 2, 6, 16)
	join_segs := clamp(arc_segments(hw), 4, 12)

	full := fcolor(color)
	clear := full
	clear.a = 0

	// Build closed perimeter as paired (in, out) vertices: Cap A -> Join B -> Cap C -> Miter B_in.
	// Interior centers for the two round caps.
	va_center := geo_vertex(ax, ay, full)
	vc_center := geo_vertex(cx, cy, full)
	base := c.int(geo.nv)

	emit_pair :: proc(px, py, nx, ny, ri, ro: f32, full, clear: sdl.FColor) {
		geo_vertex(px + ri * nx, py + ri * ny, full)
		geo_vertex(px + ro * nx, py + ro * ny, clear)
	}

	// Cap A: n1_in -> -d1 -> n1_out (angle decreases by PI).
	idx_a_top := 0
	a_a0 := math.atan2(n1iy, n1ix)
	for s in 0 ..= cap_segs {
		ang := a_a0 - math.PI * f32(s) / f32(cap_segs)
		emit_pair(ax, ay, math.cos(ang), math.sin(ang), r_in, r_out, full, clear)
	}
	idx_a_bot := cap_segs

	// Join B: n1_out -> n2_out (counter-clockwise around bottom of V).
	idx_b_out1 := cap_segs + 1
	a_b0 := math.atan2(n1oy, n1ox)
	a_b1 := math.atan2(n2oy, n2ox)
	for a_b1 > a_b0 {a_b1 -= 2 * math.PI}
	for s in 0 ..= join_segs {
		ang := a_b0 + (a_b1 - a_b0) * f32(s) / f32(join_segs)
		emit_pair(bx, by, math.cos(ang), math.sin(ang), r_in, r_out, full, clear)
	}
	idx_b_out2 := idx_b_out1 + join_segs

	// Cap C: n2_out -> +d2 -> n2_in (angle decreases by PI).
	idx_c_bot := idx_b_out2 + 1
	a_c0 := math.atan2(n2oy, n2ox)
	for s in 0 ..= cap_segs {
		ang := a_c0 - math.PI * f32(s) / f32(cap_segs)
		emit_pair(cx, cy, math.cos(ang), math.sin(ang), r_in, r_out, full, clear)
	}
	idx_c_top := idx_c_bot + cap_segs

	// Inner miter at B.
	idx_b_in := idx_c_top + 1
	emit_pair(bx, by, ux, uy, r_in / cos_half, r_out / cos_half, full, clear)
	npts := idx_b_in + 1

	vi :: proc(base: c.int, i: int) -> c.int {return base + c.int(i * 2)}
	vo :: proc(base: c.int, i: int) -> c.int {return base + c.int(i * 2 + 1)}

	// Solid interior (five convex, non-overlapping pieces).
	for k in idx_a_top ..< idx_a_bot {geo_tri(va_center, vi(base, k), vi(base, k + 1))}
	geo_tri(va_center, vi(base, idx_a_bot), vi(base, idx_b_out1))
	geo_tri(va_center, vi(base, idx_b_out1), vi(base, idx_b_in))
	geo_tri(va_center, vi(base, idx_b_in), vi(base, idx_a_top))
	for k in idx_b_out1 ..< idx_b_out2 {geo_tri(vi(base, idx_b_in), vi(base, k), vi(base, k + 1))}
	geo_tri(vc_center, vi(base, idx_b_in), vi(base, idx_b_out2))
	geo_tri(vc_center, vi(base, idx_b_out2), vi(base, idx_c_bot))
	geo_tri(vc_center, vi(base, idx_c_top), vi(base, idx_b_in))
	for k in idx_c_bot ..< idx_c_top {geo_tri(vc_center, vi(base, k), vi(base, k + 1))}

	// Anti-aliased outer feather strip around the closed loop.
	for i in 0 ..< npts {
		j := (i + 1) % npts
		geo_tri(vi(base, i), vi(base, j), vo(base, j))
		geo_tri(vi(base, i), vo(base, j), vo(base, i))
	}
	geo_flush(r)
}

// Arc of a ring (angles in degrees, y down) between inner and outer radius, feathered on both edges.
@(private = "file")
fill_arc :: proc(r: ^sdl.Renderer, cx, cy, r_in_, r_out, a0, a1: f32, color: clay.Color) {
	if r_out <= 0 || r_out <= r_in_ {return}
	segs := arc_segments(r_out) * int(math.ceil((a1 - a0) / 90))
	segs = clamp(segs, 3, 24)
	full := fcolor(color)
	clear := full
	clear.a = 0
	r_in := max(r_in_, 0)
	radii := [4]f32{r_out + 0.5, r_out - 0.5, max(r_in + 0.5, 0), max(r_in - 0.5, 0)}
	cols := [4]sdl.FColor{clear, full, full, clear}
	if r_in <= 0.5 {
		radii[2], radii[3] = 0, 0 // starts at the center: no inner feather
		cols[3] = full
	}
	for s in 0 ..= segs {
		a := math.to_radians(a0 + (a1 - a0) * f32(s) / f32(segs))
		nx, ny := math.cos(a), math.sin(a)
		for k in 0 ..< 4 {
			geo_vertex(cx + radii[k] * nx, cy + radii[k] * ny, cols[k])
		}
	}
	for s in 0 ..< segs {
		b := c.int(s * 4)
		for k in 0 ..< 3 {
			k0 := b + c.int(k)
			geo_tri(k0, k0 + 4, k0 + 1)
			geo_tri(k0 + 1, k0 + 4, k0 + 5)
		}
	}
	geo_flush(r)
}

@(private = "file")
fill_rect_px :: proc(r: ^sdl.Renderer, x0, y0, x1, y1: f32, color: clay.Color) {
	if x1 <= x0 || y1 <= y0 {return}
	sdl.SetRenderDrawColor(r, u8(color.r), u8(color.g), u8(color.b), u8(color.a))
	rect := sdl.FRect{x0, y0, x1 - x0, y1 - y0}
	sdl.RenderFillRect(r, &rect)
}

// Axis-aligned rect from logical bounds; edges snap to whole pixels so neighbours tile.
@(private = "file")
fill_rect :: proc(r: ^sdl.Renderer, d, x, y, w, h: f32, color: clay.Color) {
	fill_rect_px(r, math.round(x * d), math.round(y * d), math.round((x + w) * d), math.round((y + h) * d), color)
}

@(private = "file")
draw_image :: proc(r: ^sdl.Renderer, st: ^sdl.Texture, x, y, w, h, op: f32) {
	sdl.SetTextureColorMod(st, 255, 255, 255)
	sdl.SetTextureAlphaMod(st, u8(255 * op))
	dst := sdl.FRect{math.round(x), math.round(y), w, h}
	sdl.RenderTexture(r, st, nil, &dst)
}

// Replays a Draw_List whose element's top-left corner is (ox, oy), logical units.
@(private = "file")
draw_list :: proc(r: ^sdl.Renderer, d: f32, l: ^widgets.Draw_List, ox, oy, op: f32, resolve_image: Image_Resolver) {
	for o in l.ops {
		switch v in o {
		case widgets.Draw_Rect:
			col := faded(v.color, op)
			if v.radius > 0 {
				x0, y0 := math.round((ox + v.x) * d), math.round((oy + v.y) * d)
				x1, y1 := math.round((ox + v.x + v.w) * d), math.round((oy + v.y + v.h) * d)
				rd := v.radius * d
				fill_rounded(r, x0, y0, x1, y1, {rd, rd, rd, rd}, col)
			} else {
				fill_rect(r, d, ox + v.x, oy + v.y, v.w, v.h, col)
			}
		case widgets.Draw_Text:
			col := faded(v.color, op)
			draw_text(v.font, v.size, v.text, ox + v.x, oy + v.y, u8(col.r), u8(col.g), u8(col.b), u8(col.a))
		case widgets.Draw_Image:
			if resolve_image == nil {break}
			st, tw, _ := resolve_image(v.image)
			if st == nil || tw <= 0 {break}
			draw_image(r, st, (ox + v.x) * d, (oy + v.y) * d, v.w * d, v.h * d, op)
		case widgets.Draw_Checkmark:
			x0, y0 := math.round((ox + v.x) * d), math.round((oy + v.y) * d)
			x1, y1 := math.round((ox + v.x + v.w) * d), math.round((oy + v.y + v.h) * d)
			draw_checkmark(r, x0, y0, x1, y1, faded(v.color, op))
		case widgets.Draw_Shadow:
			x0, y0 := math.round((ox + v.x) * d), math.round((oy + v.y) * d)
			x1, y1 := math.round((ox + v.x + v.w) * d), math.round((oy + v.y + v.h) * d)
			fill_shadow(r, x0, y0, x1, y1, v.radius * d, v.blur * d, v.offset_y * d, faded(v.color, op))
		}
	}
}

@(private = "file")
Px_Rect :: struct {
	x, y, w, h: c.int,
}

// Draws the Clay commands. `r` is the SDL renderer; the caller clears and presents.
// Without `resolve_image`, image elements are skipped.
clay_sdl_render :: proc(
	r: ^sdl.Renderer,
	render_commands: ^clay.ClayArray(clay.RenderCommand),
	resolve_image: Image_Resolver = nil,
) {
	d := render_density()
	opacities: [OVERLAY_DEPTH]f32 // cumulative, innermost last
	n_overlay := 0
	op := f32(1)
	scissors: [SCISSOR_DEPTH]Px_Rect
	n_scissor := 0

	for i in 0 ..< render_commands.length {
		cmd := clay.RenderCommandArray_Get(render_commands, i)
		bounds := cmd.boundingBox

		switch cmd.commandType {
		case .None:
		case .Text:
			cfg := cmd.renderData.text
			text := string(cfg.stringContents.chars[:cfg.stringContents.length])
			col := faded(cfg.textColor, op)
			draw_text(cfg.fontId, cfg.fontSize, text, bounds.x, bounds.y, u8(col.r), u8(col.g), u8(col.b), u8(col.a))
		case .Image:
			cfg := cmd.renderData.image
			if resolve_image == nil || cfg.imageData == nil {break}
			st, tw, th := resolve_image(cfg.imageData)
			if st == nil || tw <= 0 {break}
			scale := bounds.width / f32(tw)
			draw_image(r, st, bounds.x * d, bounds.y * d, bounds.width * d, f32(th) * scale * d, op)
		case .ScissorStart:
			x0, y0 := c.int(math.round(bounds.x * d)), c.int(math.round(bounds.y * d))
			x1, y1 :=
				c.int(math.round((bounds.x + bounds.width) * d)), c.int(math.round((bounds.y + bounds.height) * d))
			if n_scissor > 0 { 	// nested: intersect with the parent
				p := scissors[n_scissor - 1]
				x0, y0 = max(x0, p.x), max(y0, p.y)
				x1, y1 = min(x1, p.x + p.w), min(y1, p.y + p.h)
			}
			rc := Px_Rect{x0, y0, max(x1 - x0, 0), max(y1 - y0, 0)}
			if n_scissor < SCISSOR_DEPTH {
				scissors[n_scissor] = rc
				n_scissor += 1
			}
			srect := sdl.Rect{rc.x, rc.y, rc.w, rc.h}
			sdl.SetRenderClipRect(r, &srect)
		case .ScissorEnd:
			if n_scissor > 0 {n_scissor -= 1}
			if n_scissor > 0 {
				p := scissors[n_scissor - 1]
				srect := sdl.Rect{p.x, p.y, p.w, p.h}
				sdl.SetRenderClipRect(r, &srect)
			} else {
				sdl.SetRenderClipRect(r, nil)
			}
		case .Rectangle:
			cfg := cmd.renderData.rectangle
			x0, y0 := math.round(bounds.x * d), math.round(bounds.y * d)
			x1, y1 := math.round((bounds.x + bounds.width) * d), math.round((bounds.y + bounds.height) * d)
			if cmd.userData != nil {
				sh := (^widgets.Panel_Shadow)(cmd.userData)
				if sh.color.a > 0 && sh.blur > 0 {
					fill_shadow(r, x0, y0, x1, y1, cfg.cornerRadius.topLeft * d, sh.blur * d, sh.offset_y * d, faded(sh.color, op))
				}
			}
			cr := cfg.cornerRadius
			if cr.topLeft > 0 || cr.topRight > 0 || cr.bottomRight > 0 || cr.bottomLeft > 0 {
				radii := [4]f32{cr.topLeft * d, cr.topRight * d, cr.bottomRight * d, cr.bottomLeft * d}
				fill_rounded(r, x0, y0, x1, y1, radii, faded(cfg.backgroundColor, op))
			} else {
				fill_rect(r, d, bounds.x, bounds.y, bounds.width, bounds.height, faded(cfg.backgroundColor, op))
			}
		case .Border:
			cfg := cmd.renderData.border
			cfg.color = faded(cfg.color, op)
			cr := cfg.cornerRadius
			x0, y0 := math.round(bounds.x * d), math.round(bounds.y * d)
			x1, y1 := math.round((bounds.x + bounds.width) * d), math.round((bounds.y + bounds.height) * d)
			bw_u := cfg.width.left
			uniform := bw_u > 0 && bw_u == cfg.width.right && bw_u == cfg.width.top && bw_u == cfg.width.bottom
			radii := [4]f32{cr.topLeft * d, cr.topRight * d, cr.bottomRight * d, cr.bottomLeft * d}
			bw_px := f32(bw_u) * d
			if uniform && min(radii[0], radii[1], radii[2], radii[3]) >= bw_px && max(radii[0], radii[1], radii[2], radii[3]) >= 0.75 {
				stroke_rounded(r, x0, y0, x1, y1, radii, bw_px, cfg.color)
				break
			}
			bl := max(math.round(f32(cfg.width.left) * d), 1) if cfg.width.left > 0 else 0
			br := max(math.round(f32(cfg.width.right) * d), 1) if cfg.width.right > 0 else 0
			bt := max(math.round(f32(cfg.width.top) * d), 1) if cfg.width.top > 0 else 0
			bb := max(math.round(f32(cfg.width.bottom) * d), 1) if cfg.width.bottom > 0 else 0
			rtl, rtr, rbr, rbl := radii[0], radii[1], radii[2], radii[3]
			if bl > 0 {fill_rect_px(r, x0, y0 + rtl, x0 + bl, y1 - rbl, cfg.color)}
			if br > 0 {fill_rect_px(r, x1 - br, y0 + rtr, x1, y1 - rbr, cfg.color)}
			if bt > 0 {fill_rect_px(r, x0 + rtl, y0, x1 - rtr, y0 + bt, cfg.color)}
			if bb > 0 {fill_rect_px(r, x0 + rbl, y1 - bb, x1 - rbr, y1, cfg.color)}
			// Rounded corners
			if rtl > 0 {fill_arc(r, x0 + rtl, y0 + rtl, rtl - bt, rtl, 180, 270, cfg.color)}
			if rtr > 0 {fill_arc(r, x1 - rtr, y0 + rtr, rtr - bt, rtr, 270, 360, cfg.color)}
			if rbl > 0 {fill_arc(r, x0 + rbl, y1 - rbl, rbl - bb, rbl, 90, 180, cfg.color)}
			if rbr > 0 {fill_arc(r, x1 - rbr, y1 - rbr, rbr - bb, rbr, 0, 90, cfg.color)}
		case .OverlayColorStart:
			if n_overlay < OVERLAY_DEPTH {
				op *= 1 - clamp(cmd.renderData.overlayColor.color.a / 255, 0, 1)
				opacities[n_overlay] = op
				n_overlay += 1
			}
		case .OverlayColorEnd:
			if n_overlay > 0 {n_overlay -= 1}
			op = opacities[n_overlay - 1] if n_overlay > 0 else 1
		case .Custom:
			if l := widgets.draw_list_of(cmd); l != nil {draw_list(r, d, l, bounds.x, bounds.y, op, resolve_image)}
		}
	}
	sdl.SetRenderClipRect(r, nil)
}
