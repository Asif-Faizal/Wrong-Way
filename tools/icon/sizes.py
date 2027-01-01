"""Cuts the drawn icon to every size the phones want. Needs Pillow."""
import re
import sys
from pathlib import Path

from PIL import Image

drawn, app = Path(sys.argv[1]), Path(__file__).resolve().parents[2] / "app"
full = Image.open(drawn / "full.png").convert("RGB")  # the App Store takes no transparency


def save(path, px):
    full.resize((px, px), Image.LANCZOS).save(path, optimize=True)


for f in (app / "ios/Runner/Assets.xcassets/AppIcon.appiconset").glob("*.png"):
    points, times = re.search(r"-([\d.]+)x[\d.]+@(\d)x", f.name).groups()
    save(f, round(float(points) * int(times)))
res = app / "android/app/src/main/res"
for name, px in dict(mdpi=48, hdpi=72, xhdpi=96, xxhdpi=144, xxxhdpi=192).items():
    save(res / f"mipmap-{name}/ic_launcher.png", px)
(res / "drawable-nodpi").mkdir(exist_ok=True)
Image.open(drawn / "fore.png").save(res / "drawable-nodpi/icon_front.png", optimize=True)
for f in (app / "web/icons").glob("*.png"):
    save(f, int(re.search(r"\d+", f.name)[0]))
save(app / "web/favicon.png", 32)
