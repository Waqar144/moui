#!/usr/bin/env python3
"""Builds an icon font + Odin enum from a set of single-path SVG icons.

Default source: the npm package @rocket.chat/icons (MIT, Rocket.Chat Technologies Corp.),
directory dist/svg, with the icons in tools/icons/roch_icons.txt. Each icon gets a Private Use
Area codepoint (--first-codepoint + index), so icon characters never collide with text or emoji.
The output is assets/fonts/RocketChatIcons.ttf and app/chat/icon_codes.odin (package chat).

The glyphs are built from the SVGs, not taken from the package's own font: that font crops every
glyph to its bounding box, which loses the designers' padding (icons would sit unevenly).
Here the SVG viewBox maps to the 1-em square, which is centred vertically in a line box of
--box-ratio em (as the host's text fonts), so Clay centres icons like any other text.

Options (defaults are roch's):
    svg_dir                 directory of the SVG files
    --icons FILE            icon list: one "Odin_Name svg-name" per line, # comments
                            (default: tools/icons/roch_icons.txt)
    --ttf PATH              the font file to write (default: assets/fonts/RocketChatIcons.ttf)
    --odin PATH             the Odin source to write (default: app/chat/icon_codes.odin)
    --package NAME          Odin package name (default: chat)
    --family NAME           font family name (default: Rocket.Chat Icons (subset))
    --copyright TEXT        name-table copyright (default: Rocket.Chat's)
    --source TEXT           attribution in the header (default: @rocket.chat/icons (MIT))
    --box-ratio FLOAT       line box of the host's text fonts in em (default: 1.362)
    --first-codepoint N     first codepoint, hex like 0xE000 (default: 0xE000)

Usage (needs: pip install fonttools skia-pathops):
    npm pack @rocket.chat/icons && tar xzf rocket.chat-icons-*.tgz
    python3 tools/icons/build_icons.py package/dist/svg
Then run ./build.py check && ./build.py test.
"""

import argparse
import os
import sys
import xml.etree.ElementTree as ET

import pathops
from fontTools.fontBuilder import FontBuilder
from fontTools.pens.areaPen import AreaPen
from fontTools.pens.cu2quPen import Cu2QuPen
from fontTools.pens.recordingPen import RecordingPen
from fontTools.pens.reverseContourPen import ReverseContourPen
from fontTools.pens.transformPen import TransformPen
from fontTools.pens.ttGlyphPen import TTGlyphPen
from fontTools.svgLib.path import parse_path

UPM = 1024
# Line box of roch's text fonts in em (app/chat/theme.odin: NOTO_BOX_RATIO).
DEFAULT_BOX_RATIO = 1.362
DEFAULT_FIRST_CODEPOINT = 0xE000
DEFAULT_FAMILY = "Rocket.Chat Icons (subset)"
DEFAULT_COPYRIGHT = "Copyright (c) Rocket.Chat Technologies Corp. MIT License."
DEFAULT_SOURCE = "@rocket.chat/icons (MIT)"

SVG_NS = "{http://www.w3.org/2000/svg}"


def glyph_from_svg(path):
    root = ET.parse(path).getroot()
    vb = [float(v) for v in root.get("viewBox").split()]
    vx, vy, vw, vh = vb
    if vw != vh:
        sys.exit(f"{path}: viewBox is not square")
    parts = []
    for el in root.iter():
        tag = el.tag.replace(SVG_NS, "")
        if tag in ("svg", "title", "desc", "defs"):
            continue
        if tag != "path":
            sys.exit(f"{path}: unsupported element <{tag}>")
        if el.get("transform") or el.get("stroke"):
            sys.exit(f"{path}: transforms/strokes are not supported")
        p = pathops.Path()
        parse_path(el.get("d"), p.getPen())
        if el.get("fill-rule") == "evenodd":
            p.fillType = pathops.FillType.EVEN_ODD
        p.simplify(fix_winding=True)  # -> nonzero winding, as TrueType renders
        parts.append(p)
    # Union of all <path>s.
    rec = RecordingPen()
    pathops.union(parts, rec)

    # SVG (y down, viewBox) -> font units (y up, 1 em = viewBox).
    s = UPM / vw
    tt = TTGlyphPen(None)
    cu = Cu2QuPen(tt, max_err=0.5, reverse_direction=False)
    area = AreaPen()
    tf = (s, 0, 0, -s, -vx * s, (vy + vh) * s)
    rec.replay(TransformPen(area, tf))
    # TrueType wants clockwise outer contours (negative area in y-up coordinates).
    target = cu if area.value < 0 else ReverseContourPen(cu)
    rec.replay(TransformPen(target, tf))
    return tt.glyph()


