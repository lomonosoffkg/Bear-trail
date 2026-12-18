#!/usr/bin/env python3
"""Check the iOS launcher assets derived from the existing BearTrail Android mark.

No third-party image library or network access required. The original 192px
raster is recoloured, not redrawn; larger variants are interpolated.
"""
import argparse
import binascii
import hashlib
import json
import math
from pathlib import Path
import plistlib
import struct
import zlib

ROOT = Path(__file__).resolve().parents[1]
CATALOG = ROOT / 'ios/Runner/Assets.xcassets/AppIcon.appiconset'
SOURCE = ROOT / 'android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png'
SOURCE_BLOB = '0e6d6e6d1c8e97d7147fd4dde92507e0af59f096'
INK = (21, 26, 22)
ORANGE = (255, 104, 31)


def paeth(a, b, c):
    p = a + b - c
    da, db, dc = abs(p-a), abs(p-b), abs(p-c)
    return a if da <= db and da <= dc else b if db <= dc else c


def read_png(data):
    assert data[:8] == b'\x89PNG\r\n\x1a\n'
    offset, blocks, header = 8, [], None
    while offset < len(data):
        size = struct.unpack_from('>I', data, offset)[0]
        kind = data[offset+4:offset+8]
        payload = data[offset+8:offset+8+size]
        assert len(payload) == size
        crc = struct.unpack_from('>I', data, offset+8+size)[0]
        assert binascii.crc32(kind + payload) & 0xffffffff == crc
        offset += size + 12
        if kind == b'IHDR':
            assert header is None
            header = struct.unpack('>IIBBBBB', payload)
        elif kind == b'IDAT':
            blocks.append(payload)
        elif kind == b'IEND':
            assert offset == len(data)
            break
        elif kind == b'tRNS':
            raise AssertionError('Transparency chunk not allowed')
    assert header is not None and kind == b'IEND'
    w, h, depth, colour, compression, filtering, interlace = header
    assert (compression, filtering, interlace) == (0, 0, 0)
    assert (depth, colour) in ((16, 6), (8, 2))
    bpp = 8 if colour == 6 else 3
    stride = w * bpp
    raw = zlib.decompress(b''.join(blocks))
    assert len(raw) == h * (stride + 1)
    pixels = bytearray(h * stride)
    for y in range(h):
        offset = y * (stride + 1)
        method = raw[offset]
        assert method in range(5)
        for x in range(stride):
            i = y * stride + x
            a = pixels[i-bpp] if x >= bpp else 0
            b = pixels[i-stride] if y else 0
            c = pixels[i-stride-bpp] if y and x >= bpp else 0
            pred = (0, a, b, (a+b)//2, paeth(a,b,c))[method]
            pixels[i] = (raw[offset+1+x] + pred) & 255
    return w, h, depth, colour, pixels


def source_mask():
    data = SOURCE.read_bytes()
    blob = hashlib.sha1(f'blob {len(data)}\0'.encode() + data).hexdigest()
    assert blob == SOURCE_BLOB, 'Launcher mark source changed; review deliberately'
    w, h, depth, colour, pixels = read_png(data)
    assert (w, h, depth, colour) == (192, 192, 16, 6)
    mask = []
    for i in range(0, len(pixels), 8):
        assert pixels[i+6:i+8] == b'\xff\xff'
        red = (pixels[i]*256 + pixels[i+1])/257
        mask.append(max(0, min(1, (red-21)/205)))
    return mask


def render(mask, n):
    def sample(x, y):
        x, y = max(0, min(191, x)), max(0, min(191, y))
        X, Y = math.floor(x), math.floor(y)
        u, v = x-X, y-Y
        R, B = min(191, X+1), min(191, Y+1)
        return ((mask[Y*192+X]*(1-u) + mask[Y*192+R]*u)*(1-v)
                + (mask[B*192+X]*(1-u) + mask[B*192+R]*u)*v)
    pixels = bytearray()
    samples = max(1, math.ceil(192/n))
    for y in range(n):
        for x in range(n):
            value = 0
            for j in range(samples):
                for i in range(samples):
                    value += sample((x+(i+.5)/samples)*192/n-.5,
                                    (y+(j+.5)/samples)*192/n-.5)
            value /= samples*samples
            pixels.extend(math.floor(a+value*(b-a)+.5)
                          for a, b in zip(INK, ORANGE))
    return pixels


def make_png(n, pixels):
    def chunk(kind, payload):
        return (struct.pack('>I', len(payload)) + kind + payload
                + struct.pack('>I', binascii.crc32(kind+payload) & 0xffffffff))
    raw = b''.join(b'\0' + bytes(pixels[y*n*3:(y+1)*n*3]) for y in range(n))
    return (b'\x89PNG\r\n\x1a\n'
            + chunk(b'IHDR', struct.pack('>IIBBBBB', n,n,8,2,0,0,0))
            + chunk(b'IDAT', zlib.compress(raw,9)) + chunk(b'IEND', b''))


def check_source(write=False):
    images = json.loads((CATALOG/'Contents.json').read_text())['images']
    sizes = {}
    for entry in images:
        width, height = map(float, entry['size'].split('x'))
        scale = int(entry['scale'].removesuffix('x'))
        assert width == height and (width*scale).is_integer()
        n = int(width*scale)
        name = entry['filename']
        assert Path(name).name == name
        assert sizes.setdefault(name, n) == n
    assert len(sizes) == 15 and 1024 in sizes.values()
    assert set(sizes) == {p.name for p in CATALOG.glob('*.png')}
    mask = source_mask()
    rendered = {}
    for name, n in sizes.items():
        if n not in rendered:
            rendered[n] = render(mask, n)
        expected = rendered[n]
        path = CATALOG/name
        if write:
            path.write_bytes(make_png(n, expected))
        w, h, depth, colour, pixels = read_png(path.read_bytes())
        assert (w,h,depth,colour) == (n,n,8,2), name
        assert all(abs(a-b) <= 1 for a,b in zip(pixels, expected)), name
        colours = {tuple(pixels[i:i+3]) for i in range(0,len(pixels),3)}
        assert INK in colours and ORANGE in colours, name
    print('BT_IOS_ICON_SOURCE_PASS: 15 RGB assets; existing mark; #FF681F; 1024px included')


def check_app(app):
    info = plistlib.loads((app/'Info.plist').read_bytes())
    icon = info['CFBundleIcons']['CFBundlePrimaryIcon']
    assert icon.get('CFBundleIconName') == 'AppIcon', icon
    car = app/'Assets.car'
    assert car.is_file() and car.stat().st_size > 0
    files = icon.get('CFBundleIconFiles', [])
    assert files, icon
    matches = [p for p in app.glob('*.png')
               if any(p.stem == f or p.stem.startswith(f+'@') or
                      p.stem.startswith(f+'~') for f in files)]
    assert matches and all(p.stat().st_size > 0 for p in matches), files
    print('BT_IOS_ICON_BUNDLE_PASS: AppIcon, Assets.car, ' +
          ', '.join(p.name for p in sorted(matches)))


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--write', action='store_true')
    parser.add_argument('--app', type=Path)
    args = parser.parse_args()
    if args.app:
        assert not args.write
        check_app(args.app)
    else:
        check_source(args.write)
