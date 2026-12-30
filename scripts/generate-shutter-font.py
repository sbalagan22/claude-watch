#!/usr/bin/env python3
"""Makes phoneapp/ClaudeWatchIsland/Shutter.ttf (needs fonttools).

Even digits are a solid block and odd ones are empty, so a running timer opens
and closes like a shutter. The Dynamic Island turns its gem with it.
"""
from pathlib import Path
from fontTools.fontBuilder import FontBuilder
from fontTools.pens.ttGlyphPen import TTGlyphPen

def block(filled):
    pen = TTGlyphPen(None)
    if filled:
        pen.moveTo((0, -200)); pen.lineTo((0, 1000)); pen.lineTo((1000, 1000)); pen.lineTo((1000, -200)); pen.closePath()
    return pen.glyph()

digits = [f"d{n}" for n in range(10)]
names = [".notdef", "none"] + digits
font = FontBuilder(1000, isTTF=True)
font.setupGlyphOrder(names)
font.setupCharacterMap({ord(":"): "none", ord(" "): "none", ord("."): "none", ord("-"): "none", 0x2026: "none",
                        **{ord(str(n)): f"d{n}" for n in range(10)}})
font.setupGlyf({name: block(name in digits and int(name[1]) % 2 == 0) for name in names})
font.setupHorizontalMetrics({name: (1000 if name in digits else 0, 0) for name in names})
font.setupHorizontalHeader(ascent=1000, descent=-200)
font.setupNameTable({"familyName": "Shutter", "styleName": "Regular", "psName": "Shutter-Regular", "fullName": "Shutter", "uniqueFontIdentifier": "Shutter"})
font.setupOS2(sTypoAscender=1000, sTypoDescender=-200, usWinAscent=1000, usWinDescent=200)
font.setupPost()
font.save(Path(__file__).parent.parent / "phoneapp/ClaudeWatchIsland/Shutter.ttf")
