#!/usr/bin/env python3
"""Draw the original Sodukromental village atlas with native pixel brushes."""

import json
from collections import Counter
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont


ROOT = Path(__file__).resolve().parents[2]
OUTPUT = ROOT / 'assets/colony/buildings'
CELL = 48
STAGES = ('foundation', 'frame', 'complete')
PALETTE = {
    'ink': '#292A30', 'deep': '#453438', 'bark': '#5F4137',
    'woodDark': '#804D37', 'wood': '#A66A47', 'woodLight': '#CF915B',
    'woodGold': '#EDBA79', 'brickDark': '#8A5148', 'brick': '#BB6B56',
    'brickLight': '#D9916E', 'blush': '#F8C0B0', 'ivory': '#FBF0D0',
    'wall': '#F0CEA0', 'wallShade': '#D5A478', 'sand': '#BD8D66',
    'earth': '#B79C6C', 'earthLight': '#D9BC8A', 'stoneDark': '#555461',
    'stone': '#797584', 'stoneLight': '#A39C9C', 'chalk': '#D1C4B4',
    'slateDark': '#34434A', 'slate': '#4D6570', 'slateLight': '#6E8790',
    'tealDark': '#28515B', 'teal': '#387E83', 'tealLight': '#5EABAE',
    'water': '#80C8D2', 'cyan': '#C5E9F0', 'mossDark': '#485431',
    'moss': '#6D773A', 'leaf': '#9C9B43', 'pearEdge': '#827615',
    'pear': '#E6DC53', 'wheatDark': '#926033', 'wheat': '#C58B40',
    'wheatLight': '#E9B659', 'torch': '#FFE59A', 'white': '#FFF7E0',
    'roseDark': '#853D49', 'rose': '#C05A61', 'shadow': '#3A36442C',
    'shadowCore': '#292A3049', 'paper': '#FBF6E8', 'muted': '#49545D',
}


class Pixel:
    """Inclusive endpoints, integer coordinates and deliberate pixel clusters."""

    def __init__(self):
        self.image = Image.new('RGBA', (CELL, CELL))
        self.draw = ImageDraw.Draw(self.image)

    def box(self, x1, y1, x2, y2, color):
        self.draw.rectangle((x1, y1, x2, y2), fill=PALETTE[color])

    def poly(self, points, color, edge=None):
        self.draw.polygon(points, fill=PALETTE[color], outline=PALETTE[edge] if edge else None)

    def line(self, points, color, width=1):
        self.draw.line(points, fill=PALETTE[color], width=width)

    def dots(self, points, color):
        self.draw.point(points, fill=PALETTE[color])

    def material(self, points, colors):
        """Clip hand-placed staggered shingle courses inside a roof pitch."""
        shade, tile, light, edge = colors
        self.poly(points, tile, edge)
        mask = Image.new('L', self.image.size)
        m = ImageDraw.Draw(mask)
        m.polygon(points, fill=255, outline=0)
        surface = self.image.copy()
        grain = ImageDraw.Draw(surface)
        x0, y0, x1, y1 = mask.getbbox()
        for row, y in enumerate(range(y0 + 2, y1, 3)):
            grain.line((x0, y, x1, y), fill=PALETTE[shade])
            for x in range(x0 + 3 + row % 2 * 3, x1 + 2, 6):
                grain.line((x, y - 2, x, y - 1), fill=PALETTE[shade])
                grain.line((x - 3, y - 2, x - 1, y - 2), fill=PALETTE[light])
        self.image.paste(surface, (0, 0), mask)


SLATE = ('slateDark', 'slate', 'slateLight', 'ink')
COPPER = ('brickDark', 'brick', 'brickLight', 'deep')
THATCH = ('wheatDark', 'wheat', 'wheatLight', 'bark')
JADE = ('tealDark', 'teal', 'tealLight', 'ink')
MOSS = ('mossDark', 'moss', 'leaf', 'deep')


def shadow(p, left, right, y=40):
    p.poly([(left, y + 1), (left + 5, y - 2), (right - 7, y - 3),
            (right - 2, y - 1), (right, y + 1), (right - 2, y + 3),
            (left + 5, y + 3)], 'shadow')
    p.poly([(left + 4, y + 1), (left + 8, y - 1), (right - 7, y - 1),
            (right - 4, y + 1), (right - 7, y + 2), (left + 5, y + 2)], 'shadowCore')


def rubble(p, x, y):
    p.poly([(x, y + 1), (x + 1, y), (x + 3, y), (x + 4, y + 1),
            (x + 3, y + 2), (x, y + 2)], 'stoneDark')
    p.line([(x + 1, y), (x + 3, y)], 'stoneLight')
    p.dots([(x + 1, y + 1)], 'stone')


def plinth(p, left, right, y, side=5):
    p.poly([(left, y), (left + side, y - 4), (right, y - 4),
            (right, y), (right - side, y + 3), (left, y + 3)], 'stoneDark', 'deep')
    p.poly([(left + 1, y), (left + side, y - 3), (right - 1, y - 3),
            (right - side, y)], 'chalk')
    p.box(left + 1, y + 1, right - side - 1, y + 2, 'stone')
    for x in range(left + 5, right - side, 6):
        p.line([(x, y + 1), (x, y + 2)], 'stoneDark')
        p.dots([(x + 1, y + 1)], 'stoneLight')
    p.line([(right - side + 1, y + 1), (right - 1, y - 2)], 'stone')


def boarded(p, left, top, right, bottom, side=0):
    p.box(left, top, right, bottom, 'wallShade')
    p.box(left + 1, top + 1, right - 1, bottom - 2, 'wall')
    for index, y in enumerate(range(top + 4, bottom, 4)):
        p.line([(left + 1, y), (right - 1, y)], 'sand')
        p.line([(left + 2 + index % 2 * 5, y - 1), (left + 6 + index % 2 * 5, y - 1)], 'ivory')
    if side:
        p.poly([(right, top), (right + side, top - 4), (right + side, bottom - 4),
                (right, bottom)], 'sand', 'deep')
        for y in range(top + 4, bottom, 4):
            p.line([(right + 1, y), (right + side - 1, y - 3)], 'wood')
    p.box(left, top + 1, left + 1, bottom, 'woodDark')
    p.box(right - 1, top + 1, right, bottom, 'woodDark')
    p.line([(left, top), (right, top)], 'deep')
    p.line([(left, bottom), (right, bottom)], 'bark')
    p.line([(left + 1, top + 1), (left + 1, bottom - 1)], 'woodLight')


def gable(p, left, peak, right, eave, top, depth, tiles):
    shade, tile, light, edge = tiles
    p.material([(peak, top), (peak + depth, top - 3), (right + depth, eave - 3),
                (right, eave), (right - 1, eave + 2)], (edge, shade, tile, edge))
    p.material([(left, eave), (peak, top), (right, eave), (right - 2, eave + 1),
                (peak, top + 4), (left + 2, eave + 1)], tiles)
    p.line([(left + 1, eave - 1), (peak, top + 1)], light)
    p.line([(peak, top + 1), (peak + depth - 1, top - 2)], light)
    p.line([(peak + 2, top + 3), (right - 1, eave)], tile)
    p.dots([(left + 1, eave + 1), (right - 1, eave + 1)], 'woodGold')


