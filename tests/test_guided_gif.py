"""Run python3 tests/test_guided_gif.py to verify GIF timing against the workout player."""
import importlib.util
import json
import subprocess
import tempfile
import unittest
from pathlib import Path

from PIL import Image, ImageSequence

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('gallery', ROOT / 'tools/build_motion_gallery.py')
gallery = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gallery)


class GuidedGifTests(unittest.TestCase):
    def test_exported_pixels_follow_player_at_every_tick(self):
        # The sample covers different first phases, every type of hold, the
        # return/reset, a ballistic illustration and a chronological interval.
        overrides = {'push_up': [2, 1.3, 1], 'hammer_curl': [2.3, .75, 1.1],
                     'kettlebell_deck_squat': [2, 1.75, 1]}
        ids = [*overrides, 'barbell_romanian_deadlift', 'hurdle_hop', 'burpee', 'alternating_dumbbell_bench_press',
               'kettlebell_alternating_floor_press', 'dumbbell_zottman_curl']
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            custom = base / 'custom.json'
            custom.write_text(json.dumps(overrides))
            entries = json.loads(subprocess.check_output(
                ['node', 'tools/gallery-timing.mjs', str(custom)], cwd=ROOT))
            entries = [e for e in entries if e['id'] in ids]
            self.assertEqual(set(e['id'] for e in entries), set(ids))

            # Ask the player separately for two successive cycles, so an
            # incorrect last-frame delay or a missing reset cannot pass.
            reference = """
              import { guidedFrame } from './src/lib/guidedMotion.ts'
              import { repDuration } from './src/lib/playerTimeline.ts'
              import { readFileSync } from 'node:fs'
              const entries = JSON.parse(readFileSync(0, 'utf8'))
              const results = Object.fromEntries(entries.map(e => {
                const { down = 0, pause = 0, up = 0 } = e.tempo ?? {}
                const exercise = { rep_unit: e.kind === 'interval' ? 'seconds' : 'reps',
                    tempo_down_s: down, tempo_up_s: up, tempo_pause_s: pause }
                const block = { exercise, repDuration: repDuration(exercise), targetReps: null }
                return [e.id, Array.from({ length: e.ticks * 2 }, (_, i) =>
                    guidedFrame(e.id, block, (i + 0.5) / 100))]
              }))
              console.log(JSON.stringify(results))
            """
            runtime = json.loads(subprocess.check_output(['node', '--input-type=module', '-e', reference],
                                                         cwd=ROOT, input=json.dumps(entries).encode()))
            # Encode the index in an opaque pixel. Decode the actual GIF,
            # independent of Pillow's frame palettes, change boxes or disposal.
            sheet = Image.new('RGBA', (40, 20), (0, 0, 0, 0))
            for i in range(8):
                x, y = (i % 4) * 10, (i // 4) * 10
                sheet.paste((32 * i, 45, 186, 255), (x + 2, y + 2, x + 8, y + 8))
            sheet_path = base / 'sheet.png'
            sheet.save(sheet_path)
            for entry in entries:
                with self.subTest(id=entry['id']):
                    gif_path = base / 'sample.gif'
                    gallery.encode(gif_path, sheet_path, entry['spans'])
                    ticks = []
                    with Image.open(gif_path) as gif:
                        self.assertEqual(gif.info['loop'], 0)
                        for frame in ImageSequence.Iterator(gif):
                            index = frame.convert('RGB').getpixel((5, 5))[0] // 32
                            ticks.extend([index] * (frame.info['duration'] // 10))
                    self.assertEqual(ticks * 2, runtime[entry['id']])
                    self.assertEqual(ticks[0], 0)
                    self.assertEqual(set(ticks), set(range(8)))
                    if entry['id'] in ('alternating_dumbbell_bench_press', 'kettlebell_alternating_floor_press'):
                        self.assertEqual(set(ticks[:len(ticks) // 2]), set(range(4)))
                        self.assertEqual(set(ticks[len(ticks) // 2:]), set(range(4, 8)))
                    if entry['id'] == 'push_up':
                        self.assertEqual(len(ticks), 470)
                        self.assertEqual(set(ticks[200:330]), {7})
                        self.assertEqual(set(ticks[430:470]), {0})
                    if entry['id'] == 'hammer_curl':
                        self.assertEqual(set(ticks[55:130]), {4})
                    if entry['id'] == 'kettlebell_deck_squat':
                        self.assertEqual(set(ticks[300:475]), {0})


if __name__ == '__main__':
    unittest.main()
