# moui

An immediate-mode UI toolkit on Clay + SDL3. It is a library, not an app: it imports only
`deps:clay`, `core:*`, `vendor:*` (SDL3, `vendor:stb/image`), its own C bindings (`gui:c/freetype`,
`gui:c/harfbuzz`), and its own `gui:*` packages, never anything from an app. The collection name is
`gui:` (`-collection:gui=<path/to/moui>` on the compiler line).

## Dependencies and build helpers

`moui` owns and builds its own C dependencies (`clay`, `freetype`, `harfbuzz`) into `deps/` via
`build.py`. No `-define:MOUI_*_LIB` overrides are needed.

Host apps can import `build.py` (e.g. via `importlib`) and reuse:

- `moui_build.deps()` — downloads and builds `clay`, `freetype`, and `harfbuzz` into `moui/deps/`.
- `moui_build.collections()` — returns `["-collection:gui=<moui>", "-collection:deps=<moui>/deps"]`.

For standalone tests, `GUI_TEST_ASSETS` defaults to `assets` and is set to `testdata` by `build.py`.

Standalone check and test (downloads/builds `deps/` automatically):

```sh
./build.py check
./build.py test
```

## Packages

Every package below is a separate import (e.g. `import "gui:widgets"`).

- `widgets/`: the widgets and their platform contract: `Input` (keys, mouse, wheel, touch,
  time, screen size), `Key`, `Cursor`; host hooks `text_measurer`, `text_box_measurer` and `set_clipboard`;
  `Text_Edit` (single- or multi-line, masked, with or without undo; `text_edit_view` bare, `text_field` framed), `button`, `icon_button`, `pressed`,
  `app_bar_config`, `menu_panel`, `menu_at`, `menu_item`, `popup_panel`, `modal_backdrop`, `modal_panel`,
  `Toast` (`toast_show`, `toast_view`: a text for a few seconds), `tooltip`;
  their style structs, `Text_Font`;
  `Draw_List` (what a `clay.Custom` element draws), `Scroll_Area` (wheel/touch scrolling of
  Clay containers), `Scrollbar` (overlay thumb of a container, draggable, fades out), `popup_fade` / `slide_panel_offset` (over an `anim.Animator`).
- `backend/`: the only SDL package. Window and event loop, SDL events -> `widgets.Input`
  (`platform_input`), the window's geometry to keep between runs (`platform_get_geometry`,
  `platform_set_geometry`), Clay render commands -> `SDL_Renderer` (`clay_sdl_render`), fonts from a
  `[]Font_Def` with FreeType + HarfBuzz (`text_init`; `text_set_font_size` resizes one), colour emoji.
- `textwrap/`: pure word wrapping and byte-offset/position maths for `Text_Edit`.
- `vlist/`: pure logic of a virtualised list: height cache, visible range, spacers,
  anchoring, edge triggers; the UI measures with Clay and feeds it numbers.
- `anim/`: time-based helpers: `Tween`, `Animator` (ID-keyed fade / approach / hover colour), caret blink,
  smooth scrolling.
- `touch/`: one-finger gestures: tap vs drag, release velocity, fling.
- `glyphatlas/`: pure shelf packer for a glyph atlas.
- `emojigrid/`: grid of cells in titled sections: geometry and keyboard nav (`grid.odin`),
  Clay layout (`layout.odin`).
- `testkit/`: headless UI test harness (offscreen software renderer, Clay setup, golden PNG
  comparison) used by the widget and backend tests.
- `c/`: minimal Odin bindings for FreeType (`c/freetype`) and HarfBuzz (`c/harfbuzz`).

## Host contract

The host owns the window, all application state and the memory Clay runs in. Per frame:

- Fill `widgets.Input` — `backend.platform_input()` does this from SDL. Wrap it in your own
  struct if you need more, keeping the `widgets.Input` part embedded.
- Install `widgets.text_measurer` (`backend.measure_string`) and `widgets.set_clipboard` once at
  startup. Without them widgets measure text as zero width and copying does nothing.
- Point Clay at the frame: `clay.SetLayoutDimensions(inp.screen)` and
  `clay.SetPointerState(inp.mouse, inp.mouse_down)`, then `clay.BeginLayout()` /
  `clay.EndLayout(0)`. Clay's arena, element ids and measure callback are the host's.
- Build the style structs from your own theme and pass them in; widgets hold no colours.
- Widgets that can be clicked return `(clicked, hovered)`. They never set the mouse cursor: when
  `hovered` is true, call `backend.set_cursor(.Pointer)` (or `.Text`) yourself.
- Fade-ins are yours: pass the `overlay` colour to `popup_panel`, `modal_backdrop` or
  `menu_panel` (`{}` = none) and let your own start times drive the alpha.
- Ids come from you (`clay.ID("ok")`); the library never makes ids.

## Icons

An icon is a character of an icon font, drawn as ordinary text. Register the font as one more
`Font_Def` in `text_init` and pass the glyph string to `widgets.icon_button`, or as the `icon` of
`widgets.button` (with `Button_Style.icon_font`) and `widgets.menu_item`. Use a font whose
icons are single characters, ideally in the Private Use Area (U+E000..U+F8FF): the colour-emoji
path (`backend/emoji.odin`) only treats ranges from U+00A9/U+2600 up as emoji, so PUA
characters take the normal text path.

