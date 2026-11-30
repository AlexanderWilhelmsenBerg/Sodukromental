#!/usr/bin/env python3
"""Render the colony's work overlays as native, transparent sprite frames."""

import json

from PIL import Image

from draw_core_buildings import OUTPUT, Pixel


FRAME_WIDTH = 24
FRAME_HEIGHT = 26


def cutting(frame):
    p = Pixel()
    # A small piece of stock on the existing cutting block.
    p.poly([(6, 14), (13, 12), (17, 13), (17, 16), (10, 18),
            (7, 17)], 'wood', 'bark')
    p.line([(7, 14), (14, 13), (16, 13)], 'woodGold')
    p.poly([(6, 14), (8, 14), (10, 15), (10, 17), (8, 18),
            (6, 17)], 'woodLight', 'bark')
    p.dots([(7, 15), (8, 16)], 'torch')
    p.dots([(12, 16), (16, 15)], 'woodDark')

    dx, dy = ((-2, -1), (0, 0), (2, 1), (1, 0))[frame]
    x, y = 6 + dx, 8 + dy
    p.poly([(x, y), (x + 13, y + 2), (x + 10, y + 5), (x + 2, y + 4)],
           'stoneLight', 'ink')
    p.line([(x + 1, y + 1), (x + 11, y + 2)], 'white')
    p.line([(x + 3, y + 3), (x + 9, y + 4)], 'chalk')
    p.dots([(x + 4, y + 4), (x + 7, y + 5), (x + 10, y + 5)], 'ivory')
    p.poly([(x - 3, y - 2), (x, y - 2), (x + 2, y), (x + 1, y + 4),
            (x - 2, y + 4), (x - 4, y + 1)], 'brick', 'deep')
    p.line([(x - 3, y), (x - 1, y - 1), (x + 1, y)], 'brickLight')
    p.dots([(x - 2, y + 1), (x - 1, y + 2)], 'ink')

    bright, shade = (
        ([(14, 18)], [(13, 19), (17, 18)]),
        ([(15, 13), (18, 15), (17, 17)], [(15, 12), (19, 15), (13, 18)]),
        ([(16, 10), (19, 13), (21, 16)], [(17, 10), (20, 12), (16, 18)]),
        ([(18, 16), (20, 18)], [(17, 19), (21, 18)]),
    )[frame]
    p.dots(shade, 'woodLight')
    p.dots(bright, 'torch')
    return p.image


def hoist(frame):
    p = Pixel()
    x, y = 11, 1
    if frame == 0:
        p.line([(x, y), (x, y + 4), (x + 1, y + 5), (x + 2, y + 4)], 'deep')
        p.dots([(x, y + 2), (x + 1, y + 4)], 'woodGold')
        return p.image

    top = (15, 12, 8, 5)[frame - 1]
    p.line([(x, y), (x, top - 2)], 'bark')
    p.line([(x + 1, y), (x + 1, top - 2)], 'woodGold')
    p.line([(x - 3, top + 1), (x, top - 3), (x + 3, top + 1)], 'bark')
    p.dots([(x, top - 3), (x - 1, top - 2), (x + 2, top - 1)], 'ivory')
    p.poly([(x - 4, top + 2), (x - 2, top), (x + 4, top), (x + 4, top + 5),
            (x + 2, top + 7), (x - 4, top + 7)], 'wood', 'deep')
    p.poly([(x - 3, top + 2), (x - 2, top + 1), (x + 3, top + 1),
            (x + 1, top + 2)], 'woodGold')
    p.line([(x - 3, top + 4), (x + 1, top + 4)], 'woodDark')
    p.line([(x + 2, top + 3), (x + 2, top + 6), (x + 3, top + 5)], 'bark')
    p.line([(x - 3, top + 6), (x + 1, top + 3)], 'woodGold')
    p.dots([(x - 3, top + 3), (x + 1, top + 6)], 'stoneLight')
    return p.image


def tower_draw(frame):
    p = Pixel()
    x, y = 10, 11
    if frame == 0:
        p.dots([(x, 8)], 'water')
    elif frame == 1:
        p.line([(x, 6), (x, 9)], 'water')
        p.dots([(x, 6), (x + 1, 9), (x - 1, 10)], 'cyan')
    elif frame == 2:
        p.line([(x, 6), (x, 11)], 'water')
        p.dots([(x, 7), (x + 1, 9), (x - 2, 10)], 'cyan')
    else:
        p.dots([(x, 9), (x + 1, 10)], 'water')

    p.poly([(x + 2, y + 1), (x + 5, y + 1), (x + 5, y + 3),
            (x + 3, y + 4), (x + 2, y + 3)], 'woodGold', 'deep')
    p.dots([(x + 4, y + 2)], 'white')
    p.poly([(x - 3, y), (x + 3, y), (x + 2, y + 4),
            (x + 1, y + 5), (x - 1, y + 5), (x - 2, y + 4)], 'woodLight', 'deep')
    p.line([(x - 2, y + 1), (x + 2, y + 1)], 'wheatDark' if frame == 0 else 'cyan')
    p.line([(x - 1, y + 2), (x - 1, y + 3)], 'wall')
    p.dots([(x + 1, y + 3)], 'woodDark')
    return p.image


