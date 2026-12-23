package backend

// SDL3 window, renderer, event loop and input. platform_input turns SDL events into one
// widgets.Input per frame; UI code reads that and never calls SDL.

import "core:c"
import "core:log"
import "core:math"
import "core:strings"
import "core:time"
import "gui:touch"
import "gui:widgets"
import sdl "vendor:sdl3"
import stbi "vendor:stb/image"

Input :: widgets.Input

Plat :: struct {
	window:   ^sdl.Window,
	renderer: ^sdl.Renderer,
	cursors:  [widgets.Cursor]^sdl.Cursor,
	quit:     bool,
	// state that persists across frames
	mouse:    [2]f32,
	buttons:  u8, // bit per SDL button (1 = left, 2 = middle, 3 = right): bit (b-1)
	last_ns:  u64,
	touch:    touch.Gesture,
}

plat: Plat

// Creates the window (resizable, HiDPI) and the renderer (vsync).
platform_init :: proc(title: cstring, w, h, min_w, min_h: i32) -> bool {
	if !sdl.Init({.VIDEO}) {
		log.errorf("sdl: init failed: %s", sdl.GetError())
		return false
	}
	plat.window = sdl.CreateWindow(title, w, h, {.RESIZABLE, .HIGH_PIXEL_DENSITY})
	if plat.window == nil {
		log.errorf("sdl: window: %s", sdl.GetError())
		return false
	}
	sdl.SetWindowMinimumSize(plat.window, min_w, min_h)
	plat.renderer = sdl.CreateRenderer(plat.window, nil)
	if plat.renderer == nil {
		log.errorf("sdl: renderer: %s", sdl.GetError())
		return false
	}
	sdl.SetRenderVSync(plat.renderer, 1)
	sdl.SetRenderDrawBlendMode(plat.renderer, sdl.BLENDMODE_BLEND)
	log.infof(
		"sdl: renderer %s, density %.2f",
		sdl.GetRendererName(plat.renderer),
		sdl.GetWindowPixelDensity(plat.window),
	)
	plat.cursors[.Default] = sdl.CreateSystemCursor(.DEFAULT)
	plat.cursors[.Resize_H] = sdl.CreateSystemCursor(.EW_RESIZE)
	plat.cursors[.Text] = sdl.CreateSystemCursor(.TEXT)
	plat.cursors[.Pointer] = sdl.CreateSystemCursor(.POINTER)
	wake_init()
	_ = sdl.StartTextInput(plat.window)
	plat.last_ns = sdl.GetTicksNS()
	return true
}

platform_shutdown :: proc() {
	dialog_cleanup()
	for cur in plat.cursors {
		if cur != nil {sdl.DestroyCursor(cur)}
	}
	if plat.renderer != nil {sdl.DestroyRenderer(plat.renderer)}
	if plat.window != nil {sdl.DestroyWindow(plat.window)}
	sdl.Quit()
	plat = {}
}

set_cursor :: proc(c: widgets.Cursor) {
	if cur := plat.cursors[c]; cur != nil {_ = sdl.SetCursor(cur)}
}

set_window_title :: proc(title: string) {
	if plat.window != nil {sdl.SetWindowTitle(plat.window, strings.clone_to_cstring(title, context.temp_allocator))}
}

set_clipboard :: proc(text: string) {
	sdl.SetClipboardText(strings.clone_to_cstring(text, context.temp_allocator))
}

platform_window_size :: proc() -> [2]f32 {
	w, h: c.int
	sdl.GetWindowSize(plat.window, &w, &h)
	return {f32(w), f32(h)}
}

// Where a window is, for an app to keep between runs.
Window_Geometry :: struct {
	w, h:      i32, // the size when not maximized
	x, y:      i32, // meaningful only when `placed`
	placed:    bool, // the position is known (Wayland does not tell it)
	maximized: bool,
}

// Reads the window's geometry into `g`. A maximized, minimized or fullscreen window keeps the
// normal size and position `g` had.
platform_get_geometry :: proc(g: ^Window_Geometry) {
	flags := sdl.GetWindowFlags(plat.window)
	g.maximized = .MAXIMIZED in flags
	if .MAXIMIZED in flags || .FULLSCREEN in flags || .MINIMIZED in flags {return}
	sdl.GetWindowSize(plat.window, &g.w, &g.h)
	g.placed = sdl.GetCurrentVideoDriver() != "wayland" && sdl.GetWindowPosition(plat.window, &g.x, &g.y)
}

