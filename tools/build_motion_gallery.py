"""Render the offline FITR MAX exercise gallery and ZIP from the app's current sheets.

Run: python3 tools/build_motion_gallery.py
Requires Node (the project's TypeScript-capable version) and Pillow.
Optional --tempos FILE supplies exact exercise timings as {"push_up": [3, 1, 1]}
in lowering, pause, lifting order. The normal rep profile is the custom web
builder's hypertrophy profile. All image processing is local.
"""
import argparse
import hashlib
import json
import os
import shutil
import subprocess
import tempfile
import zipfile
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from html import escape
from pathlib import Path

from PIL import Image, ImageChops, ImageSequence

ROOT = Path(__file__).resolve().parents[1]
ART = ROOT / 'ios/APEXNative/APEX/Resources/GuidedArtwork'
OUT = ROOT / 'build/movement-gallery'
CACHE = ROOT / 'build/movement-gallery-cache'
ARCHIVE = ROOT / 'build/FITR-MAX-movement-gallery.zip'
TEMPLATE = ROOT / 'tools/gallery-template.html'
WHITE = (255, 255, 255)


def digest(path):
    with path.open('rb') as file:
        return hashlib.sha256(file.read()).hexdigest()


def palette_poses(sheet):
    width, height = sheet.size
    if width % 4 or height % 2:
        raise ValueError(f'Invalid sheet dimensions {sheet.size}')
    width, height = width // 4, height // 2
    poses = []
    for i in range(8):
        x, y = (i % 4) * width, (i // 4) * height
        pose = sheet.crop((x, y, x + width, y + height)).convert('RGBA')
        # Matte antialiased edge pixels on white. Preserve fully transparent
        # padding for messaging apps and keep 255 distinct from visible colors.
        matte = Image.new('RGB', pose.size, WHITE)
        matte.paste(pose, mask=pose.getchannel('A'))
        colors = matte.quantize(colors=255, method=Image.Quantize.MEDIANCUT)
        colors.putpalette((colors.getpalette() + [255] * 768)[:768])
        colors.paste(255, mask=pose.getchannel('A').point(lambda a: 255 if a < 8 else 0))
        colors.info['transparency'] = 255
        poses.append(colors)
    return poses


def on_white(frame):
    rgba = frame.convert('RGBA')
    canvas = Image.new('RGB', rgba.size, WHITE)
    canvas.paste(rgba, mask=rgba.getchannel('A'))
    return canvas


def verify_gif(path, poses, spans):
    # Compare the entire decoded canvas and its dwell time with the exact
    # quantized source pose. Consecutive visually identical tiles may coalesce.
    references = [on_white(p) for p in poses]
    with Image.open(path) as gif:
        if gif.info.get('loop') != 0:
            raise ValueError(f'{path}: GIF does not repeat')
        ref_index = 0
        remaining = spans[0][1]
        for frame in ImageSequence.Iterator(gif):
            actual = on_white(frame)
            ms = frame.info['duration']
            if ms <= 0 or ms % 10:
                raise ValueError(f'{path}: invalid frame time {ms}')
            ticks = ms // 10
            while ticks:
                if ref_index >= len(spans):
                    raise ValueError(f'{path}: extra GIF time')
                index = spans[ref_index][0]
                if ImageChops.difference(actual, references[index]).getbbox():
                    raise ValueError(f'{path}: decoded image differs from tile {index} at span {ref_index}')
                step = min(ticks, remaining)
                ticks -= step
                remaining -= step
                if remaining == 0:
                    ref_index += 1
                    remaining = spans[ref_index][1] if ref_index < len(spans) else 0
        if ref_index != len(spans):
            raise ValueError(f'{path}: truncated cycle')


def encode(path, sheet_path, spans):
    with Image.open(sheet_path) as sheet:
        poses = palette_poses(sheet)
    frames = [poses[index] for index, _ in spans]
    delays = [ticks * 10 for _, ticks in spans]
    with tempfile.TemporaryDirectory(dir=path.parent) as temp:
        working = Path(temp) / path.name
        frames[0].save(working, save_all=True, append_images=frames[1:],
                       duration=delays, loop=0, disposal=2, transparency=255,
                       background=255, optimize=False)
        verify_gif(working, poses, spans)
        working.replace(path)


def render_entry(entry, encoder):
    stem = entry['id']
    if entry['kind'] == 'hold':
        rel = f'holds/{stem}.webp'
        source = ART / f'{stem}.webp'
        if not source.is_file():
            raise ValueError(f'{stem}: expected standalone hold reference')
        if not (OUT / rel).exists() or digest(source) != digest(OUT / rel):
            shutil.copyfile(source, OUT / rel)
    else:
        rel = f'animations/{stem}.gif'
        source = ART / f'{stem}-motion.webp'
        target = OUT / rel
        source_sha = digest(source)
        fingerprint = [encoder, source_sha, entry['spans']]
        stamp = CACHE / f'{stem}.json'
        saved = json.loads(stamp.read_text()) if stamp.exists() else {}
        if saved.get('input') != fingerprint or not target.exists() or saved.get('sha256') != digest(target):
            encode(target, source, entry['spans'])
            stamp.write_text(json.dumps({'input': fingerprint, 'sha256': digest(target)}))
    return {**entry, 'file': rel, 'sha256': digest(OUT / rel)}


def caption(e):
    if e['kind'] == 'hold':
        return 'Hold reference'
    cycle = f"{e['ticks'] / 100:g} s"
    if e['kind'] in ('interval', 'demo'):
        return f'Demonstration · {cycle} per loop'
    t = e['tempo']
    phases = {'eccentric': f"{t['down']:g} s lowering", 'concentric': f"{t['up']:g} s lifting"}
    first = t['first']
    other = 'concentric' if first == 'eccentric' else 'eccentric'
    actions = [phases[first], phases[other]]
    if t['pause']:
        if t['holdAt'] == 'mid':
            actions[0] += f" with {t['pause']:g} s held halfway"
        else:
            cue = ' ' + t['cue'] if t.get('cue') else ''
            actions.insert(1 if first == t['holdAt'] else 2, f"{t['pause']:g} s hold{cue}")
    total = f'{cycle} for both arms' if e['repsInLoop'] == 2 else f'{cycle} total'
    return ' · '.join(actions + [total])


def gallery(entries):
    sections = []
    for name, kinds in [('Prescribed reps', {'rep', 'authored'}), ('Self-paced reps', {'demo'}),
                        ('Timed and distance movements', {'interval'}), ('Static holds', {'hold'})]:
        cards = []
        for e in sorted((e for e in entries if e['kind'] in kinds), key=lambda e: e['name'].casefold()):
            src, label = escape(e['file'], quote=True), escape(e['name'])
            cards.append(f'<a class="card" href="{src}"><img src="{src}" loading="lazy" alt="">'
                         f'<strong>{label}</strong><span>{escape(e["equipment"])}</span>'
                         f'<small>{escape(caption(e))}</small></a>')
        if cards:
            sections.append(f'<section><h2>{name} <span>({len(cards)})</span></h2><div class="grid">'
                            + '\n'.join(cards) + '</div></section>')
    html = TEMPLATE.read_text().replace('{{sections}}', '\n'.join(sections))
    (OUT / 'index.html').write_text(html)


def write_archive(entries):
    files = ['index.html', 'timing.json'] + [e['file'] for e in entries]
    with tempfile.TemporaryDirectory(dir=ARCHIVE.parent) as temp:
        working = Path(temp) / ARCHIVE.name
        with zipfile.ZipFile(working, 'w', compression=zipfile.ZIP_STORED) as z:
            for name in files:
                z.write(OUT / name, name)
        with zipfile.ZipFile(working) as z:
            if len(z.namelist()) != len(set(files)) or set(z.namelist()) != set(files):
                raise ValueError('Wrong ZIP contents')
            for name in files:
                with z.open(name) as f:
                    if hashlib.sha256(f.read()).hexdigest() != digest(OUT / name):
                        raise ValueError(f'{name}: archive differs from local gallery')
        working.replace(ARCHIVE)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--tempos', type=Path, help='JSON map of exercise IDs to [lowering, pause, lifting] seconds')
    parser.add_argument('--animations-only', action='store_true', help='Prepare and verify available GIFs without packaging')
    args = parser.parse_args()
    cmd = ['node', str(ROOT / 'tools/gallery-timing.mjs')]
    if args.tempos:
        cmd.append(str(args.tempos.resolve()))
    entries = json.loads(subprocess.check_output(cmd, cwd=ROOT))
    if len({e['id'] for e in entries}) != len(entries):
        raise ValueError('Duplicate exercise ID')
    animated = {e['id'] for e in entries if e['kind'] != 'hold'}
    available = {p.name.removesuffix('-motion.webp') for p in ART.glob('*-motion.webp')}
    if args.animations_only:
        entries = [e for e in entries if e['id'] in animated & available]
    elif available != animated:
        raise ValueError(f'Artwork and playback metadata disagree: {sorted(available ^ animated)}')
    for p in [OUT / 'animations', OUT / 'holds', CACHE]:
        p.mkdir(parents=True, exist_ok=True)
    encoder = digest(Path(__file__)) + '-' + Image.__version__
    with ThreadPoolExecutor(max_workers=min(6, os.cpu_count() or 1)) as pool:
        entries = list(pool.map(lambda e: render_entry(e, encoder), entries))
    if not args.animations_only:
        gallery(entries)
        (OUT / 'timing.json').write_text(json.dumps({
            'timebase': 'centiseconds', 'profile': 'Hypertrophy, with explicitly supplied overrides',
            'entries': entries}, indent=2) + '\n')
        write_archive(entries)
    print(dict(Counter(e['kind'] for e in entries)), flush=True)
    if not args.animations_only:
        print(OUT / 'index.html', ARCHIVE, sep='\n')


if __name__ == '__main__':
    main()
