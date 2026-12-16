"""Pack the full-body MemoCard companions on the same baseline as the pen mascot."""
from pathlib import Path

import numpy as np
from PIL import Image
from scipy import ndimage

source = Path(__file__).resolve().parent
runtime = source.parents[2] / "apps/ui/mascot-fixtures"
tile, baseline = 360, 334
# Horizontal anchor and scaled source cell sizes for directions and reactions.
layouts = {
    "motuan": (165, 347, 347),
    "kaka": (129, 347, 339),
    "manman": (192, 347, 347),
    "fox": (173, 315, 309),
    "owl": (180, 330, 330),
    "lamp": (180, 345, 345),
    "typewriter": (185, 323, 297),
    "camera": (178, 326, 323),
    "qingye": (180, 313, 308),
    "xiaoman": (180, 313, 308),
    "atuo": (180, 313, 307),
    "xiaojing": (180, 303, 312),
    "jianwei-breeze": (180, 316, 314),
    "yubai": (180, 309, 309),
    "zhixing": (168, 315, 314),
}


def pack_frame(frame, name, kind):
    labels, _ = ndimage.label(np.asarray(frame.getchannel("A")) > 100)
    # Exclude floating symbols from alignment, but keep them in the sprite.
    body = labels == np.bincount(labels.ravel())[1:].argmax() + 1
    y, x = np.where(body)
    floor = int(y.max())
    contact = x[y > floor - 13]
    if name == "kaka":
        # Anchor the planted foot. The other foot rises as the lens turns.
        contact = contact[contact < frame.width / 2]
    center = (int(contact.min()) + int(contact.max()) + 1) / 2
    anchor, direction_size, reaction_size = layouts[name]
    size = direction_size if kind == "directions" else reaction_size
    if kind == "moments":
        size = 311  # Match the 300px figure with the slightly taller action poses.
    if kind == "sketch":
        size = 308
    if kind in ("emotions", "beats"):
        size = 307
    if kind == "camera":
        size = 320  # Match Yubai's 299px standing height on the taller strip.
    scale = size / frame.height
    sprite = frame.resize((round(frame.width * scale), size), Image.Resampling.LANCZOS)
    sprite.putalpha(sprite.getchannel("A").point(lambda alpha: 0 if alpha < 8 else alpha))
    sole = round((floor + 1) * scale)
    if kind in ("emotions", "beats"):
        # Register the actual resampled soles, including subpixel coverage at the shoe edge.
        sole = sprite.getchannel("A").point(lambda a: 255 if a > 100 else 0).getbbox()[3]
    origin = (round(anchor - center * scale), baseline - sole)
    canvas = Image.new("RGBA", (tile, tile))
    canvas.alpha_composite(sprite, origin)
    return canvas


for character in layouts:
    sheets = ("directions", "reactions")
    if character == "zhixing":
        sheets += ("moments", "sketch", "emotions", "beats")
    for kind in sheets:
        sheet = Image.open(source / f"memocard-{character}/{kind}.png").convert("RGBA")
        cell = sheet.width // 3
        atlas = Image.new("RGBA", (tile * 3, tile * 3))
        for index in range(9):
            column, row = index % 3, index // 3
            left, top = column * cell, row * cell
            frame = sheet.crop((left, top, left + cell, top + cell))
            frame_kind = kind
            if character in ("yubai", "zhixing") and kind == "directions" and index == 4:
                # Match the blink sequence at rest, including the scale of the prop.
                blink = Image.open(source / f"memocard-{character}/reactions.png").convert("RGBA")
                frame = blink.crop((2 * cell, cell, 3 * cell, 2 * cell))
                frame_kind = "reactions"
            atlas.paste(pack_frame(frame, character, frame_kind), (column * tile, row * tile))
        if character == "yubai" and kind == "reactions":
            # Chest, chin, viewfinder. Reserve the middle row for blinking.
            strip = Image.open(source / "memocard-yubai/camera.png").convert("RGBA")
            width = strip.width // 4
            poses = {0: 1, 6: 2, 1: 3}
            for index, pose in poses.items():
                frame = strip.crop((pose * width, 0, (pose + 1) * width, strip.height))
                atlas.paste(pack_frame(frame, character, "camera"), (index % 3 * tile, index // 3 * tile))
        atlas.save(runtime / f"memocard-{character}-{kind}.webp", quality=92, method=6)