// Puts the window at `g`: at its position if that is still on a display, and no larger than the
// display. For a new window give platform_init the same size, so that it does not open at another.
platform_set_geometry :: proc(g: Window_Geometry) {
	if g.placed && on_some_display(g.x, g.y) {sdl.SetWindowPosition(plat.window, g.x, g.y)}
	w, h := g.w, g.h
	bounds: sdl.Rect
	if sdl.GetDisplayUsableBounds(sdl.GetDisplayForWindow(plat.window), &bounds) {
		w, h = min(w, bounds.w), min(h, bounds.h)
	}
	cur_w, cur_h: c.int
	sdl.GetWindowSize(plat.window, &cur_w, &cur_h)
	if w != cur_w || h != cur_h {sdl.SetWindowSize(plat.window, w, h)}
	if g.maximized {sdl.MaximizeWindow(plat.window)}
}

// Whether a window at (x, y) can be reached: a point of its title area is on a connected display.
@(private = "file")
on_some_display :: proc(x, y: i32) -> bool {
	n: c.int
	ids := sdl.GetDisplays(&n)
	if ids == nil {return false}
	defer sdl.free(ids)
	px, py := x + 60, y + 10
	for id in ids[:n] {
		b: sdl.Rect
		if !sdl.GetDisplayUsableBounds(id, &b) {continue}
		if px >= b.x && px < b.x + b.w && py >= b.y && py < b.y + b.h {return true}
	}
	return false
}

platform_density :: proc() -> f32 {
	d := sdl.GetWindowPixelDensity(plat.window)
	return d if d > 0 else 1
}

// Sets the window icon from an image file (PNG etc.). Used on X11 and on Wayland compositors with
// xdg-toplevel-icon; others (GNOME) take the icon from the .desktop file matching the app id.
platform_set_icon :: proc(path: cstring) -> bool {
	w, h, comp: c.int
	data := stbi.load(path, &w, &h, &comp, 4)
	if data == nil {return false}
	defer stbi.image_free(data)
	surf := sdl.CreateSurfaceFrom(w, h, .RGBA32, data, w * 4)
	if surf == nil {return false}
	defer sdl.DestroySurface(surf)
	return sdl.SetWindowIcon(plat.window, surf)
}

// Saves what was just drawn (call before present) as a PNG, in pixels.
platform_screenshot :: proc(path: cstring) -> bool {
	return renderer_write_png(plat.renderer, path)
}

// Saves what `r` has drawn so far (before present) as a PNG, in pixels. Also used by the UI test
// harness with its offscreen software renderer.
renderer_write_png :: proc(r: ^sdl.Renderer, path: cstring) -> bool {
	surf := sdl.RenderReadPixels(r, nil)
	if surf == nil {return false}
	defer sdl.DestroySurface(surf)
	rgba := sdl.ConvertSurface(surf, .RGBA32)
	if rgba == nil {return false}
	defer sdl.DestroySurface(rgba)
	return stbi.write_png(path, rgba.w, rgba.h, 4, rgba.pixels, auto_cast rgba.pitch) != 0 // stride: c.int in older Odin, ptrdiff_t in newer
}

@(private = "file")
decode_text :: proc(i: ^Input, text: string) {
	for r in text {
		if i.n_chars < widgets.MAX_INPUT_CHARS {
			i.chars[i.n_chars] = r
			i.n_chars += 1
		}
	}
}

// The shortcut modifier (Input.ctrl): Cmd on macOS, Ctrl elsewhere.
@(private = "file")
shortcut_mod :: proc(mods: sdl.Keymod) -> bool {
	when ODIN_OS == .Darwin {
		return .LGUI in mods || .RGUI in mods
	} else {
		return .LCTRL in mods || .RCTRL in mods
	}
}

