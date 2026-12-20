// Time-based animation helpers: pure, no allocation, driven by the caller's clock (seconds,
// monotonic; the app passes Input.time), so a value is a function of stored state and `now`
// and tests step time explicitly. Easing curves come from core:math/ease.
//
// - Tween: start time + duration + curve; `progress` is the eased 0..1.
// - Animator: per-id animations of things that have no state of their own (popups, panels,
//   hover looks), keyed by an id (e.g. a Clay id): `fade` (eased 0..1 since the id was first
//   shown), `approach` (a value easing towards a target), `hover_color`. An id not used in a
//   frame is forgotten (shown again: starts anew); a fixed table, the least recent slot is reused.
// - Caret blink: on/off phases from the last caret activity; it stops (caret solid) after
//   BLINK_STOP_S so an idle focused field does not wake the app forever.
// - Scroll: smooth wheel scrolling; wheel input is handed out over the following frames.
package anim

import "core:math"
import "core:math/ease"

Tween :: struct {
	start: f64,
	dur:   f64,
	curve: ease.Ease,
}

// Eased progress at `now`: 0 before the start, 1 at and after the end (and without a duration).
progress :: proc(tw: Tween, now: f64) -> f32 {
	if tw.dur <= 0 {return 1}
	p := clamp((now - tw.start) / tw.dur, 0, 1)
	if p >= 1 {return 1}
	return f32(ease.ease(tw.curve, p))
}

// Still running at `now` (started and not finished; a tween in the future is not running yet).
active :: proc(tw: Tween, now: f64) -> bool {
	return tw.dur > 0 && now >= tw.start && now < tw.start + tw.dur
}

lerp :: proc(a, b: f32, t: f32) -> f32 {
	return math.lerp(a, b, t)
}

// Component-wise blend of two colors (any [4]f32 RGBA, e.g. clay.Color).
lerp_color :: proc(a, b: [4]f32, t: f32) -> [4]f32 {
	return a + (b - a) * t
}

// ---------------------------------------------------------------------------
// Animator
// ---------------------------------------------------------------------------

ANIM_SLOTS :: 32
APPROACH_REST :: 0.001 // approach: closer than this to the target snaps to it
HOVER_RATE :: 25.0 // hover_color: 1/s, about 90% of the way in 0.1 s

@(private)
Anim_Slot :: struct {
	id:     u32,
	frame:  int, // last frame the id was used
	start:  f64, // fade: when the id appeared
	value:  f32, // approach: current value ...
	at:     f64, // ... as of this time
	moving: bool, // still animating as of the last use
}

Animator :: struct {
	slots: [ANIM_SLOTS]Anim_Slot,
	now:   f64,
	frame: int,
}

// Start of every frame, before any animation of it: the clock and a frame counter that grows by
// one per frame. Calls in the same frame (several layout passes) return the same values.
animator_frame :: proc(a: ^Animator, now: f64, frame: int) {
	a.now, a.frame = now, frame
}

// The slot of `id` (non-zero) for this frame; `fresh` when it was not used in the previous one.
@(private)
anim_slot :: proc(a: ^Animator, id: u32) -> (s: ^Anim_Slot, fresh: bool) {
	lru := 0
	for &sl, i in a.slots {
		if sl.id == id && sl.id != 0 {
			fresh = sl.frame < a.frame - 1
			if fresh {sl = {id = id}}
			sl.frame = a.frame
			return &sl, fresh
		}
		if sl.frame < a.slots[lru].frame {lru = i} // free slots have frame 0
	}
	a.slots[lru] = {
		id    = id,
		frame = a.frame,
	}
	return &a.slots[lru], true
}

// Eased 0..1 over `dur` seconds since `id` was first shown; call it in every frame it is shown.
fade :: proc(a: ^Animator, id: u32, dur: f64, curve := ease.Ease.Cubic_Out) -> f32 {
	s, fresh := anim_slot(a, id)
	if fresh {s.start = a.now}
	p := progress({start = s.start, dur = dur, curve = curve}, a.now)
	s.moving = p < 1
	return p
}

// A value easing towards `target` (exponentially, `rate` 1/s); the first call starts at the target.
approach :: proc(a: ^Animator, id: u32, target, rate: f32) -> f32 {
	s, fresh := anim_slot(a, id)
	if fresh {
		s.value = target
	} else if a.now > s.at {
		s.value = target + (s.value - target) * math.exp(-rate * f32(a.now - s.at))
		if abs(s.value - target) < APPROACH_REST {s.value = target}
	}
	s.at = a.now
	s.moving = s.value != target
	return s.value
}

// `base` blending into `hot` while hovered and back after (any [4]f32 RGBA, e.g. clay.Color).
hover_color :: proc(a: ^Animator, id: u32, base, hot: [4]f32, hovered: bool, rate: f32 = HOVER_RATE) -> [4]f32 {
	return lerp_color(base, hot, approach(a, id, 1 if hovered else 0, rate))
}

// Some animation used in the current frame is still running: render another frame.
busy :: proc(a: ^Animator) -> bool {
	for s in a.slots {
		if s.id != 0 && s.frame == a.frame && s.moving {return true}
	}
	return false
}

// ---------------------------------------------------------------------------
// Caret blink
// ---------------------------------------------------------------------------

BLINK_HALF_S :: 0.53 // length of one on or off phase
BLINK_STOP_S :: 10.0 // after this long without caret activity the caret stays on

// The caret is drawn at `now`; `since` is the last caret activity (typing, moving, focusing).
blink_on :: proc(since, now: f64) -> bool {
	el := now - since
	if el < 0 || el >= BLINK_STOP_S {return true}
	return int(el / BLINK_HALF_S) % 2 == 0
}

// When blink_on changes next (a redraw is due then); ok=false once blinking has stopped.
blink_next :: proc(since, now: f64) -> (at: f64, ok: bool) {
	el := now - since
	if el < 0 {return since, true}
	if el >= BLINK_STOP_S {return}
	at = since + (math.floor(el / BLINK_HALF_S) + 1) * BLINK_HALF_S
	if at <= now + 1e-6 {at += BLINK_HALF_S} 	// `now` a rounding error short of a boundary
	return min(at, since + BLINK_STOP_S), true
}

// ---------------------------------------------------------------------------
// Smooth scrolling
// ---------------------------------------------------------------------------

SCROLL_RATE :: 20.0 // 1/s: each frame hands out 1 - exp(-rate * dt) of what is left (ease-out)
SCROLL_REST :: 0.01 // wheel units: less than this left is handed out at once

// Wheel input not scrolled yet, in wheel units per axis.
Scroll :: struct {
	pending: [2]f32,
}

// This frame's share of the wheel input: `wheel` (this frame's raw input) is added to what is
// pending; a notch against the current direction drops the rest first. `dt`: seconds since the
// previous frame.
scroll_step :: proc(s: ^Scroll, wheel: [2]f32, dt: f32) -> (step: [2]f32) {
	k := 1 - math.exp(-SCROLL_RATE * (dt if dt > 0 else 1.0 / 60))
	for i in 0 ..< 2 {
		if wheel[i] != 0 && s.pending[i] != 0 && (wheel[i] > 0) != (s.pending[i] > 0) {s.pending[i] = 0}
		s.pending[i] += wheel[i]
		step[i] = s.pending[i] * k
		if abs(s.pending[i] - step[i]) < SCROLL_REST {step[i] = s.pending[i]}
		s.pending[i] -= step[i]
	}
	return
}

// Wheel input is still being handed out (render the next frame).
scroll_active :: proc(s: Scroll) -> bool {
	return s.pending != {}
}