# Window and door rectangles, core attachment point, and its frame-local origin.
HOUSE_FEATURES = {
    'copper': ((25, 27, 6, 6), (13, 27, 8, 12), (27, 30), (16, 5)),
    'moss': ((10, 30, 6, 5), (23, 29, 8, 10), (12, 32), (5, 5)),
}


def occupied_house(variant, frame):
    p = Pixel()
    window, door, mount, origin = HOUSE_FEATURES[variant]
    dx, dy = (origin[axis] - mount[axis] for axis in range(2))
    x, y, w, h = door
    x += dx
    y += dy
    p.box(x + 1, y + 5, x + w - 3, y + h - 1, 'woodDark')
    p.line([(x + 1, y + 5), (x + 1, y + h - 2)], 'woodLight')
    p.line([(x + 2, y + 5), (x + 2, y + h - 1)], 'wood')
    p.line([(x + 4, y + 5), (x + 4, y + h - 1)], 'wood')
    p.line([(x + 5, y + h - 4), (x + 5, y + h - 3)], 'bark')
    p.dots([(x + 5, y + h - 3)], 'woodGold')

    x, y, w, h = window
    x += dx
    y += dy
    p.box(x + 1, y + 1, x + w - 2, y + h - 2, 'wheatLight')
    p.line([(x + 1, y + 1), (x + w - 2, y + 1)], 'torch')
    p.line([(x + 3, y + 1), (x + 3, y + h - 2)], 'woodDark')
    p.dots([(x + 1, y + 1)], 'white' if frame == 1 else 'torch')
    p.dots([(x + 4, y + 1)], 'torch' if frame in (0, 3) else 'ivory')
    if h == 6:
        p.line([(x + 1, y + 3), (x + 4, y + 3)], 'woodDark')
        p.line([(x + 1, y + 4), (x + 2, y + 4)], 'blush')
    p.dots([(x + 4, y + h - 2)], 'brickLight' if frame == 3 else 'blush')
    return p.image


def survey(frame):
    p = Pixel()
    p.line([(5, 18), (8, 18)], 'earthLight')
    p.line([(17, 16), (20, 16)], 'earthLight')
    p.dots([(4, 19), (9, 19), (16, 17), (20, 17)], 'earth')
    if frame == 0:
        p.line([(6, 16), (6, 18)], 'chalk')
        p.line([(18, 14), (18, 16)], 'chalk')
        return p.image

    p.line([(7, 11), (7, 18)], 'bark', 2)
    p.line([(7, 12), (7, 17)], 'woodGold')
    p.poly([(7, 11), (4, 10), (3, 11), (6, 13), (7, 13)], 'roseDark')
    p.line([(4, 11), (6, 12)], 'blush')
    if frame > 1:
        top = 8 if frame == 2 else 10
        p.line([(18, top), (18, 16)], 'bark', 2)
        p.line([(18, top + 1), (18, 14)], 'woodGold')
        p.poly([(18, top), (22, top - 1), (22, top + 1), (18, top + 2)], 'roseDark')
        p.line([(19, top), (21, top)], 'blush')
    if frame == 3:
        p.line([(8, 14), (13, 15), (18, 12)], 'bark')
        p.line([(8, 13), (13, 14), (18, 11)], 'ivory')
    return p.image


def clip(frames, duration_ms, still, *, loop=False):
    return {
        'frames': frames,
        'durationMs': duration_ms,
        'reducedMotionFrame': still,
        'loop': loop,
    }


def building(variant, attachment, job_target):
    return {
        'buildingVariant': variant,
        'buildingStage': 'complete',
        'attachment': attachment,
        'workerTarget': job_target,
    }