@(private = "file")
handle_event :: proc(i: ^Input, e: ^sdl.Event, dropped: ^[dynamic]string) {
	#partial switch e.type {
	case .QUIT, .WINDOW_CLOSE_REQUESTED:
		plat.quit = true
	case .KEY_DOWN:
		k := e.key
		ctrl := shortcut_mod(k.mod)
		ev := k.repeat
		// macOS: Cmd+Left/Right go to the line start / end (Home/End without the word modifier).
		when ODIN_OS == .Darwin {
			if ctrl && (k.key == sdl.K_LEFT || k.key == sdl.K_RIGHT) {
				i.keys += {.Home if k.key == sdl.K_LEFT else .End}
				return
			}
		}
		switch k.key {
		case sdl.K_RETURN, sdl.K_KP_ENTER:
			if !ev {i.keys += {.Enter}}
		case sdl.K_TAB:
			if !ev {i.keys += {.Tab}}
		case sdl.K_ESCAPE:
			if !ev {i.keys += {.Escape}}
		case sdl.K_F2:
			if !ev {i.keys += {.F2}}
		case sdl.K_HOME:
			if !ev {i.keys += {.Home}}
		case sdl.K_END:
			if !ev {i.keys += {.End}}
		case sdl.K_BACKSPACE:
			i.keys += {.Backspace}
		case sdl.K_DELETE:
			i.keys += {.Delete}
		case sdl.K_LEFT:
			i.keys += {.Left}
		case sdl.K_RIGHT:
			i.keys += {.Right}
		case sdl.K_UP:
			i.keys += {.Up}
		case sdl.K_DOWN:
			i.keys += {.Down}
		case sdl.K_PAGEUP:
			i.keys += {.Page_Up}
		case sdl.K_PAGEDOWN:
			i.keys += {.Page_Down}
		case sdl.K_SPACE:
			i.keys += {.Space}
		case sdl.K_COMMA:
			if !ev {i.keys += {.Comma}}
		case sdl.K_A:
			if ctrl && !ev {i.keys += {.A}}
		case sdl.K_C:
			if ctrl && !ev {i.keys += {.C}}
		case sdl.K_F:
			if ctrl && !ev {i.keys += {.F}}
		case sdl.K_O:
			if ctrl && !ev {i.keys += {.O}}
		case sdl.K_X:
			if ctrl && !ev {i.keys += {.X}}
		case sdl.K_Z:
			if ctrl {i.keys += {.Z}}
		case sdl.K_Y:
			if ctrl {i.keys += {.Y}}
		case sdl.K_K:
			if ctrl && !ev {i.keys += {.K}}
		case sdl.K_1, sdl.K_2, sdl.K_3, sdl.K_4, sdl.K_5, sdl.K_6, sdl.K_7, sdl.K_8, sdl.K_9:
			if ctrl && !ev {i.keys += {widgets.Key(int(widgets.Key.Digit_1) + int(k.key - sdl.K_1))}}
		case sdl.K_0, sdl.K_KP_0:
			if ctrl && !ev {i.keys += {.Digit_0}}
		case sdl.K_PLUS, sdl.K_EQUALS, sdl.K_KP_PLUS:
			if ctrl {i.keys += {.Plus}}
		case sdl.K_MINUS, sdl.K_KP_MINUS:
			if ctrl {i.keys += {.Minus}}
		case sdl.K_V:
			if ctrl && !ev {
				i.keys += {.Paste}
				if clip := sdl.GetClipboardText(); clip != nil {
					i.paste = strings.clone(string(cstring(clip)), context.temp_allocator)
					sdl.free(clip)
				}
			}
		}
	case .TEXT_INPUT:
		if e.text.text != nil {decode_text(i, string(e.text.text))}
	case .FINGER_DOWN, .FINGER_MOTION, .FINGER_UP, .FINGER_CANCELED:
		finger_event(i, &e.tfinger)
	case .MOUSE_MOTION:
		if e.motion.which == sdl.TOUCH_MOUSEID {return} 	// touch: FINGER_* events
		plat.mouse = {e.motion.x, e.motion.y}
		if e.motion.xrel != 0 || e.motion.yrel != 0 {i.mouse_moved = true}
	case .MOUSE_BUTTON_DOWN:
		if e.button.which == sdl.TOUCH_MOUSEID {return}
		plat.mouse = {e.button.x, e.button.y}
		if e.button.button >= 1 && e.button.button <= 8 {plat.buttons |= 1 << (e.button.button - 1)}
		if e.button.button == sdl.BUTTON_LEFT {i.clicked = true}
		if e.button.button == sdl.BUTTON_RIGHT {i.right_clicked = true}
	case .MOUSE_BUTTON_UP:
		if e.button.which == sdl.TOUCH_MOUSEID {return}
		plat.mouse = {e.button.x, e.button.y}
		if e.button.button >= 1 && e.button.button <= 8 {plat.buttons &= ~(u8(1) << (e.button.button - 1))}
	case .MOUSE_WHEEL:
		i.wheel += {e.wheel.x, e.wheel.y}
	case .DROP_FILE:
		if e.drop.data != nil {append(dropped, strings.clone(string(e.drop.data), context.temp_allocator))}
	}
}

