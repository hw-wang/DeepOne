#!/usr/bin/env python3
"""Rasterises the DeepOne mark into the launcher icons and the iOS app icons.

Run from app/:

    python3 tool/make_launcher_icons.py

The mark is the ring and the centre dot of `assets/brand/glyph-*.svg` (the same
geometry `tool/make_brand_mark.py` writes into `brand_glyph.g.dart`). Android's
adaptive icons take the mark alone on a transparent foreground, over the
gradient background in `res/drawable/ic_launcher[_<name>]_background.xml`; the
legacy and iOS icons take the gradient and the mark together.

Written:

    android/app/src/main/res/mipmap-<density>/ic_launcher[_<name>][_round][_foreground].png
    ios/Runner/Assets.xcassets/AppIcon{,_<Name>}.appiconset/AppIcon{,_<Name>}-1024.png
    ios/Runner/Assets.xcassets/LaunchIcon{,_<Name>}.imageset/LaunchIcon{,_<Name>}.png

Python with Pillow and numpy, no other dependencies.
"""
import os
import sys

import numpy as np
from PIL import Image, ImageDraw

APP = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RES = os.path.join(APP, 'android', 'app', 'src', 'main', 'res')
XC = os.path.join(APP, 'ios', 'Runner', 'Assets.xcassets')

# The mark, in its own 200 grid (see assets/brand/glyph-*.svg).
GRID = 200.0
RING_R = 80.0
RING_W = 8.0
DOT_R = 24.0
INK_BOX = RING_R + RING_W / 2          # 84

# Where the mark sits in the launcher's 108 grid: centred, inside the 72 box.
TILE = 108.0
TILE_MARK = 72.0 * GRID / 200.0        # the mark's box on the tile: 72

# The four icon variants: the background gradient (as in
# res/drawable/ic_launcher[_<name>]_background.xml) and the mark's ink.
VARIANTS = {
    '':      ((0x9A, 0xB0, 0xE8), (0x40, 0x5A, 0xAD), (0xFF, 0xFF, 0xFF)),
    'night': ((0x2C, 0x3D, 0x6C), (0x0C, 0x12, 0x2D), (0xE0, 0xE0, 0xE0)),
    'frost': ((0xFC, 0xFD, 0xFF), (0xDD, 0xE5, 0xF8), (0x2C, 0x2C, 0x2C)),
    'ink':   ((0x29, 0x2B, 0x30), (0x0D, 0x0E, 0x11), (0xF5, 0xF7, 0xFB)),
}
IOS_NAMES = {'': '', 'night': 'Night', 'frost': 'Frost', 'ink': 'Ink'}
LAUNCH_NAMES = {'': 'Mist', 'night': 'Night', 'frost': 'Frost', 'ink': 'Ink'}

# The background gradient's direction, in the 108 grid.
GRAD_START = np.array([7.57, -5.87])
GRAD_END = np.array([100.43, 113.87])

SS = 4  # supersampling, for smooth edges at every size

DENSITIES = {'mdpi': 1, 'hdpi': 1.5, 'xhdpi': 2, 'xxhdpi': 3, 'xxxhdpi': 4}
FOREGROUND = 108        # dp
LEGACY = 48             # dp


def gradient(size, top, bottom):
    """A [size]² RGB image: [top]→[bottom] along GRAD_START→GRAD_END of the 108 grid."""
    p = (np.arange(size) + 0.5) * (TILE / size)
    xs, ys = np.meshgrid(p, p)
    d = GRAD_END - GRAD_START
    t = np.clip(((xs - GRAD_START[0]) * d[0] + (ys - GRAD_START[1]) * d[1]) / (d @ d), 0, 1)
    a = np.array(top, dtype=float)
    b = np.array(bottom, dtype=float)
    px = a + (b - a) * t[..., None]
    return Image.fromarray(px.round().astype(np.uint8), 'RGB').convert('RGBA')