def timber(p, a, b):
    p.line([a, b], 'bark', 4)
    p.line([a, b], 'wood', 2)
    p.line([(a[0], a[1] - 1), (b[0], b[1] - 1)], 'woodLight')
    p.dots([a, b], 'woodGold')


def door(p, x, y, width=7, height=11, open=True):
    p.poly([(x, y + height), (x, y + 3), (x + 2, y), (x + width - 3, y),
            (x + width - 1, y + 3), (x + width - 1, y + height)], 'woodDark', 'deep')
    p.line([(x + 1, y + 3), (x + 2, y + 1), (x + width - 3, y + 1)], 'woodGold')
    p.box(x + 1, y + 4, x + width - 2, y + height - 1, 'ink' if open else 'wood')
    p.box(x + 2, y + 3, x + width - 3, y + 4, 'deep' if open else 'woodLight')
    p.line([(x + width - 2, y + 5), (x + width - 2, y + height - 1)], 'bark')
    if open:
        p.line([(x + 2, y + 5), (x + 2, y + height - 2)], 'slateDark')
    else:
        p.line([(x + width // 2, y + 5), (x + width // 2, y + height - 1)], 'woodDark')
        p.dots([(x + width - 3, y + height - 3)], 'torch')
    p.line([(x - 1, y + height), (x + width, y + height)], 'chalk')


def window(p, x, y, width=6, height=6, glass='torch'):
    p.box(x, y, x + width - 1, y + height - 1, 'deep')
    p.box(x + 1, y + 1, x + width - 2, y + height - 2, glass)
    p.line([(x + width // 2, y + 1), (x + width // 2, y + height - 2)], 'woodDark')
    p.line([(x + 1, y + height // 2), (x + width - 2, y + height // 2)], 'woodDark')
    p.dots([(x + 1, y + 1)], 'white')
    p.line([(x - 1, y + height), (x + width, y + height)], 'woodLight')


def lantern(p, x, y):
    p.line([(x - 1, y), (x + 2, y), (x + 2, y + 1)], 'bark')
    p.box(x + 1, y + 2, x + 3, y + 5, 'wheatDark')
    p.line([(x + 2, y + 2), (x + 2, y + 4)], 'torch')
    p.dots([(x + 3, y + 3)], 'wheatLight')


def sprig(p, x, y, bloom=None):
    p.poly([(x, y), (x + 1, y - 2), (x + 1, y - 4), (x + 3, y - 3),
            (x + 4, y - 5), (x + 4, y - 2), (x + 6, y - 3),
            (x + 5, y), (x + 4, y + 1), (x + 1, y + 1)], 'mossDark')
    p.line([(x + 2, y), (x + 3, y - 2), (x + 4, y - 3)], 'moss')
    p.dots([(x + 2, y - 2), (x + 4, y - 4), (x + 5, y - 2)], 'leaf')
    if bloom:
        p.dots([(x + 2, y - 3), (x + 4, y - 4)], bloom)


def crate(p, x, y, width=7, height=7):
    p.poly([(x, y), (x + 2, y - 2), (x + width, y - 2), (x + width, y + height - 2),
            (x + width - 2, y + height), (x, y + height)], 'woodDark', 'deep')
    p.line([(x + 1, y), (x + 3, y - 1), (x + width - 1, y - 1)], 'woodGold')
    p.box(x + 1, y + 1, x + width - 3, y + height - 1, 'wood')
    p.line([(x + 1, y + height - 1), (x + width - 3, y + 1)], 'woodGold')
    p.line([(x + width - 2, y + 1), (x + width - 2, y + height - 1)], 'bark')


def logs(p, x, y):
    for dx, dy in ((0, -4), (5, -4), (10, -4), (3, -8), (8, -8), (6, -12)):
        a, b = x + dx, y + dy
        p.poly([(a, b), (a + 3, b - 2), (a + 6, b - 2), (a + 7, b),
                (a + 7, b + 2), (a + 5, b + 3), (a + 1, b + 3),
                (a, b + 2)], 'woodDark', 'deep')
        p.poly([(a, b), (a + 2, b - 1), (a + 4, b), (a + 4, b + 2),
                (a + 2, b + 3), (a, b + 2)], 'woodGold', 'bark')
        p.dots([(a + 1, b), (a + 2, b + 1)], 'woodLight')
        p.dots([(a + 2, b + 2)], 'woodDark')


def nest(p):
    shadow(p, 4, 44)
    plinth(p, 7, 40, 39)
    # Woven eaves over a round den. Leave the opening readable at 1×.
    p.poly([(9, 36), (9, 27), (14, 20), (20, 16), (29, 16), (35, 19),
            (40, 24), (41, 34), (37, 38), (30, 40), (14, 39)], 'wheatDark', 'deep')
    p.material([(6, 31), (8, 23), (12, 18), (18, 14), (24, 13), (30, 14),
                (36, 17), (41, 23), (43, 29), (38, 31), (31, 26), (26, 23),
                (18, 23), (13, 28), (11, 32)], THATCH)
    p.line([(10, 23), (16, 17), (22, 15), (28, 15), (34, 18)], 'torch')
    p.line([(8, 26), (6, 25), (5, 21)], 'woodDark')
    p.line([(35, 19), (39, 18), (42, 14)], 'woodDark')
    p.line([(36, 20), (41, 21), (44, 19)], 'wheatLight')
    p.line([(10, 33), (16, 35), (32, 36), (38, 33)], 'woodLight')
    p.poly([(15, 38), (15, 32), (18, 28), (22, 26), (27, 27), (31, 30),
            (33, 38), (30, 40), (17, 40)], 'deep', 'woodDark')
    p.poly([(17, 38), (17, 33), (20, 29), (24, 28), (28, 30), (30, 34),
            (31, 38), (27, 39), (20, 39)], 'ink')
    p.line([(15, 33), (19, 28), (23, 27), (27, 28)], 'wheatLight')
    p.poly([(17, 39), (21, 36), (26, 36), (29, 38), (28, 40), (19, 40)], 'moss')
    p.line([(19, 38), (24, 37), (27, 38)], 'leaf')
    p.dots([(22, 39), (25, 39)], 'pear')
    sprig(p, 6, 39, 'ivory')
    sprig(p, 35, 39)
    p.dots([(34, 40), (41, 39), (11, 41)], 'earthLight')


def house_copper(p):
    shadow(p, 4, 45)
    plinth(p, 7, 41, 39, 6)
    boarded(p, 9, 22, 33, 39, 7)
    p.poly([(10, 24), (21, 11), (33, 24)], 'wall', 'bark')
    p.line([(11, 22), (31, 22)], 'brickLight')
    p.box(31, 7, 35, 18, 'brickDark')
    p.box(32, 7, 34, 16, 'brick')
    p.box(30, 6, 36, 8, 'stoneDark')
    p.line([(31, 6), (35, 6)], 'chalk')
    p.dots([(32, 11), (33, 13)], 'blush')
    gable(p, 6, 21, 35, 24, 9, 7, COPPER)
    window(p, 18, 18, 6, 5)
    door(p, 13, 27, 8, 12)
    window(p, 25, 27, 6, 6, 'cyan')
    p.box(24, 34, 31, 36, 'woodDark')
    p.line([(25, 34), (30, 34)], 'moss')
    p.dots([(25, 33), (27, 34), (29, 33)], 'blush')
    lantern(p, 8, 27)
    p.poly([(5, 36), (6, 33), (9, 33), (10, 35), (10, 40), (5, 40)], 'woodDark', 'deep')
    p.line([(6, 35), (8, 35)], 'woodGold')
    sprig(p, 34, 37, 'torch')


def house_moss(p):
    shadow(p, 3, 46)
    plinth(p, 5, 43, 39)
    boarded(p, 7, 25, 36, 39, 6)
    p.poly([(6, 24), (13, 14), (21, 12), (32, 15), (37, 20), (42, 21),
            (44, 27), (37, 29), (31, 28), (17, 27), (10, 29), (4, 28)], 'mossDark', 'ink')
    p.material([(5, 26), (14, 14), (21, 11), (31, 14), (36, 19), (40, 20),
                (43, 26), (36, 27), (30, 25), (18, 25), (11, 27)], MOSS)
    p.line([(8, 24), (15, 15), (21, 13), (29, 15)], 'leaf')
    p.line([(7, 28), (13, 28), (18, 26), (30, 26), (36, 28), (41, 27)], 'woodGold')
    p.poly([(14, 23), (18, 18), (23, 18), (27, 23), (26, 28), (15, 28)], 'wood', 'bark')
    p.line([(13, 23), (18, 17), (23, 17), (28, 23)], 'ink', 2)
    p.line([(14, 22), (18, 18), (23, 18), (26, 21)], 'wheatLight')
    window(p, 18, 21, 6, 5, 'torch')
    window(p, 10, 30, 6, 5, 'cyan')
    door(p, 23, 29, 8, 10)
    lantern(p, 31, 29)
    p.box(8, 36, 15, 38, 'woodDark')
    p.line([(9, 36), (14, 36)], 'woodGold')
    p.line([(9, 39), (13, 39)], 'wood')
    sprig(p, 36, 39, 'blush')
    p.dots([(3, 40), (8, 42), (43, 38)], 'earthLight')


def lodge(p):
    shadow(p, 2, 46)
    plinth(p, 4, 34, 39)
    p.box(6, 22, 28, 37, 'woodDark')
    p.box(8, 23, 27, 37, 'deep')
    p.box(10, 25, 24, 36, 'bark')
    p.poly([(6, 23), (16, 12), (28, 23)], 'wood', 'bark')
    p.line([(7, 23), (27, 23)], 'woodGold')
    gable(p, 3, 16, 29, 23, 9, 8, SLATE)
    p.line([(6, 24), (6, 38)], 'bark', 3)
    p.line([(6, 25), (6, 37)], 'woodGold')
    p.line([(26, 23), (26, 38)], 'woodDark', 3)
    p.line([(25, 24), (25, 37)], 'woodLight')
    window(p, 14, 17, 6, 5)
    p.line([(10, 28), (21, 28)], 'woodLight')
    p.line([(11, 28), (11, 31)], 'chalk')
    p.line([(15, 28), (15, 30), (17, 30)], 'stoneLight')
    p.line([(20, 28), (20, 32)], 'woodGold')
    p.box(9, 34, 22, 35, 'woodLight')
    p.line([(10, 36), (21, 36)], 'woodDark')
    p.dots([(11, 37), (20, 37)], 'woodGold')
    p.poly([(25, 25), (32, 24), (42, 27), (42, 29), (33, 28), (26, 28)], 'wall', 'bark')
    p.line([(26, 26), (32, 25), (41, 28)], 'ivory')
    p.line([(41, 29), (41, 38)], 'deep', 2)
    p.dots([(41, 29), (41, 36)], 'woodGold')
    logs(p, 28, 39)
    p.poly([(22, 38), (25, 37), (28, 38), (28, 41), (27, 42), (22, 42)], 'woodDark', 'deep')
    p.line([(23, 38), (27, 38)], 'woodGold')
    p.line([(23, 39), (23, 41)], 'woodLight')
    sprig(p, 3, 40)


def storehouse(p):
    shadow(p, 4, 46)
    plinth(p, 6, 44, 39, 6)
    boarded(p, 9, 22, 34, 39, 6)
    p.poly([(9, 23), (20, 11), (33, 23)], 'wall', 'bark')
    gable(p, 5, 20, 35, 23, 7, 7, JADE)
    window(p, 17, 18, 7, 6, 'cyan')
    p.poly([(12, 39), (12, 31), (15, 27), (27, 27), (31, 31), (31, 39)], 'deep', 'woodDark')
    p.box(15, 32, 28, 38, 'ink')
    p.line([(13, 30), (16, 28), (26, 28), (29, 30)], 'woodGold')
    p.box(11, 31, 14, 38, 'woodDark')
    p.box(29, 31, 32, 38, 'woodDark')
    p.line([(11, 33), (14, 33)], 'stoneLight')
    p.line([(29, 33), (32, 33)], 'stoneLight')
    p.line([(11, 37), (14, 37)], 'woodLight')
    p.line([(29, 37), (32, 37)], 'woodLight')
    crate(p, 17, 35, 7, 4)
    crate(p, 22, 33, 6, 5)
    p.poly([(17, 33), (18, 31), (21, 31), (22, 33), (21, 35), (18, 35)], 'wall', 'bark')
    timber(p, (30, 12), (43, 12))
    timber(p, (32, 20), (39, 13))
    p.box(41, 13, 44, 16, 'bark')
    p.box(42, 14, 43, 15, 'woodGold')
    p.line([(16, 40), (30, 40)], 'chalk')
    crate(p, 35, 36, 7, 5)
    sprig(p, 4, 40)


def lodge_yard(p):
    shadow(p, 3, 45)
    plinth(p, 4, 42, 39, 6)
    p.box(26, 24, 39, 37, 'woodDark')
    p.box(28, 26, 37, 36, 'deep')
    p.material([(22, 22), (29, 16), (43, 19), (46, 25), (25, 26)], COPPER)
    timber(p, (26, 26), (26, 38))
    timber(p, (41, 25), (41, 38))
    p.line([(29, 30), (38, 30)], 'woodLight')
    p.line([(29, 34), (39, 34)], 'woodGold')
    logs(p, 27, 38)
    timber(p, (6, 36), (9, 23))
    timber(p, (10, 24), (21, 22))
    p.line([(16, 22), (16, 29)], 'woodGold')
    p.box(8, 36, 19, 39, 'bark')
    p.line([(8, 36), (19, 36)], 'woodGold')
    p.line([(9, 37), (17, 37)], 'woodLight')
    sprig(p, 5, 39, 'blush')


def storehouse_covered(p):
    shadow(p, 2, 46)
    plinth(p, 3, 42, 40, 7)
    p.box(7, 24, 41, 38, 'woodDark')
    p.box(9, 26, 38, 37, 'deep')
    p.material([(3, 22), (10, 14), (34, 12), (45, 18), (43, 24), (8, 27)], SLATE)
    p.line([(6, 23), (34, 19), (43, 21)], 'slateLight')
    p.line([(8, 26), (43, 24)], 'woodGold')
    timber(p, (8, 27), (8, 40))
    timber(p, (41, 24), (41, 38))
    p.box(24, 23, 29, 26, 'bark')
    p.line([(25, 24), (28, 24)], 'woodGold')
    crate(p, 10, 34, 8, 5)
    crate(p, 33, 32, 6, 7)
    p.line([(16, 40), (32, 40)], 'woodLight')
    sprig(p, 4, 39)


def water_tower_open(p):
    shadow(p, 4, 45)
    plinth(p, 6, 41, 40, 5)
    timber(p, (13, 17), (8, 39))
    timber(p, (31, 20), (37, 39))
    timber(p, (12, 36), (32, 21))
    timber(p, (13, 22), (32, 37))
    p.poly([(8, 11), (14, 7), (33, 8), (38, 12), (36, 22),
            (30, 25), (13, 24), (9, 21)], 'woodDark', 'ink')
    p.poly([(10, 12), (17, 9), (30, 9), (36, 12), (30, 15),
            (16, 15)], 'tealDark', 'woodGold')
    p.line([(16, 12), (23, 11), (31, 12), (27, 13)], 'cyan')
    for x in (13, 17, 21, 25, 31, 35):
        p.line([(x, 16), (x, 21)], 'woodLight')
    p.line([(10, 21), (16, 23), (31, 23), (36, 20)], 'slateDark', 2)
    p.box(26, 15, 30, 20, 'bark')
    p.line([(28, 16), (28, 19)], 'cyan')
    p.line([(29, 25), (29, 30), (35, 30), (35, 33)], 'bark', 3)
    p.line([(29, 25), (29, 29), (35, 29), (35, 31)], 'wheatLight')
    p.line([(31, 28), (33, 28)], 'brickLight')
    p.box(32, 37, 38, 39, 'tealDark')
    p.line([(32, 37), (38, 37)], 'cyan')
    sprig(p, 6, 40, 'ivory')


def workshop(p):
    shadow(p, 2, 46)
    plinth(p, 4, 43, 39, 6)
    boarded(p, 8, 23, 36, 39, 5)
    p.poly([(8, 23), (19, 14), (35, 23)], 'wallShade', 'bark')
    gable(p, 4, 19, 38, 23, 12, 6, SLATE)
    # Twin chimney stacks and a warm smithy recessed under the striped awning.
    p.box(28, 8, 32, 17, 'stoneDark')
    p.box(28, 8, 30, 16, 'stone')
    p.line([(28, 10), (32, 10)], 'stoneLight')
    p.box(27, 7, 33, 8, 'ink')
    p.line([(28, 7), (32, 7)], 'chalk')
    p.box(34, 11, 37, 17, 'stoneDark')
    p.line([(33, 10), (38, 10)], 'stoneLight')
    p.box(10, 27, 25, 38, 'deep')
    p.poly([(13, 37), (13, 33), (16, 29), (21, 29), (24, 33), (24, 37)], 'stone', 'ink')
    p.poly([(15, 36), (15, 33), (17, 31), (20, 31), (22, 33), (22, 36)], 'roseDark')
    p.poly([(16, 36), (16, 34), (18, 32), (19, 34), (21, 33), (21, 36)], 'wheatLight')
    p.dots([(18, 35), (19, 36)], 'torch')
    p.poly([(25, 25), (37, 24), (43, 28), (42, 31), (28, 31), (23, 29)], 'rose', 'deep')
    p.poly([(26, 26), (29, 25), (32, 29), (31, 30), (28, 30)], 'blush')
    p.poly([(33, 25), (36, 25), (40, 28), (39, 30), (36, 30)], 'ivory')
    p.line([(29, 31), (29, 39)], 'bark', 2)
    p.line([(41, 31), (41, 38)], 'bark', 2)
    p.line([(30, 38), (39, 38)], 'woodGold')
    p.poly([(32, 34), (40, 34), (38, 36), (36, 36), (36, 38), (38, 38),
            (38, 39), (32, 39), (32, 38), (34, 37), (34, 36), (32, 36)], 'slateDark', 'ink')
    p.line([(33, 34), (39, 34)], 'chalk')
    crate(p, 4, 36, 6, 5)
    lantern(p, 7, 27)
    p.dots([(22, 39), (23, 39), (19, 38)], 'wheatLight')


def water_tower(p):
    shadow(p, 4, 45)
    plinth(p, 8, 39, 39, 5)
    p.line([(13, 22), (9, 39)], 'deep', 4)
    p.line([(14, 23), (10, 38)], 'woodLight', 2)
    p.line([(32, 22), (36, 38)], 'deep', 4)
    p.line([(31, 22), (35, 36)], 'wood', 2)
    timber(p, (13, 36), (31, 25))
    timber(p, (13, 25), (33, 36))
    p.box(7, 38, 13, 41, 'stoneDark')
    p.box(8, 38, 12, 39, 'stoneLight')
    p.box(33, 36, 39, 40, 'stoneDark')
    p.box(34, 37, 38, 38, 'stoneLight')
    p.poly([(10, 10), (14, 7), (31, 7), (36, 10), (36, 21), (33, 24),
            (14, 24), (10, 21)], 'tealDark', 'ink')
    p.box(12, 11, 31, 21, 'teal')
    p.box(14, 11, 16, 20, 'tealLight')
    p.line([(19, 11), (19, 22)], 'tealDark')
    p.line([(25, 11), (25, 23)], 'tealDark')
    p.line([(32, 12), (32, 22)], 'tealDark')
    p.poly([(8, 10), (11, 7), (17, 5), (22, 2), (27, 3), (34, 6),
            (38, 9), (36, 11), (12, 12)], 'slate', 'ink')
    p.line([(11, 9), (18, 7), (23, 4), (27, 5)], 'slateLight')
    p.line([(13, 9), (30, 8), (35, 9)], 'slateDark')
    p.line([(15, 8), (18, 7)], 'leaf')
    p.box(22, 1, 24, 3, 'deep')
    p.dots([(23, 1), (22, 2)], 'woodGold')
    p.line([(10, 20), (13, 22), (32, 22), (36, 20)], 'woodLight', 2)
    p.dots([(14, 22), (19, 22), (24, 22), (30, 22), (34, 21)], 'wall')
    p.box(24, 12, 30, 20, 'bark')
    p.box(25, 13, 29, 19, 'ivory')
    p.box(26, 13, 27, 18, 'tealDark')
    p.box(26, 16, 27, 18, 'water')
    p.dots([(28, 14), (28, 16), (28, 18)], 'woodDark')
    p.line([(27, 24), (27, 30), (33, 30), (33, 32)], 'bark', 3)
    p.line([(27, 24), (27, 29), (33, 29), (33, 31)], 'wheatLight')
    p.line([(30, 27), (30, 29)], 'woodDark')
    p.line([(28, 27), (32, 27)], 'brickLight')
    p.box(31, 37, 36, 39, 'tealDark')
    p.line([(30, 37), (36, 37)], 'cyan')
    sprig(p, 5, 40, 'ivory')
    sprig(p, 38, 39)


def village_center(p):
    shadow(p, 2, 46)
    plinth(p, 3, 45, 39, 7)
    p.poly([(8, 36), (16, 33), (38, 33), (43, 36), (35, 39), (8, 39)], 'earthLight')
    p.line([(13, 36), (37, 36)], 'chalk')
    p.dots([(15, 39), (20, 38), (30, 39), (37, 35)], 'sand')
    # A canopy makes a small square around an unoccupied fountain and benches.
    timber(p, (8, 21), (8, 35))
    timber(p, (38, 20), (38, 34))
    p.line([(14, 19), (14, 29)], 'woodDark', 2)
    p.line([(42, 19), (42, 30)], 'bark', 2)
    p.poly([(4, 22), (9, 14), (24, 10), (40, 13), (45, 20), (43, 23),
            (30, 21), (20, 23), (9, 24)], 'woodDark', 'deep')
    p.poly([(5, 21), (10, 15), (24, 11), (39, 14), (44, 20), (31, 19),
            (20, 21), (9, 22)], 'pearEdge')
    p.poly([(8, 19), (12, 15), (17, 14), (15, 20), (11, 21), (6, 21)], 'pear')
    p.poly([(19, 20), (21, 12), (25, 12), (27, 19)], 'torch')
    p.poly([(33, 19), (30, 12), (35, 13), (40, 18)], 'pear')
    p.line([(11, 24), (16, 24), (21, 23), (26, 23), (30, 22), (38, 23)], 'ivory')
    p.line([(9, 24), (14, 27), (22, 27), (29, 25), (37, 23)], 'bark')
    for x, y, cloth in ((14, 26, 'rose'), (20, 27, 'cyan'), (26, 26, 'pear'), (33, 24, 'brickLight')):
        p.poly([(x, y), (x + 3, y), (x + 1, y + 3)], cloth)
    p.line([(6, 36), (14, 36)], 'woodLight', 2)
    p.line([(34, 35), (41, 35)], 'woodLight', 2)
    p.dots([(7, 38), (13, 38), (35, 37), (40, 37)], 'bark')
    p.poly([(15, 35), (18, 32), (29, 32), (34, 35), (31, 39),
            (19, 39)], 'stoneDark', 'deep')
    p.poly([(16, 34), (20, 31), (29, 31), (33, 34), (30, 37), (20, 37)], 'stoneLight')
    p.poly([(18, 34), (21, 32), (28, 32), (31, 34), (28, 36), (21, 36)], 'teal')
    p.line([(21, 35), (28, 35)], 'water')
    p.line([(24, 30), (24, 34)], 'slateDark', 2)
    p.line([(23, 30), (25, 30)], 'chalk')
    p.line([(25, 30), (27, 30), (28, 32)], 'cyan')
    sprig(p, 4, 39, 'blush')
    p.dots([(42, 37), (43, 36), (40, 38)], 'leaf')


def meeting_hall(p):
    shadow(p, 1, 46)
    plinth(p, 2, 45, 39, 5)
    boarded(p, 5, 26, 38, 39, 5)
    p.material([(3, 28), (9, 22), (15, 21), (34, 20), (42, 22),
                (45, 25), (38, 28)], THATCH)
    p.line([(4, 27), (15, 23), (36, 22), (42, 24)], 'wheatLight')
    p.poly([(14, 38), (14, 19), (24, 10), (33, 18), (33, 39)], 'wall', 'bark')
    p.poly([(30, 21), (34, 18), (35, 36), (31, 39)], 'wood', 'bark')
    p.line([(15, 23), (15, 39)], 'woodDark', 2)
    p.line([(31, 20), (31, 39)], 'woodDark', 2)
    p.box(20, 8, 26, 13, 'woodDark')
    p.box(21, 8, 23, 11, 'ink')
    p.poly([(19, 8), (22, 3), (24, 3), (28, 8)], 'tealDark', 'ink')
    p.line([(20, 7), (23, 4), (25, 6)], 'tealLight')
    p.line([(23, 3), (23, 1)], 'deep')
    p.line([(24, 1), (30, 1), (28, 3), (24, 3)], 'rose')
    gable(p, 11, 23, 33, 21, 11, 5, THATCH)
    window(p, 20, 17, 7, 6, 'torch')
    p.line([(17, 25), (29, 25)], 'sand')
    door(p, 19, 26, 10, 13)
    p.line([(21, 36), (21, 38)], 'tealDark')
    window(p, 8, 30, 5, 5)
    window(p, 35, 30, 5, 5)
    p.box(11, 24, 13, 31, 'deep')
    p.line([(12, 25), (12, 28)], 'rose')
    p.dots([(12, 25), (12, 30)], 'torch')
    p.box(34, 23, 36, 30, 'deep')
    p.line([(35, 24), (35, 27)], 'rose')
    p.dots([(35, 24), (35, 29)], 'torch')
    p.line([(17, 41), (31, 41)], 'stoneDark', 2)
    p.line([(18, 40), (30, 40)], 'chalk')
    sprig(p, 3, 39, 'ivory')
    sprig(p, 38, 38)


def practice_site(p):
    shadow(p, 2, 46)
    p.poly([(4, 36), (12, 30), (33, 30), (45, 35), (45, 38),
            (37, 41), (11, 41), (4, 39)], 'earth', 'woodDark')
    p.poly([(6, 36), (13, 32), (32, 31), (44, 35), (37, 39), (12, 39)], 'earthLight')
    p.line([(6, 37), (12, 40), (35, 40), (43, 37)], 'wallShade')
    p.dots([(13, 36), (18, 38), (22, 36), (26, 39), (30, 36), (37, 37)], 'earth')
    # Low fitting rail and sample timbers for an unobstructed work area.
    timber(p, (9, 27), (9, 36))
    timber(p, (39, 24), (39, 34))
    timber(p, (9, 28), (39, 25))
    timber(p, (11, 32), (37, 30))
    p.line([(12, 29), (17, 32), (23, 32), (30, 31), (35, 28)], 'deep')
    for x, y in ((12, 28), (23, 27), (35, 26)):
        p.box(x, y, x + 2, y + 2, 'stoneDark')
        p.dots([(x, y), (x + 1, y)], 'chalk')
    p.poly([(8, 36), (12, 34), (19, 34), (20, 36), (17, 38), (9, 38)], 'woodDark', 'bark')
    p.line([(9, 36), (13, 35), (18, 35)], 'woodGold')
    p.poly([(28, 36), (33, 34), (41, 35), (42, 37), (38, 39), (29, 38)], 'woodDark', 'bark')
    p.line([(29, 36), (34, 35), (40, 36)], 'woodGold')
    p.line([(24, 35), (21, 38)], 'bark')
    p.line([(23, 35), (24, 36)], 'stoneLight')
    p.line([(40, 23), (43, 18), (43, 13)], 'woodDark')
    p.poly([(43, 13), (46, 15), (43, 17)], 'blush', 'brickDark')
    sprig(p, 3, 39)
    rubble(p, 38, 39)


def memorial(p):
    shadow(p, 5, 45)
    plinth(p, 7, 42, 39, 5)
    p.poly([(12, 36), (17, 33), (33, 33), (37, 36), (37, 39), (12, 39)], 'stoneDark', 'deep')
    p.line([(13, 36), (17, 34), (33, 34), (35, 36)], 'chalk')
    p.line([(14, 38), (35, 38)], 'stone')
    p.poly([(16, 35), (17, 20), (21, 16), (25, 10), (29, 17), (32, 20),
            (34, 35)], 'stoneDark', 'ink')
    p.poly([(17, 34), (18, 21), (22, 17), (25, 12), (27, 20), (28, 34)], 'stoneLight')
    p.poly([(27, 34), (28, 21), (31, 22), (32, 34)], 'stone')
    p.line([(17, 31), (19, 21), (22, 18), (25, 13)], 'chalk')
    p.poly([(20, 24), (24, 19), (29, 24), (25, 30)], 'slateDark', 'stoneDark')
    p.poly([(22, 24), (24, 21), (27, 24), (25, 27)], 'wheatLight')
    p.dots([(24, 22), (24, 23), (25, 24)], 'torch')
    p.line([(20, 31), (27, 31)], 'stoneDark')
    p.line([(21, 32), (25, 32)], 'chalk')
    p.box(10, 34, 13, 37, 'woodDark')
    p.box(11, 32, 12, 35, 'ivory')
    p.dots([(11, 31)], 'torch')
    p.box(35, 34, 38, 37, 'woodDark')
    p.box(36, 31, 37, 35, 'ivory')
    p.dots([(36, 30)], 'wheatLight')
    sprig(p, 7, 40, 'blush')
    sprig(p, 33, 40, 'ivory')
    p.line([(15, 39), (18, 37), (22, 38)], 'moss')
    p.dots([(17, 38), (19, 37), (21, 39), (32, 37), (34, 39)], 'rose')


def peg(p, x, y):
    p.line([(x, y - 3), (x, y + 1)], 'bark', 2)
    p.line([(x, y - 3), (x, y)], 'woodGold')


def construction(p, art, framing):
    """Draw the same foot of each building before its silhouette fills out."""
    left, right, y, depth, posts, peak, kind = art['construction']
    shadow(p, max(1, left - 3), min(46, right + 3))
    if kind in ('yard', 'den', 'square'):
        p.poly([(left, y), (left + 5, y - depth), (right - 5, y - depth),
                (right, y), (right - 5, y + 2), (left + 3, y + 2)], 'earth', 'woodDark')
        p.poly([(left + 1, y - 1), (left + 6, y - depth + 1), (right - 6, y - depth + 1),
                (right - 2, y - 1), (right - 6, y + 1), (left + 3, y + 1)], 'earthLight')
        p.dots([(left + 7, y), (left + 10, y - 2), (right - 11, y - 2), (right - 6, y)], 'earth')
    else:
        plinth(p, left, right, y, depth)
    if not framing:
        p.line([(left + 1, y - 4), (left + depth + 1, y - depth - 4),
                (right - 2, y - depth - 4), (right - depth, y - 3)], 'ivory')
        p.line([(left + 1, y - 3), (left + depth + 1, y - depth - 3),
                (right - 2, y - depth - 3), (right - depth, y - 2)], 'wood')
        for px, py in ((left + 1, y), (left + depth + 1, y - depth),
                       (right - 2, y - depth), (right - depth, y + 1)):
            peg(p, px, py)
        rubble(p, min(41, right - 1), y + 1)
        return

    a, b, top = posts
    if kind == 'tower':
        timber(p, (a + 4, top), (a, y))
        timber(p, (b - 4, top), (b, y - 1))
        timber(p, (a + 4, top), (b - 4, top))
        timber(p, (a + 4, top + 2), (b - 2, y - 3))
        timber(p, (a + 2, y - 3), (b - 4, top + 2))
        p.poly([(a + 3, top - 1), (a + 8, top - 5), (b - 8, top - 5),
                (b - 3, top - 1)], 'wood', 'bark')
        p.line([(a + 6, top - 2), (b - 5, top - 2)], 'woodGold')
    elif kind == 'stone':
        p.poly([(a, y), (a + 1, top + 6), (peak[0], peak[1]), (b, top + 6),
                (b + 1, y)], 'stone', 'deep')
        p.line([(a + 1, y - 1), (a + 2, top + 7), (peak[0], peak[1] + 1)], 'chalk')
        p.line([(a + 2, top + 10), (b, top + 10)], 'stoneDark')
        p.line([(a + 2, top + 14), (b + 1, top + 14)], 'stoneDark')
        p.line([(a + 6, top + 10), (a + 6, top + 13)], 'stoneDark')
        rubble(p, b + 2, y)
    elif kind == 'den':
        for offset in (0, 4):
            p.line([(a + offset, y - 1), (a + 3 + offset, top + 5),
                    (peak[0] + offset, peak[1]), (b - 4 + offset, top + 4),
                    (b - 2 + offset, y - 2)], 'bark', 3)
            p.line([(a + offset, y - 2), (a + 3 + offset, top + 4),
                    (peak[0] + offset, peak[1] - 1), (b - 4 + offset, top + 3)], 'woodGold')
        p.line([(a - 1, y - 4), (a + 6, y - 5), (b - 3, y - 5)], 'woodDark')
        p.line([(a + 1, y - 5), (a + 6, y - 6), (a + 13, y - 6)], 'wheatLight')
    else:
        far = min(b + depth, 44)
        timber(p, (far, top - 3), (far, y - 4))
        timber(p, (a, top), (a, y))
        timber(p, (b, top), (b, y))
        timber(p, (a, top), (b, top))
        timber(p, (b, top), (far, top - 3))
        timber(p, (a, top + 6), (a + 6, top))
        timber(p, (b - 6, top), (b, top + 6))
        if peak:
            timber(p, (a, top), peak)
            timber(p, peak, (b, top))
            timber(p, peak, (min(peak[0] + depth, 43), peak[1] - 3))
        if kind == 'hall':
            timber(p, (17, 20), (17, 38))
            timber(p, (31, 20), (31, 38))
            timber(p, (17, 20), (31, 20))
        elif kind == 'shop':
            timber(p, (b - 1, top + 8), (b + 6, top + 9))
            timber(p, (b + 6, top + 9), (b + 6, y))
        elif kind == 'home':
            timber(p, (a + 2, y - 4), (a + 10, y - 4))
    if kind in ('square', 'yard'):
        p.line([(a + 4, y - 3), (b - 4, y - 3)], 'ivory')
    if kind != 'stone':
        p.line([(left + 1, y + 2), (left + 5, y + 2)], 'woodGold')


ART = [
    dict(id='nest', buildingId='nest', label='Nest', draw=nest,
         construction=(7, 40, 39, 5, (12, 35, 24), (22, 17), 'den'),
         access=(23, 44), door=(23, 40), footprint=(8, 34, 33, 8), cover=(9, 19, 31, 13),
         jobs={'sleep': (23, 44)}, attachments={'door': (23, 40)},
         sockets={'roof': [(24, 17)], 'support': [(13, 32), (34, 32)], 'ring': [(24, 31)]}),
    dict(id='house-copper', buildingId='house', label='Copper gable', draw=house_copper,
         construction=(7, 41, 39, 6, (10, 32, 23), (21, 13), 'home'),
         access=(16, 44), door=(16, 39), footprint=(7, 34, 34, 8), cover=(9, 15, 30, 10),
         jobs={'sleep': (16, 44)}, attachments={'door': (16, 39), 'sleepWindow': (27, 30)},
         sockets={'roof': [(21, 13)], 'support': [(10, 29), (32, 29), (38, 26)],
                  'ring': [(21, 20)], 'beam': [(21, 25)]}),
    dict(id='house-moss', buildingId='house', label='Moss-roof cottage', draw=house_moss,
         construction=(5, 43, 39, 6, (8, 36, 26), (21, 17), 'home'),
         access=(26, 44), door=(26, 39), footprint=(5, 34, 38, 8), cover=(7, 18, 35, 10),
         jobs={'sleep': (26, 44)}, attachments={'door': (26, 39), 'sleepWindow': (12, 32)},
         sockets={'roof': [(21, 17)], 'support': [(8, 30), (36, 30), (42, 28)],
                  'ring': [(20, 22)], 'beam': [(23, 27)]}),
    dict(id='lodge', buildingId='lodge', label='Cutting lodge', draw=lodge,
         construction=(4, 40, 39, 5, (6, 27, 23), (16, 13), 'shop'),
         access=(16, 44), door=(16, 39), footprint=(4, 34, 40, 9), cover=(6, 15, 25, 10),
         jobs={'cut': (24, 44), 'timber': (36, 44)}, attachments={'cuttingBlock': (25, 37)},
         sockets={'roof': [(16, 13)], 'support': [(6, 28), (27, 28)], 'beam': [(16, 23)]}),
    dict(id='storehouse', buildingId='storehouse', label='Hoist storehouse', draw=storehouse,
         construction=(6, 44, 39, 6, (9, 34, 22), (20, 10), 'gable'),
         access=(23, 44), door=(23, 40), footprint=(6, 34, 38, 8), cover=(9, 12, 30, 12),
         jobs={'load': (24, 44)}, attachments={'hoistPulley': (43, 16)},
         sockets={'roof': [(20, 11)], 'support': [(9, 29), (34, 29)], 'beam': [(22, 27), (37, 12)]}),
    dict(id='workshop', buildingId='workshop', label='Kiln workshop', draw=workshop,
         construction=(4, 38, 39, 5, (8, 35, 24), (19, 15), 'shop'),
         access=(33, 44), door=(33, 40), footprint=(4, 34, 39, 8), cover=(7, 15, 34, 13),
         jobs={'assemble': (33, 44), 'forge': (18, 43)},
         attachments={'forgeMouth': (18, 35), 'workbench': (36, 34)},
         sockets={'roof': [(19, 15)], 'support': [(8, 29), (35, 29), (41, 33)], 'beam': [(21, 24), (34, 27)]}),
    dict(id='village-center', buildingId='village-center', label='Canopy square', draw=village_center,
         construction=(3, 45, 39, 7, (8, 38, 23), (24, 15), 'square'),
         access=(24, 44), door=None, footprint=(3, 32, 42, 10), cover=(7, 15, 36, 10),
         jobs={'gather': (24, 44), 'socialWest': (10, 44), 'socialEast': (38, 43)},
         attachments={'fountainSpout': (25, 30)},
         sockets={'roof': [(24, 14)], 'support': [(8, 30), (38, 29)], 'beam': [(24, 23)]}),
    dict(id='water-tower', buildingId='water-tower', label='Water tower', draw=water_tower,
         construction=(8, 39, 39, 5, (10, 36, 24), None, 'tower'),
         access=(31, 43), door=None, footprint=(8, 35, 31, 7), cover=(10, 8, 27, 16),
         jobs={'drink': (31, 43), 'fill': (31, 43), 'survey': (23, 44)},
         attachments={'tapOutlet': (33, 32), 'gauge': (27, 16), 'dripBasin': (33, 36)},
         sockets={'support': [(12, 32), (34, 32)], 'ring': [(23, 20)], 'beam': [(23, 29)]}),
    dict(id='meeting-hall', buildingId='meeting-hall', label='Meeting hall', draw=meeting_hall,
         construction=(2, 45, 39, 5, (6, 39, 26), (23, 14), 'hall'),
         access=(23, 44), door=(23, 39), footprint=(2, 34, 43, 9), cover=(4, 15, 40, 14),
         jobs={'meet': (23, 44), 'assemble': (23, 44)}, attachments={'door': (23, 39), 'flag': (24, 1)},
         sockets={'roof': [(18, 22), (30, 17)], 'support': [(6, 31), (15, 28), (31, 27), (39, 32)],
                  'beam': [(12, 26), (34, 25)]}),
    dict(id='practice-site', buildingId='practice-site', label='Practice rail', draw=practice_site,
         construction=(4, 45, 39, 8, (9, 36, 29), None, 'yard'),
         access=(24, 44), door=None, footprint=(4, 30, 41, 12), cover=(9, 25, 31, 8),
         jobs={'practice': (24, 44), 'fit': (24, 44)}, attachments={'fittingRail': (24, 29)},
         sockets={'beam': [(24, 28)]}),
    dict(id='memorial', buildingId='memorial', label='Colony memorial', draw=memorial,
         construction=(7, 42, 39, 5, (17, 31, 21), (25, 15), 'stone'),
         access=(24, 44), door=None, footprint=(7, 34, 35, 8), cover=(17, 16, 15, 20),
         jobs={'honor': (24, 44), 'assemble': (24, 44)}, attachments={'inlay': (25, 24)},
         sockets={'roof': [(25, 14)], 'support': [(18, 26), (31, 28)], 'beam': [(24, 33)]}),
    dict(id='lodge-yard', buildingId='lodge', label='Open cutting yard', draw=lodge_yard,
         construction=(5, 41, 40, 5, (24, 37, 25), (31, 17), 'shop'),
         access=(30, 44), door=None, footprint=(4, 35, 38, 8), cover=(22, 17, 23, 10),
         jobs={'cut': (14, 44), 'timber': (34, 44)}, attachments={'cuttingBlock': (14, 36)},
         sockets={'roof': [(31, 17)], 'support': [(25, 29), (41, 29)], 'beam': [(33, 27)]}),
    dict(id='storehouse-covered', buildingId='storehouse', label='Covered loading bay', draw=storehouse_covered,
         construction=(4, 40, 38, 6, (9, 37, 26), (33, 15), 'shop'),
         access=(25, 45), door=(25, 40), footprint=(3, 34, 39, 9), cover=(6, 15, 37, 13),
         jobs={'load': (24, 45)}, attachments={'hoistPulley': (26, 22)},
         sockets={'roof': [(33, 15)], 'support': [(8, 31), (41, 31)], 'beam': [(25, 25), (25, 27)]}),
    dict(id='water-tower-open', buildingId='water-tower', label='Open rain tower', draw=water_tower_open,
         construction=(6, 41, 40, 5, (11, 32, 24), None, 'tower'),
         access=(33, 45), door=None, footprint=(6, 35, 35, 9), cover=(8, 8, 30, 15),
         jobs={'drink': (33, 45), 'fill': (33, 45), 'survey': (23, 45)},
         attachments={'tapOutlet': (35, 33), 'gauge': (28, 17), 'dripBasin': (35, 37)},
         sockets={'support': [(11, 32), (32, 32)], 'ring': [(25, 21)], 'beam': [(22, 29)]}),
]


SOURCE = {
    'credit': 'Sodukromental project — original pixel art drawn for the game',
    'license': 'Project asset supplied for use in Sodukromental',
    'path': 'tools/art/draw_core_buildings.py',
    'method': 'Hand-authored integer-coordinate pixels, lines and polygon clusters',
}


def make_atlas():
    atlas = Image.new('RGBA', (CELL * len(ART), CELL * len(STAGES)))
    metadata = {
        'schemaVersion': 1,
        'image': 'core.png',
        'nativeScale': 1,
        'cell': [CELL, CELL],
        'coordinates': {
            'origin': 'top-left', 'x': 'right', 'y': 'down', 'units': 'native pixels',
            'rectangles': '[x,y,width,height] with exclusive right and bottom edges',
            'points': '[x,y] measured from the local sprite origin',
            'frames': 'atlas rectangles', 'footprint': 'solid ground-contact rectangle',
            'cover': 'local area under or immediately behind the visible structure',
            'foot': 'place this local bottom-ground pivot at the world plot',
            'access': 'reachable standing point outside the ground-contact rectangle',
            'door': 'visible threshold, or null for buildings without an entrance',
        },
        'source': SOURCE,
        'palette': PALETTE,
        'stages': STAGES,
        'variants': {},
        'sprites': {},
    }
    for column, art in enumerate(ART):
        sprite = {key: value for key, value in art.items() if key not in ('id', 'draw', 'construction')}
        sprite['foot'] = [24, 41]
        sprite['jobs'] = {'build': art['access'], **art['jobs']}
        sprite['frames'] = {}
        for row, stage in enumerate(STAGES):
            pixel = Pixel()
            if stage == 'complete':
                art['draw'](pixel)
            else:
                construction(pixel, art, framing=stage == 'frame')
            x, y = column * CELL, row * CELL
            atlas.paste(pixel.image, (x, y))
            sprite['frames'][stage] = [x, y, CELL, CELL]
        sprite_id = art['id']
        metadata['variants'].setdefault(art['buildingId'], []).append(sprite_id)
        metadata['sprites'][sprite_id] = sprite
    return atlas, metadata


def frame_image(atlas, rect):
    x, y, width, height = rect
    return atlas.crop((x, y, x + width, y + height))


def make_contact_sheet(atlas, sprites):
    paper = PALETTE['paper']
    rows = (len(sprites) + 3) // 4
    canvas = Image.new('RGBA', (1140, 163 + rows * 209), paper)
    draw = ImageDraw.Draw(canvas)
    fonts = ROOT / 'assets/fonts'
    title = ImageFont.truetype(fonts / 'PlusJakartaSans.ttf', 38)
    label = ImageFont.truetype(fonts / 'PlusJakartaSans.ttf', 17)
    detail = ImageFont.truetype(fonts / 'JetBrainsMono.ttf', 12)
    draw.text((44, 33), 'Colony buildings', font=title, fill=PALETTE['ink'])
    draw.text((46, 89), 'Finished sprites with foundation and framing stages', font=detail, fill=PALETTE['muted'])
    draw.line([(44, 117), (1096, 117)], fill='#D0BD95')
    for index, art in enumerate(sprites.values()):
        row, column = divmod(index, 4)
        x, y = 44 + column * 268, 129 + row * 209
        draw.text((x + 1, y + 162), art['label'], font=label, fill=PALETTE['ink'])
        draw.line([(x + 1, y + 190), (x + 225, y + 190)], fill='#E2D4B5')
        draw.line([(x + 163, y + 38), (x + 163, y + 142)], fill='#E2D4B5')
        complete = frame_image(atlas, art['frames']['complete'])
        complete = complete.resize((CELL * 3, CELL * 3), Image.Resampling.NEAREST)
        canvas.alpha_composite(complete, (x + 3, y + 8))
        for mini_index, stage in enumerate(STAGES[:2]):
            mini_y = y + 36 + mini_index * 56
            canvas.alpha_composite(frame_image(atlas, art['frames'][stage]), (x + 180, mini_y))
    return canvas.convert('RGB')


def validate(atlas, manifest):
    outlines = set()
    frame_bytes = set()
    values = Counter(atlas.getchannel('A').tobytes())
    assert set(values) == {0, 44, 73, 255}, values
    for name, art in manifest['sprites'].items():
        def check_point(point):
            assert all(0 <= coordinate < CELL for coordinate in point), (name, point)

        for point in (art['foot'], art['access'], art['door'], *art['jobs'].values(), *art['attachments'].values()):
            if point is not None:
                check_point(point)
        for sockets in art['sockets'].values():
            for point in sockets:
                check_point(point)
        for rect in (art['cover'], art['footprint']):
            x, y, w, h = rect
            assert 0 <= x < x + w <= CELL and 0 <= y < y + h <= CELL, (name, rect)
        for stage in STAGES:
            frame = frame_image(atlas, art['frames'][stage])
            assert frame.size == (CELL, CELL) and frame.getbbox(), (name, stage)
            left, top, right, bottom = frame.getbbox()
            assert 0 < left < right < CELL and 0 < top < bottom < CELL, (name, stage, frame.getbbox())
            assert frame.tobytes() not in frame_bytes, (name, stage)
            frame_bytes.add(frame.tobytes())
        outline = frame.getchannel('A').point(lambda alpha: 255 if alpha == 255 else 0).tobytes()
        assert outline not in outlines, name
        outlines.add(outline)
        for point in art['jobs'].values():
            assert frame.getpixel(tuple(point))[3] < 255, (name, point)
    found_buildings = {entry['buildingId'] for entry in ART}
    assert set(manifest['variants']) == found_buildings
    print(f'{len(outlines)} distinct silhouettes, {len(frame_bytes)} unique frames, {atlas.width}×{atlas.height} RGBA atlas')


def main():
    atlas, metadata = make_atlas()
    validate(atlas, metadata)
    OUTPUT.mkdir(parents=True, exist_ok=True)
    atlas.save(OUTPUT / 'core.png', optimize=True)
    (OUTPUT / 'buildings.json').write_text(json.dumps(metadata, indent=2, ensure_ascii=False) + '\n')
    make_contact_sheet(atlas, metadata['sprites']).save(ROOT / 'docs/evidence/phase4-building-atlas.png', optimize=True)


if __name__ == '__main__':
    main()