def parse_icons_file(path):
    """(Odin name, SVG name) pairs; blank lines and # comments are skipped."""
    icons = []
    with open(path, encoding="utf-8") as f:
        for lineno, line in enumerate(f, 1):
            line = line.strip()
            if not line or line.startswith("#"):
                continue
            fields = line.split()
            if len(fields) != 2:
                sys.exit(f"{path}:{lineno}: expected 'Odin_Name svg-name', got {line!r}")
            icons.append((fields[0], fields[1]))
    if not icons:
        sys.exit(f"{path}: no icons")
    return icons


def odin_rune_escape(cp):
    """Odin string escape of codepoint `cp`: \\u takes exactly 4 hex digits, \\U 8."""
    return f"\\u{cp:04X}" if cp <= 0xFFFF else f"\\U{cp:08X}"


def display_path(path, repo):
    """`path` relative to `repo` when inside it, else as given."""
    rel = os.path.relpath(os.path.abspath(path), repo)
    if rel == os.pardir or rel.startswith(os.pardir + os.sep):
        return path
    return rel


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    repo = os.path.dirname(os.path.dirname(here))

    ap = argparse.ArgumentParser(description="Build an icon font + Odin enum from SVGs.")
    ap.add_argument("svg_dir", help="directory of the SVG files")
    ap.add_argument("--icons", default=os.path.join(here, "roch_icons.txt"), metavar="FILE")
    ap.add_argument("--ttf", default=os.path.join(repo, "assets/fonts/RocketChatIcons.ttf"), metavar="PATH")
    ap.add_argument("--odin", default=os.path.join(repo, "app/chat/icon_codes.odin"), metavar="PATH")
    ap.add_argument("--package", default="chat", metavar="NAME")
    ap.add_argument("--family", default=DEFAULT_FAMILY, metavar="NAME")
    ap.add_argument("--copyright", default=DEFAULT_COPYRIGHT, metavar="TEXT")
    ap.add_argument("--source", default=DEFAULT_SOURCE, metavar="TEXT")
    ap.add_argument("--box-ratio", type=float, default=DEFAULT_BOX_RATIO, metavar="FLOAT")
    ap.add_argument(
        "--first-codepoint",
        type=lambda s: int(s, 16),
        default=DEFAULT_FIRST_CODEPOINT,
        metavar="N",
        help="hex, e.g. 0xE000",
    )
    args = ap.parse_args()

    ascent = round(UPM * (1 + (args.box_ratio - 1) / 2))
    descent = ascent - round(UPM * args.box_ratio)  # negative

    icons = parse_icons_file(args.icons)
    names = [".notdef"] + [f"icon_{odin.lower()}" for odin, _ in icons]
    glyphs = {".notdef": TTGlyphPen(None).glyph()}
    cmap = {}
    for i, (odin, svg) in enumerate(icons):
        gname = f"icon_{odin.lower()}"
        glyphs[gname] = glyph_from_svg(os.path.join(args.svg_dir, svg + ".svg"))
        cmap[args.first_codepoint + i] = gname

    fb = FontBuilder(UPM, isTTF=True)
    fb.setupGlyphOrder(names)
    fb.setupCharacterMap(cmap)
    fb.setupGlyf(glyphs)
    metrics = {}
    for n in names:
        g = glyphs[n]
        g.recalcBounds(fb.font["glyf"])
        metrics[n] = (UPM, getattr(g, "xMin", 0))
    fb.setupHorizontalMetrics(metrics)
    fb.setupHorizontalHeader(ascent=ascent, descent=descent, lineGap=0)
    fb.setupNameTable({"familyName": args.family, "styleName": "Regular", "copyright": args.copyright})
    fb.setupOS2(
        sTypoAscender=ascent,
        sTypoDescender=descent,
        sTypoLineGap=0,
        usWinAscent=ascent,
        usWinDescent=-descent,
        version=4,
        fsSelection=0x40 | 0x80,  # REGULAR, USE_TYPO_METRICS
    )
    fb.setupPost()
    fb.save(args.ttf)

    lines = [
        f"package {args.package}",
        "",
        f"// Generated by tools/icons/build_icons.py from {args.source}. Do not edit.",
        f"// Each icon is one Private Use Area character of {display_path(args.ttf, repo)}.",
        "",
        f"Icon :: enum {'u8' if len(icons) <= 256 else 'u16'} {{",
    ]
    lines += [f"\t{odin}, // {svg}" for odin, svg in icons]
    lines += ["}", "", "icon_text := [Icon]string {"]
    lines += [f'\t.{odin} = "{odin_rune_escape(args.first_codepoint + i)}",' for i, (odin, _) in enumerate(icons)]
    lines += ["}", ""]
    with open(args.odin, "w") as f:
        f.write("\n".join(lines))
    print(f"{args.ttf}: {len(icons)} icons, {os.path.getsize(args.ttf)} bytes")
    print(f"{args.odin}")


if __name__ == "__main__":
    main()