def mark_layer(size, ink):
    """The mark alone, transparent elsewhere, drawn in the 108 grid at [size]²."""
    img = Image.new('RGBA', (size * SS, size * SS), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    k = size * SS / TILE
    c = TILE / 2 * k
    r = RING_R / GRID * TILE_MARK * k
    w = RING_W / GRID * TILE_MARK * k
    dot = DOT_R / GRID * TILE_MARK * k
    d.ellipse([c - r - w / 2, c - r - w / 2, c + r + w / 2, c + r + w / 2], outline=ink, width=round(w))
    d.ellipse([c - dot, c - dot, c + dot, c + dot], fill=ink)
    return img.resize((size, size), Image.LANCZOS)


def mask_layer(size, shape):
    """The icon's own shape at [size]²: `square`, `rounded` or `circle`, white on black."""
    img = Image.new('L', (size * SS, size * SS), 0)
    d = ImageDraw.Draw(img)
    s = size * SS
    if shape == 'circle':
        d.ellipse([0, 0, s - 1, s - 1], fill=255)
    elif shape == 'rounded':
        d.rounded_rectangle([0, 0, s - 1, s - 1], radius=round(s * 0.32), fill=255)
    else:
        d.rectangle([0, 0, s - 1, s - 1], fill=255)
    return img.resize((size, size), Image.LANCZOS)


def foreground(size_dp, ink):
    side = round(size_dp)
    img = mark_layer(side, ink)
    return img


def legacy(size_dp, top, bottom, ink, shape, art_ratio=5 / 6):
    """A legacy or iOS icon: the gradient art, the mark on it, cut to [shape].

    [art_ratio] is the share of the canvas the art takes on an Android legacy
    icon (which the launcher draws a little smaller than an adaptive one); iOS
    icons are full-bleed.
    """
    side = round(size_dp)
    art = round(side * art_ratio)
    img = gradient(art, top, bottom)
    img.alpha_composite(mark_layer(art, ink))
    img.putalpha(mask_layer(art, shape))
    if art == side:
        return img
    canvas = Image.new('RGBA', (side, side), (0, 0, 0, 0))
    canvas.alpha_composite(img, ((side - art) // 2, (side - art) // 2))
    return canvas


def save(img, path):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    img.save(path)


def circle_path(cx, cy, r):
    """A circle as a VectorDrawable path: two half-turns."""
    n = lambda v: f'{v:.4f}'.rstrip('0').rstrip('.')
    return (f'M{n(cx)},{n(cy - r)}'
            f'a{n(r)},{n(r)} 0 1,0 0,{n(2 * r)}'
            f'a{n(r)},{n(r)} 0 1,0 0,{n(-2 * r)}Z')


def vectors():
    """The two VectorDrawables: the themed layer and the status-bar icon."""
    n = lambda v: f'{v:.4f}'.rstrip('0').rstrip('.')

    mono = f'''<?xml version="1.0" encoding="utf-8"?>
<!-- Themed-icon (Android 13+) layer: silhouette of the launcher mark, same placement as
     mipmap/ic_launcher_foreground (the 72 box of the 108 grid). A ring and a centre dot. -->
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="108dp"
    android:height="108dp"
    android:viewportWidth="108"
    android:viewportHeight="108">
    <path
        android:fillColor="#00000000"
        android:strokeColor="#FFFFFFFF"
        android:strokeWidth="{n(RING_W / GRID * TILE_MARK)}"
        android:pathData="{circle_path(TILE / 2, TILE / 2, RING_R / GRID * TILE_MARK)}" />
    <path
        android:fillColor="#FFFFFFFF"
        android:pathData="{circle_path(TILE / 2, TILE / 2, DOT_R / GRID * TILE_MARK)}" />
</vector>
'''
    # 24dp slot, the mark filling the 22dp live area (radius 11).
    live = 11.0
    stat = f'''<?xml version="1.0" encoding="utf-8"?>
<!-- Status-bar icon for all DeepOne notifications: the launcher mark (the ring and the
     dot), filling the 22dp live area of the 24dp slot. Small icons are drawn from alpha
     only. -->
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="24dp"
    android:height="24dp"
    android:viewportWidth="24"
    android:viewportHeight="24">
    <path
        android:fillColor="#00000000"
        android:strokeColor="#FFFFFFFF"
        android:strokeWidth="{n(RING_W / (RING_R + RING_W / 2) * live)}"
        android:pathData="{circle_path(12, 12, RING_R / (RING_R + RING_W / 2) * live)}" />
    <path
        android:fillColor="#FFFFFFFF"
        android:pathData="{circle_path(12, 12, DOT_R / (RING_R + RING_W / 2) * live)}" />
</vector>
'''
    return [
        (os.path.join(RES, 'drawable', 'ic_launcher_monochrome.xml'), mono),
        (os.path.join(RES, 'drawable', 'ic_stat_dsh.xml'), stat),
    ]


def main():
    written = 0
    for density, scale in DENSITIES.items():
        folder = os.path.join(RES, f'mipmap-{density}')
        for name, (top, bottom, ink) in VARIANTS.items():
            suffix = f'_{name}' if name else ''
            fg = os.path.join(folder, f'ic_launcher{suffix}_foreground.png')
            save(foreground(FOREGROUND * scale, ink), fg)
            save(legacy(LEGACY * scale, top, bottom, ink, 'rounded'),
                 os.path.join(folder, f'ic_launcher{suffix}.png'))
            save(legacy(LEGACY * scale, top, bottom, ink, 'circle'),
                 os.path.join(folder, f'ic_launcher{suffix}_round.png'))
            written += 3

    for name, (top, bottom, ink) in VARIANTS.items():
        ios_name = f'AppIcon{IOS_NAMES[name]}'
        save(legacy(1024, top, bottom, ink, 'square', art_ratio=1).convert('RGB'),
             os.path.join(XC, f'{ios_name}.appiconset', f'{ios_name}-1024.png'))
        launch_name = f'LaunchIcon{LAUNCH_NAMES[name]}'
        save(legacy(512, top, bottom, ink, 'square', art_ratio=1),
             os.path.join(XC, f'{launch_name}.imageset', f'{launch_name}.png'))
        written += 2

    print(f'wrote {written} images')

    for path, text in vectors():
        with open(path, 'w', encoding='utf-8') as fh:
            fh.write(text)
        written += 1
    print(f'wrote {written} images and vectors')


if __name__ == '__main__':
    main()
