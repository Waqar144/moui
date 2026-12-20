// One-finger touch gestures: pure, no allocation, driven by the caller's positions (logical px)
// and clock (seconds). A finger that stays within SLOP_PX of where it went down is a tap when it
// lifts; once it moves further it drags: the moves become scroll deltas, locked to the axis it
// first moved along, and lifting it hands out the release velocity (a fling, `Fling`).
// Other fingers are ignored while one is tracked.
package touch

import "core:math"

SLOP_PX :: 8 // logical px a finger may move and still tap
VELOCITY_WINDOW_S :: 0.1 // release velocity: the moves of the last 100 ms
MIN_FLING_PX_S :: 100 // slower releases just stop

@(private)
N_SAMPLES :: 8

@(private)
Sample :: struct {
	pos: [2]f32,
	t:   f64,
}

Gesture :: struct {
	active:   bool,
	finger:   u64,
	start:    [2]f32,
	last:     [2]f32,
	dragging: bool,
	axis:     int, // locked axis while dragging: 0 = x, 1 = y
	samples:  [N_SAMPLES]Sample, // ring of recent positions (release velocity)
	n:        int,
}

// A finger went down. false: another finger is already tracked (ignored).
down :: proc(g: ^Gesture, finger: u64, pos: [2]f32, t: f64) -> bool {
	if g.active {return false}
	g^ = {active = true, finger = finger, start = pos, last = pos}
	push(g, pos, t)
	return true
}

// The finger moved: `scroll` is how far the content follows it (0 until it leaves the slop
// circle; then along the locked axis only).
move :: proc(g: ^Gesture, finger: u64, pos: [2]f32, t: f64) -> (scroll: [2]f32) {
	if !g.active || finger != g.finger {return}
	if !g.dragging {
		d := pos - g.start
		if math.abs(d.x) <= SLOP_PX && math.abs(d.y) <= SLOP_PX {return}
		g.dragging = true
		g.axis = 1 if math.abs(d.y) >= math.abs(d.x) else 0
		g.last = g.start // the first drag step covers the slop too: the content stays under the finger
	}
	scroll[g.axis] = pos[g.axis] - g.last[g.axis]
	g.last = pos
	push(g, pos, t)
	return
}

// The finger lifted: a tap (it never dragged) or the end of a drag with its release velocity
// in px/s (0 when slower than MIN_FLING_PX_S or the finger rested before lifting).
up :: proc(g: ^Gesture, finger: u64, pos: [2]f32, t: f64) -> (tap: bool, fling: [2]f32, scroll: [2]f32, ok: bool) {
	if !g.active || finger != g.finger {return}
	scroll = move(g, finger, pos, t)
	ok = true
	tap = !g.dragging
	if g.dragging {fling = velocity(g, t)}
	g.active = false
	return
}

// The system took the finger away (SDL FINGER_CANCELED): no tap, no fling.
cancel :: proc(g: ^Gesture, finger: u64) {
	if g.active && finger == g.finger {g.active = false}
}

@(private)
push :: proc(g: ^Gesture, pos: [2]f32, t: f64) {
	g.samples[g.n % N_SAMPLES] = {pos, t}
	g.n += 1
}

// Velocity along the locked axis over the samples of the last VELOCITY_WINDOW_S before `now`.
@(private)
velocity :: proc(g: ^Gesture, now: f64) -> (v: [2]f32) {
	if g.n < 2 {return}
	newest := g.samples[(g.n - 1) % N_SAMPLES]
	if now - newest.t > VELOCITY_WINDOW_S / 2 {return} 	// rested before lifting
	oldest := newest
	for i in 2 ..= min(g.n, N_SAMPLES) {
		s := g.samples[(g.n - i) % N_SAMPLES]
		if newest.t - s.t > VELOCITY_WINDOW_S {break}
		oldest = s
	}
	dt := newest.t - oldest.t
	if dt <= 0 {return}
	speed := (newest.pos[g.axis] - oldest.pos[g.axis]) / f32(dt)
	if math.abs(speed) < MIN_FLING_PX_S {return}
	v[g.axis] = speed
	return
}

// ---------------------------------------------------------------------------
// Fling: the content keeps moving after a drag, slowing down exponentially.
// ---------------------------------------------------------------------------

FLING_DECAY :: 4.0 // 1/s: the speed falls by exp(-decay * dt); a fling travels v / decay px
FLING_REST :: 20 // px/s: slower than this stops

Fling :: struct {
	v: [2]f32, // px/s
}

fling_start :: proc(f: ^Fling, v: [2]f32) {f.v = v}

fling_stop :: proc(f: ^Fling) {f.v = {}}

// Still moving (render the next frame).
fling_active :: proc(f: Fling) -> bool {return f.v != {}}

// This frame's scroll: the distance covered over `dt` seconds while the speed decays.
fling_step :: proc(f: ^Fling, dt: f32) -> (scroll: [2]f32) {
	dt := dt if dt > 0 else 1.0 / 60
	k := math.exp(-FLING_DECAY * dt)
	for i in 0 ..< 2 {
		if f.v[i] == 0 {continue}
		scroll[i] = f.v[i] * (1 - k) / FLING_DECAY // integral of v * exp(-decay * t) over dt
		f.v[i] *= k
		if math.abs(f.v[i]) < FLING_REST {f.v[i] = 0}
	}
	return
}