// One finger drives the pointer: a tap is a left click where it lifted, a drag scrolls
// (Input.touch_scroll, then Input.fling); the pointer follows the finger so the scroll goes to the
// container under it. Touches SDL makes up from the mouse are skipped (the mouse events come too).
@(private = "file")
finger_event :: proc(i: ^Input, f: ^sdl.TouchFingerEvent) {
	if f.touchID == sdl.MOUSE_TOUCHID {return}
	pos := [2]f32{f.x, f.y} * platform_window_size()
	t := f64(f.timestamp) / 1e9
	id := u64(f.fingerID)
	#partial switch f.type {
	case .FINGER_DOWN:
		if !touch.down(&plat.touch, id, pos, t) {return}
		plat.mouse = pos
		i.mouse_moved = true
	case .FINGER_MOTION:
		if !plat.touch.active || id != plat.touch.finger {return}
		i.touch_scroll += touch.move(&plat.touch, id, pos, t)
		plat.mouse = pos
		i.mouse_moved = true
	case .FINGER_UP:
		tap, fling, scroll, ok := touch.up(&plat.touch, id, pos, t)
		if !ok {return}
		i.touch_scroll += scroll
		i.fling = fling
		plat.mouse = pos
		if tap {i.clicked = true}
	case .FINGER_CANCELED:
		touch.cancel(&plat.touch, id)
	}
}

// Reads this frame's input. With `wait`, blocks until an event (window, input or wake_ui)
// arrives, or until `wake_at` (Input.time clock; < 0 = no deadline); then drains everything
// pending into one Input.
platform_input :: proc(wait := false, wake_at: f64 = -1) -> (i: Input) {
	dropped := make([dynamic]string, context.temp_allocator)
	e: sdl.Event
	if wait {
		got: bool
		if wake_at >= 0 {
			now := f64(sdl.GetTicksNS()) / 1e9
			ms := i32(clamp(math.ceil((wake_at - now) * 1000), 0, 60_000))
			got = sdl.WaitEventTimeout(&e, ms)
		} else {
			got = sdl.WaitEvent(&e)
		}
		if got {handle_event(&i, &e, &dropped)}
	}
	for sdl.PollEvent(&e) {
		handle_event(&i, &e, &dropped)
	}
	now := sdl.GetTicksNS()
	// The time blocked waiting for events is not a frame: cap it so Clay's scroll handling does
	// not see a huge step after an idle period.
	i.dt = min(f32(f64(now - plat.last_ns) / 1e9), 1.0 / 30)
	plat.last_ns = now
	i.time = f64(now) / 1e9
	i.wall_ms = time.to_unix_nanoseconds(time.now()) / 1_000_000
	i.screen = platform_window_size()
	i.mouse = plat.mouse
	left := plat.buttons & 1 != 0
	i.mouse_down = left || i.clicked
	i.touch_down = plat.touch.active
	i.any_button_down = plat.buttons != 0 || i.clicked
	mods := sdl.GetModState()
	i.shift = .LSHIFT in mods || .RSHIFT in mods
	i.ctrl = shortcut_mod(mods)
	i.alt = .LALT in mods || .RALT in mods
	when ODIN_OS == .Darwin {
		i.word = i.alt
	} else {
		i.word = i.ctrl
	}
	i.focused = .INPUT_FOCUS in sdl.GetWindowFlags(plat.window)
	if len(dropped) > 0 {i.dropped = dropped[:]}
	if i.ctrl {i.n_chars = 0} 	// ctrl combinations are shortcuts, not text
	return i
}