`tools/icons/build_icons.py` builds such a font and the matching Odin enum from single-path
SVGs (it needs `pip install fonttools skia-pathops`):

```sh
python3 tools/icons/build_icons.py path/to/svgs/ --icons my_icons.txt \
    --ttf assets/fonts/MyIcons.ttf --odin app/icon_codes.odin --box-ratio 1.362
```

`--box-ratio` is your text font's line box in em (ascent - descent), so icons centre in the same
box as your text; every other option is in the script's docstring.

## Theming and shadows

`widgets/` provides an opt-in built-in palette in `widgets/theme.odin`: `theme_dark()` and
`theme_light()` return a `Theme` of generic UI tokens (surfaces, text, borders, accent/semantic
colours, elevation shadow settings, radii and `control_h`). Style builders (`button_style`,
`icon_button_style`, `menu_style`, `popup_style`, `modal_style`, `toast_style`, `tooltip_style`,
`text_edit_style`, `scrollbar_style`,
`app_bar_style`) convert a `^Theme` into the widget `*_Style` structs. Widgets keep taking those
`*_Style` structs directly, so apps with custom palettes do not have to use `Theme`.

`Popup_Style` and `Modal_Style` carry optional `shadow_color`, `shadow_blur` and
`shadow_offset_y` fields (zero-valued = no shadow). When set, `popup_panel`, `menu_panel`,
`menu_at` and `modal_panel` attach a `^widgets.Panel_Shadow` (allocated in
`context.temp_allocator`) to `ElementDeclaration.userData`, which `backend/` draws as a soft
feathered multi-ring shadow behind the rectangle. Hosts can also emit shadows explicitly in a
`Draw_List` via `widgets.draw_shadow`.

## Minimal frame loop

A sketch, error handling omitted. The names are real.

```odin
import "gui:backend"
import "gui:widgets"
import clay "deps:clay"
import sdl "vendor:sdl3"

main :: proc() {
	backend.platform_init(cstring("demo"), 900, 640, 480, 360)
	assets := "assets" // fonts are looked up relative to this directory
	fonts := []backend.Font_Def{{path = cstring("fonts/NotoSans-Regular.ttf"), size = 14}}
	backend.text_init(backend.plat.renderer, assets, backend.platform_density(), fonts)
	widgets.text_measurer = backend.measure_string

	mem := make([]byte, 1 << 20) // Clay's arena; clay.MinMemorySize() is the minimum
	arena := clay.CreateArenaWithCapacityAndMemory(uint(len(mem)), raw_data(mem))
	clay.Initialize(arena, {900, 640}, {handler = clay_error}) // your error callback
	clay.SetMeasureTextFunction(clay_measure, nil) // your measure callback
	defer backend.text_shutdown()
	defer backend.platform_shutdown()

	style := widgets.Text_Edit_Style {
		font  = {id = 0, size = 14, line_h = 21},
		text  = {220, 220, 220, 255},
		muted = {140, 140, 140, 255},
	}
	button_st := widgets.Button_Style {
		font = {id = 0, size = 14, line_h = 21}, bg = {40, 43, 54, 255},
		fg = {222, 225, 232, 255}, radius = 6, height = 28, pad_x = 10,
	}
	field: widgets.Text_Edit // zeroed: single line, no undo
	n := 0

	for !backend.plat.quit {
		inp := backend.platform_input(wait = true)
		backend.text_set_density(assets, backend.platform_density())
		// Editing works on the previous frame's layout, before this frame's is built.
		widgets.te_mouse(&field, &inp)
		widgets.te_handle_input(&field, &inp) // the focused field only
		clay.SetLayoutDimensions({inp.screen.x, inp.screen.y})
		clay.SetPointerState(inp.mouse, inp.mouse_down)
		clay.BeginLayout()
		if clay.UI(clay.ID("root"))({layout = {sizing = {clay.SizingGrow(), clay.SizingGrow()}}}) {
			if widgets.text_edit_view(&style, &field, "name", true, "Type here") {
				backend.set_cursor(.Text)
			} // true: the pointer is over the text
			clicked, hovered := widgets.button(button_st, &inp, clay.ID("ok"), "OK")
			if clicked {n += 1}
			if hovered {backend.set_cursor(.Pointer)}
		}
		commands := clay.EndLayout(0)

		// clay_sdl_render only draws: the host clears and presents.
		sdl.SetRenderDrawColor(backend.plat.renderer, 0, 0, 0, 255)
		sdl.RenderClear(backend.plat.renderer)
		backend.clay_sdl_render(backend.plat.renderer, &commands)
		sdl.RenderPresent(backend.plat.renderer)
	}
}
```

## Tests

Pure packages, the widgets, and `testkit` have unit tests next to the code (`*_test.odin`):
`widgets`, `textwrap`, `vlist`, `anim`, `touch`, `glyphatlas`, `emojigrid` (grid logic plus a
headless Clay layout test), `testkit`, and `backend` (text and emoji, which need the built fonts).
Run them with `./build.py test`.
