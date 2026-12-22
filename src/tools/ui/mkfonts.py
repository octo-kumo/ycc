#!/usr/bin/env python3
"""Build src/y/std/ui/assets from the upstream fonts.

    src/tools/ui/mkfonts.py INTER_DIR JETBRAINS_MONO.ttf LUCIDE.ttf LUCIDE_CODEPOINTS.json

Each font is cut to the characters below, loses its hinting and layout tables, and
gets its pair kerning (GPOS) flattened into an old-style `kern` table: ui_font.y
reads glyf, cmap, hmtx and kern, and nothing else. Lucide is cut to ICONS and its
glyphs are renumbered to U+E000.. in the order of icons.txt.
"""
import io, json, os, sys
from fontTools import subset
from fontTools.ttLib import TTFont, newTable
from fontTools.ttLib.tables._k_e_r_n import KernTable_format_0

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "y", "std", "ui", "assets")
TEXT = (list(range(0x20, 0x7f)) + list(range(0xa0, 0x180)) + list(range(0x384, 0x3cf)) +
        list(range(0x400, 0x460)) + [0x2010, 0x2011, 0x2012, 0x2013, 0x2014, 0x2018, 0x2019, 0x201a,
        0x201c, 0x201d, 0x201e, 0x2020, 0x2021, 0x2022, 0x2026, 0x2030, 0x2032, 0x2033, 0x2039, 0x203a,
        0x20ac, 0x2116, 0x2122, 0x2190, 0x2191, 0x2192, 0x2193, 0x2194, 0x2195, 0x21b5, 0x21e7, 0x2202,
        0x2206, 0x220f, 0x2211, 0x2212, 0x221a, 0x221e, 0x222b, 0x2248, 0x2260, 0x2264, 0x2265, 0x2303,
        0x2318, 0x2325, 0x232b, 0x23ce, 0x25a0, 0x25b2, 0x25b6, 0x25bc, 0x25c0, 0x25cf, 0x25cb, 0x2605, 0x2713, 0x2717,
        0xfffd])
KERN = set(range(0x21, 0x7f)) | set(range(0xc0, 0x100)) | {0x2013, 0x2014, 0x2018, 0x2019, 0x201c, 0x201d}
ICONS = """activity alert-circle alert-triangle align-center align-justify align-left align-right archive arrow-down
arrow-left arrow-right arrow-up arrow-up-right at-sign badge-check ban bar-chart battery bell bell-off bold book book-open
bookmark bot box braces briefcase brush bug building calculator calendar camera chart-line chart-pie check check-check
chevron-down chevron-left chevron-right chevron-up chevrons-left chevrons-right chevrons-up-down circle circle-check
circle-dot circle-help circle-play circle-plus circle-user circle-x clipboard clock cloud cloud-upload code coffee columns-2
command compass copy corner-down-left cpu credit-card crop database disc dollar-sign download droplet ellipsis
ellipsis-vertical eraser external-link eye eye-off feather file file-code file-plus file-text files filter flag flame
folder folder-open folder-plus function-square gauge gift git-branch git-commit git-merge git-pull-request globe grid-2x2
grip-vertical hammer hard-drive hash headphones heart hexagon highlighter history home image inbox info italic key keyboard
lamp languages laptop layers layout-dashboard layout-grid leaf library life-buoy lightbulb link list list-checks list-ordered
list-todo loader loader-circle lock log-in log-out mail map map-pin maximize maximize-2 menu message-circle
message-square mic mic-off minimize-2 minus monitor moon more-horizontal mouse-pointer move music navigation network
newspaper octagon-alert package palette panel-bottom panel-left panel-right paperclip pause pen pencil phone pie-chart
pin pipette play plug plus power printer puzzle quote radio receipt redo refresh-cw repeat rocket rotate-ccw rotate-cw rss
ruler save scissors search send server settings share share-2 shield shield-check shopping-bag shopping-cart shuffle
sidebar skip-back skip-forward sliders-horizontal smartphone smile sparkles square square-check square-terminal star
stop-circle strikethrough sun table tag target terminal text-cursor thermometer thumbs-down thumbs-up timer toggle-left
trash trash-2 trending-down trending-up triangle triangle-alert trophy truck tv type umbrella underline undo unlink unlock
upload user user-check user-plus users video volume volume-2 volume-x wallet wand wand-sparkles watch wifi wifi-off wind
wrench x zap zoom-in zoom-out""".split()