def prop_atlas():
    work = [
        {
            'id': 'lodge-saw', 'origin': (12, 16),
            'placement': building('lodge', 'cuttingBlock', 'cut'),
            'frames': [cutting(i) for i in range(4)],
            'clips': {'cutting': clip([0, 1, 2, 3], [140, 100, 100, 140], 1, loop=True)},
            'binding': {
                'state': 'active lodge work at the saved worker target',
                'clock': 'elapsed visual time in the cutting leg',
                'identity': ['loadId', 'workerId', 'siteId'],
                'cargo': 'the actual source glyph remains its owner’s cargo until cutting settles',
            },
        },
        {
            'id': 'storehouse-hoist', 'origin': (11, 0),
            'placement': building('storehouse', 'hoistPulley', 'load'),
            'frames': [hoist(i) for i in range(5)],
            'clips': {
                'parked': clip([0], [0], 0),
                'loading': clip([1, 2, 3, 4], [160, 170, 170, 230], 2),
                'unloading': clip([4, 3, 2, 1], [160, 170, 170, 230], 2),
            },
            'binding': {
                'state': 'parked until the storehouse owns a load at the hoist',
                'clock': 'elapsed visual time in the saved loading or unloading leg',
                'identity': ['loadId', 'siteId'],
                'cargo': 'the suspended crate represents the same load during pulley ownership',
            },
        },
        {
            'id': 'tower-draw', 'origin': (10, 5),
            'placement': building('water-tower', 'tapOutlet', 'drink'),
            'frames': [tower_draw(i) for i in range(4)],
            'clips': {'pouring': clip([0, 1, 2, 3], [110, 180, 180, 120], 2)},
            'binding': {
                'state': 'the reserved cup is beneath the tap, before pickup',
                'clock': 'elapsed visual time in the saved pour leg',
                'identity': ['cupId', 'workerId', 'siteId'],
                'cargo': 'use the painted cup until the same cup transfers to the carrier',
            },
        },
    ]
    for variant, (_, _, _, origin) in HOUSE_FEATURES.items():
        work.append({
            'id': f'house-{variant}-sleep', 'origin': origin,
            'placement': building(f'house-{variant}', 'sleepWindow', 'sleep'),
            'frames': [occupied_house(variant, i) for i in range(4)],
            'clips': {'occupied': clip([0, 1, 2, 3], [620, 510, 720, 580], 1, loop=True)},
            'binding': {
                'state': 'a saved sleep reservation has an occupant indoors',
                'clock': 'elapsed visual time since the occupant entered',
                'identity': ['residentId', 'siteId'],
            },
        })
    work.append({
        'id': 'survey-pegs', 'origin': (12, 18),
        'placement': {'siteAttachment': 'groundOrigin', 'workerTarget': 'survey'},
        'frames': [survey(i) for i in range(4)],
        'clips': {
            'surveying': clip([0, 1, 2, 3], [700, 700, 700, 900], 3),
            'marked': clip([3], [0], 3),
        },
        'binding': {
            'state': 'the saved tower site is being surveyed or awaits construction',
            'clock': 'elapsed visual time in the saved survey leg',
            'identity': ['siteId'],
        },
    })

    width = FRAME_WIDTH * max(len(prop['frames']) for prop in work)
    height = FRAME_HEIGHT * len(work)
    atlas = Image.new('RGBA', (width, height))
    for row, prop in enumerate(work):
        rects = []
        for index, frame in enumerate(prop['frames']):
            bounds = frame.getbbox()
            assert bounds is not None and bounds[2] <= FRAME_WIDTH and bounds[3] <= FRAME_HEIGHT
            x, y = index * FRAME_WIDTH, row * FRAME_HEIGHT
            atlas.paste(frame.crop((0, 0, FRAME_WIDTH, FRAME_HEIGHT)), (x, y))
            rects.append([x, y, FRAME_WIDTH, FRAME_HEIGHT])
        prop['frames'] = rects
    manifest = {
        'schemaVersion': 1,
        'image': 'work.png',
        'cell': [FRAME_WIDTH, FRAME_HEIGHT],
        'size': [width, height],
        'source': {
            'credit': 'Sodukromental project original pixel art',
            'license': 'Project asset supplied for use in Sodukromental',
            'path': 'tools/art/draw_work_props.py',
            'palette': 'buildings.json#palette',
        },
        'coreManifest': 'buildings.json',
        'nativeScale': 1,
        'sampling': 'nearest',
        'coordinates': {
            'frames': 'Atlas rectangles [x, y, width, height] in native pixels from the top left',
            'origin': 'Frame-local pixel point placed at the matching visual attachment',
            'attachment': 'Named pixel point in the completed core building attachments',
            'siteAttachment': 'Named world coordinate in the saved survey site',
            'workerTarget': 'Named standing point, from the building jobs or the saved site approach',
        },
        'playback': 'Indices are zero-based per sprite. Zero duration holds a still. Frames affect rendering only.',
        'sprites': {prop.pop('id'): prop for prop in work},
    }
    return atlas, manifest


if __name__ == '__main__':
    atlas, manifest = prop_atlas()
    OUTPUT.mkdir(parents=True, exist_ok=True)
    atlas.save(OUTPUT / 'work.png', optimize=True)
    (OUTPUT / 'work.json').write_text(json.dumps(manifest, indent=2) + '\n', encoding='utf-8')
