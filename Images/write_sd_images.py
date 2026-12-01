#!/usr/bin/env python3
"""Convert 10 images to raw 640x480 RGB444 and write them to an SD card at 1200-sector offsets.
   python3 write_sd_images.py img1 ... img10 [--device /dev/sdX | --out sd.img]
   Without --device it only writes sd.img (safe). With --device it overwrites those sectors of the card:
   DOUBLE-CHECK the device; the wrong one destroys that disk. Needs Pillow."""
import sys, struct
from PIL import Image
args = sys.argv[1:]
dev = out = None
if '--device' in args: i = args.index('--device'); dev = args[i+1]; del args[i:i+2]
if '--out' in args: i = args.index('--out'); out = args[i+1]; del args[i:i+2]
if not 1 <= len(args) <= 10: sys.exit("give 1..10 image files")
data = bytearray(1200*512*10)
for n, f in enumerate(args):
    im = Image.open(f).convert('RGB').resize((640, 480), Image.LANCZOS)
    buf = bytearray()
    for r, g, b in im.getdata():
        buf += struct.pack('>H', ((r >> 4) << 8) | ((g >> 4) << 4) | (b >> 4))   # 0000RRRR GGGGBBBB
    buf += bytes(1200*512 - len(buf))
    data[n*1200*512:(n+1)*1200*512] = buf
if dev:
    if input(f"Overwrite first {len(data)//512} sectors of {dev}? type YES: ") != "YES": sys.exit("aborted")
    with open(dev, 'r+b') as d: d.write(data)
else:
    open(out or 'sd.img', 'wb').write(data); print("wrote", out or 'sd.img', "- write it to the card with dd/Win32DiskImager")