def flat_kerning(font, codes):
    """GPOS pair adjustments (first value's XAdvance) between the glyphs of `codes`."""
    if "GPOS" not in font:
        return {}
    cmap = font.getBestCmap()
    names = {cmap[c] for c in codes if c in cmap}
    gpos = font["GPOS"].table
    wanted = {i for f in gpos.FeatureList.FeatureRecord if f.FeatureTag == "kern" for i in f.Feature.LookupListIndex}
    out = {}
    for i in sorted(wanted):
        for st in gpos.LookupList.Lookup[i].SubTable:
            if st.LookupType == 9:
                st = st.ExtSubTable
            if st.LookupType != 2:
                continue
            cover = [g for g in st.Coverage.glyphs if g in names]
            if st.Format == 1:
                index = {g: k for k, g in enumerate(st.Coverage.glyphs)}
                for g in cover:
                    for rec in st.PairSet[index[g]].PairValueRecord:
                        if rec.SecondGlyph in names and rec.Value1:
                            out.setdefault((g, rec.SecondGlyph), rec.Value1.XAdvance or 0)
            else:
                c1, c2 = st.ClassDef1.classDefs, st.ClassDef2.classDefs
                for g in cover:
                    row = st.Class1Record[c1.get(g, 0)].Class2Record
                    for h in names:
                        v = row[c2.get(h, 0)].Value1
                        if v:
                            out.setdefault((g, h), getattr(v, "XAdvance", 0) or 0)
    least = font["head"].unitsPerEm / 140
    return {k: v for k, v in out.items() if abs(v) >= least}


def cut(path, codes, kern, dest):
    font = TTFont(path)
    pairs = flat_kerning(font, kern) if kern else {}
    opt = subset.Options()
    opt.hinting = False
    opt.layout_features = []
    opt.notdef_outline = True
    opt.name_IDs = [0, 1, 2, 13, 14]
    opt.glyph_names = True
    opt.drop_tables += ["GSUB", "GPOS", "GDEF", "gasp", "DSIG", "FFTM", "MVAR", "STAT"]
    s = subset.Subsetter(opt)
    s.populate(unicodes=codes)
    s.subset(font)
    order = set(font.getGlyphOrder())
    pairs = {k: v for k, v in pairs.items() if k[0] in order and k[1] in order}
    if pairs:
        t = newTable("kern")
        t.version = 0
        sub = KernTable_format_0()
        sub.version, sub.coverage, sub.kernTable, sub.apple = 0, 1, pairs, False
        t.kernTables = [sub]
        font["kern"] = t
    font["post"].formatType = 3.0
    font.save(dest)
    print(f"{os.path.basename(dest):24} {os.path.getsize(dest):7} bytes {len(font.getGlyphOrder())} glyphs {len(pairs)} pairs")


def icons(path, codepoints, dest):
    table = json.load(open(codepoints))
    have = [n for n in sorted(set(ICONS)) if n in table]
    missing = sorted(set(ICONS) - set(have))
    if missing:
        print("not in this Lucide:", *missing)
    font = TTFont(path)
    cmap = font.getBestCmap()
    names = [cmap[table[n]] for n in have]
    opt = subset.Options()
    opt.hinting = False
    opt.layout_features = []
    opt.name_IDs = [0, 1, 13]
    opt.drop_tables += ["GSUB", "GPOS", "GDEF"]
    s = subset.Subsetter(opt)
    s.populate(unicodes=[table[n] for n in have])
    s.subset(font)
    for t in font["cmap"].tables:
        t.cmap = {0xE000 + i: g for i, g in enumerate(names)} if t.isUnicode() else {}
    font["post"].formatType = 3.0
    font.save(dest)
    with open(os.path.join(OUT, "icons.txt"), "w") as f:
        f.write("".join(n + "\n" for n in have))
    print(f"{os.path.basename(dest):24} {os.path.getsize(dest):7} bytes {len(have)} icons")


if __name__ == "__main__":
    if len(sys.argv) != 5:
        sys.exit(__doc__)
    inter, mono, lucide, codepoints = sys.argv[1:]
    for w in ("Regular", "Medium", "SemiBold"):
        cut(os.path.join(inter, f"Inter-{w}.ttf"), TEXT, KERN, os.path.join(OUT, f"Inter-{w}.ttf"))
    cut(mono, TEXT + list(range(0x2500, 0x25a0)), None, os.path.join(OUT, "Mono-Regular.ttf"))
    icons(lucide, codepoints, os.path.join(OUT, "Lucide.ttf"))
