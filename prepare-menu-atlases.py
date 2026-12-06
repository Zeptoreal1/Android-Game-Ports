#!/usr/bin/env python3
"""Losslessly split large Sparrow atlases into Android-safe pages."""
import copy
from pathlib import Path
import sys
import xml.etree.ElementTree as ET

from PIL import Image

LIMIT = 4096
PAD = 1
SHEETS = ['menuBooba/redmenu', 'freeplay/difficultyPanel', 'freeplay/portraits']

def split(xml, out, name):
    root = ET.parse(xml).getroot()
    with Image.open(xml.parent / root.attrib['imagePath']) as im:
        source = im.convert('RGBA')
    groups = {}
    used_names = set()
    for frame in root:
        assert frame.tag == 'SubTexture'
        a = frame.attrib
        x, y, w, h = rect = tuple(int(a[k]) for k in ('x', 'y', 'width', 'height'))
        assert 0 <= x < x+w <= source.width and 0 <= y < y+h <= source.height
        assert 0 < w+2*PAD <= LIMIT and 0 < h+2*PAD <= LIMIT
        assert a['name'] not in used_names
        used_names.add(a['name'])
        groups.setdefault(rect, []).append(frame)

    def pack(limit):
        pages = [[]]
        x = y = row = 0
        for rect in sorted(groups, key=lambda r: (-r[3], -r[2], r[1], r[0])):
            ox, oy, w, h = rect
            if x+w+2*PAD > limit:
                x = 0
                y += row
                row = 0
            if y+h+2*PAD > LIMIT:
                pages.append([])
                x = y = row = 0
            pages[-1].append((x+PAD, y+PAD, w, h, ox, oy, groups[rect]))
            x += w+2*PAD
            row = max(row, h+2*PAD)
        return pages

    def size(page):
        return (max(x+w+PAD for x,y,w,h,*_ in page),
                max(y+h+PAD for x,y,w,h,*_ in page))

    def area(pages):
        return sum(w*h for w,h in map(size,pages))

    pages = min(map(pack,(3072,3584,4096)), key=lambda p: (area(p),len(p)))
    order = [f.attrib['name'] for f in root]
    emitted = []
    out.mkdir(parents=True, exist_ok=True)
    for i, page in enumerate(pages):
        stem = f'{name}-{i}'
        dest = Image.new('RGBA', size(page))
        assert max(dest.size) <= LIMIT
        metadata = ET.Element('TextureAtlas', imagePath=stem+'.png',
                              width=str(dest.width), height=str(dest.height))
        samples = []
        for x,y,w,h,ox,oy,frames in page:
            pixels = source.crop((ox,oy,ox+w,oy+h))
            dest.paste(pixels,(x,y))
            for f in frames:
                new = copy.deepcopy(f)
                new.set('x',str(x)); new.set('y',str(y))
                metadata.append(new)
                emitted.append(new.attrib['name'])
                assert {k:v for k,v in new.attrib.items() if k not in ('x','y')} == {
                    k:v for k,v in f.attrib.items() if k not in ('x','y')}
            samples.append(((x,y,x+w,y+h), pixels))
        dest.save(out / (stem+'.png'))
        ET.ElementTree(metadata).write(out / (stem+'.xml'), encoding='utf-8')
        with Image.open(out / (stem+'.png')) as saved:
            for rect,pixels in samples:
                assert saved.crop(rect).tobytes() == pixels.tobytes()
        print(f'{stem}: {dest.width}x{dest.height}, {len(metadata)} frames verified')
    assert sorted(order) == sorted(emitted)
    (out / (name+'.txt')).write_text(f'{len(pages)} {len(order)}\n' + '\n'.join(order) + '\n')
    return len(order)

if __name__ == '__main__':
    assets = Path(sys.argv[1])
    for key in SHEETS:
        split(assets / (key+'.xml'), assets/'mobile-menu-atlases', key.rsplit('/',1)[-1])
