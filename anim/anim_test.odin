package anim

import "core:math/ease"
import "core:testing"

@(test)
tween_progress_and_active :: proc(t: ^testing.T) {
	tw := Tween{start = 10, dur = 2, curve = .Linear}
	testing.expect_value(t, progress(tw, 9), 0)
	testing.expect_value(t, progress(tw, 11), 0.5)
	testing.expect_value(t, progress(tw, 12), 1)
	testing.expect_value(t, progress(tw, 99), 1)
	testing.expect(t, !active(tw, 9), "not started")
	testing.expect(t, active(tw, 10), "running at start")
	testing.expect(t, active(tw, 11.9), "running")
	testing.expect(t, !active(tw, 12), "done")
	testing.expect_value(t, progress(Tween{}, 0), 1) // no duration: finished
	testing.expect(t, !active(Tween{}, 0), "no duration: never active")
	// eased through core:math/ease
	c := Tween{start = 0, dur = 1, curve = .Cubic_Out}
	testing.expect_value(t, progress(c, 0.5), f32(ease.cubic_out(f64(0.5))))
}

@(test)
lerp_color_blends :: proc(t: ^testing.T) {
	got := lerp_color({0, 100, 200, 255}, {100, 100, 0, 55}, 0.5)
	testing.expect_value(t, got, [4]f32{50, 100, 100, 155})
}

@(test)
fade_runs_from_first_frame_shown :: proc(t: ^testing.T) {
	a: Animator
	animator_frame(&a, 1.0, 10)
	testing.expect_value(t, fade(&a, 7, 0.2, .Linear), 0)
	testing.expect_value(t, fade(&a, 7, 0.2, .Linear), 0) // second layout pass, same frame
	testing.expect(t, busy(&a), "fading in")
	animator_frame(&a, 1.1, 11)
	testing.expect_value(t, fade(&a, 7, 0.2, .Linear), 0.5)
	animator_frame(&a, 1.3, 12)
	testing.expect_value(t, fade(&a, 7, 0.2, .Linear), 1)
	testing.expect(t, !busy(&a), "done")
	animator_frame(&a, 1.4, 13)
	testing.expect(t, !busy(&a), "not shown in frame 13")
	// hidden for a frame, then shown again: fades in anew
	animator_frame(&a, 2.0, 14)
	testing.expect_value(t, fade(&a, 7, 0.2, .Linear), 0)
}

@(test)
approach_eases_to_target_and_rests :: proc(t: ^testing.T) {
	a: Animator
	animator_frame(&a, 0, 1)
	testing.expect_value(t, approach(&a, 3, 0, 10), 0) // first sight: at the target
	testing.expect(t, !busy(&a))
	animator_frame(&a, 0.1, 2)
	v := approach(&a, 3, 1, 10)
	testing.expect(t, v > 0 && v < 1, "on its way")
	testing.expect_value(t, approach(&a, 3, 1, 10), v) // same frame: same value
	testing.expect(t, busy(&a))
	animator_frame(&a, 2, 3)
	testing.expect_value(t, approach(&a, 3, 1, 10), 1) // close enough: snaps
	testing.expect(t, !busy(&a))
	c := hover_color(&a, 4, {0, 0, 0, 255}, {100, 100, 100, 255}, true)
	testing.expect_value(t, c, [4]f32{100, 100, 100, 255}) // first sight: at the target, no blend
}

@(test)
animator_reuses_least_recent_slot :: proc(t: ^testing.T) {
	a: Animator
	for i in 0 ..< ANIM_SLOTS {
		animator_frame(&a, f64(i), i + 1)
		_ = fade(&a, u32(i + 1), 1)
	}
	animator_frame(&a, 50, 50)
	_ = fade(&a, 100, 1) // evicts id 1 (frame 1)
	for s in a.slots {testing.expect(t, s.id != 1)}
	testing.expect_value(t, a.slots[0].id, 100)
}

@(test)
blink_phases_and_stop :: proc(t: ^testing.T) {
	testing.expect(t, blink_on(5, 5), "on right after activity")
	testing.expect(t, blink_on(5, 5 + BLINK_HALF_S * 0.5), "on in the first phase")
	testing.expect(t, !blink_on(5, 5 + BLINK_HALF_S * 1.5), "off in the second phase")
	testing.expect(t, blink_on(5, 5 + BLINK_HALF_S * 2.5), "on again")
	testing.expect(t, blink_on(5, 5 + BLINK_STOP_S), "solid after the stop")
	testing.expect(t, blink_on(5, 4), "clock before activity: on")

	at, ok := blink_next(5, 5.1)
	testing.expect(t, ok && at == 5 + BLINK_HALF_S, "first toggle")
	at, ok = blink_next(5, 5 + BLINK_HALF_S)
	testing.expectf(t, ok && abs(at - (5 + 2 * BLINK_HALF_S)) < 1e-9, "next toggle from a boundary: %v", at)
	at, ok = blink_next(5, 5 + BLINK_STOP_S - 0.01)
	testing.expect(t, ok && at <= 5 + BLINK_STOP_S, "last wake no later than the stop")
	_, ok = blink_next(5, 5 + BLINK_STOP_S)
	testing.expect(t, !ok, "no wake once stopped")
}

@(test)
scroll_glides_and_settles :: proc(t: ^testing.T) {
	s: Scroll
	dt := f32(1.0 / 60)
	first := scroll_step(&s, {0, 1}, dt)
	testing.expectf(t, first.y > 0 && first.y < 1, "a notch is not scrolled at once: %v", first.y)
	total := first.y
	prev := first.y
	frames := 1
	for scroll_active(s) && frames < 1000 {
		st := scroll_step(&s, {}, dt)
		// the last step also hands out the remainder (< SCROLL_REST, under half a pixel)
		testing.expectf(t, st.y <= prev + SCROLL_REST, "ease-out: steps shrink (%v after %v)", st.y, prev)
		prev = st.y
		total += st.y
		frames += 1
	}
	testing.expectf(t, abs(total - 1) < 1e-5, "the whole notch is scrolled: %v", total)
	testing.expectf(t, frames > 3 && frames < 30, "settles in a fraction of a second: %d frames", frames)
	testing.expect_value(t, s.pending, [2]f32{})
}

@(test)
scroll_accumulates_and_reverses :: proc(t: ^testing.T) {
	s: Scroll
	dt := f32(1.0 / 60)
	_ = scroll_step(&s, {0, 1}, dt)
	_ = scroll_step(&s, {0, 1}, dt) // a second notch adds up
	testing.expect(t, s.pending.y > 1, "notches add up")
	back := scroll_step(&s, {0, -1}, dt) // against the direction: the rest is dropped
	testing.expect(t, back.y < 0 && s.pending.y < 0 && s.pending.y > -1, "reversed at once")
	x := scroll_step(&s, {2, 0}, dt) // axes are independent
	testing.expect(t, x.x > 0 && s.pending.y < 0, "horizontal on its own")
}
