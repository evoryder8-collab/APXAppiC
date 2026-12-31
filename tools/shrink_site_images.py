"""Makes the exercise pictures of the finished website as small as they are shown, and refuses a website its host has no room for.
The originals in public/ stay as they are. deploy.yml runs it after the build: shrink_site_images.py dist"""

import sys
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

from PIL import Image

EDGE = 1080  # shown at most 240 points high, on screens with three pixels a point
LIMIT = 1_000_000_000  # docs.github.com/pages: a published site may be no larger than 1 GB


def shrink(path):
    with Image.open(path) as image:
        if max(image.size) > EDGE:
            image.thumbnail((EDGE, EDGE), Image.Resampling.LANCZOS, reducing_gap=None)
            image.save(path, optimize=True)


def size(site):
    return sum(path.stat().st_size for path in site.rglob('*') if path.is_file())


if __name__ == '__main__':
    site = Path(sys.argv[1])
    pictures, before = sorted((site / 'exercise-assets').glob('*.png')), size(site)
    if not pictures:
        sys.exit('No exercise pictures in ' + str(site))
    with ProcessPoolExecutor() as pool:
        list(pool.map(shrink, pictures, chunksize=8))
    after = size(site)
    print(f'{len(pictures)} pictures, website {before / 1e6:.0f} MB, now {after / 1e6:.0f} MB')
    if after > LIMIT:
        sys.exit('The website is larger than the 1 GB its host allows')
