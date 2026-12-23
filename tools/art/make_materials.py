from pathlib import Path

import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parents[2]
SRC = ROOT / ".tools" / "src_assets"
OUT = ROOT / "game" / "textures"
OUT.mkdir(parents=True, exist_ok=True)

IMPORT = """[remap]

importer="texture"
type="CompressedTexture2D"

[params]

compress/mode=2
compress/high_quality=true
compress/normal_map={normal}
mipmaps/generate=true
roughness/mode=0
process/size_limit=0
detect_3d/compress_to=0
"""


def load(name, mode="RGB"):
    return Image.open(SRC / name).convert(mode)


def save(im, name, normal=False):
    for tag, size in (("std", 1024), ("hi", 2048)):
        path = OUT / f"{name}_{tag}.png"
        im.resize((size, size), Image.LANCZOS).save(path)
        path.with_suffix(".png.import").write_text(IMPORT.format(normal=1 if normal else 2))


def with_alpha(rgb, alpha):
    rgb = rgb.copy()
    rgb.putalpha(alpha.resize(rgb.size))
    return rgb


def neutral(im, low, high):
    a = np.asarray(im.convert("L")).astype(float)
    lo, hi = np.percentile(a, [1, 99])
    a = np.clip((a - lo) / (hi - lo), 0, 1) * (high - low) + low
    return Image.fromarray((a * 255).astype(np.uint8))


felt = neutral(load("velour_velvet_Diffuse.jpg"), 0.62, 1.0)
save(with_alpha(Image.merge("RGB", (felt,) * 3), load("velour_velvet_Rough.jpg", "L")), "felt")
save(load("velour_velvet_nor_gl.jpg"), "felt_normal", True)
wood = np.asarray(load("smoked_walnut_veneer_Diffuse.jpg")).astype(float) / 255
wood = np.clip((wood - wood.mean((0, 1))) * 1.55 + wood.mean((0, 1)), 0, 1) ** 1.7
wood = wood * np.array([0.80, 0.62, 0.50])
save(with_alpha(Image.fromarray((np.clip(wood, 0, 1) * 255).astype(np.uint8)), load("smoked_walnut_veneer_Rough.jpg", "L")), "walnut")
save(load("smoked_walnut_veneer_nor_gl.jpg"), "walnut_normal", True)
leather = neutral(load("leather_red_03_AO.jpg"), 0.7, 1.0)
save(with_alpha(Image.merge("RGB", (leather,) * 3), load("leather_red_03_Rough.jpg", "L")), "leather")
save(load("leather_red_03_nor_gl.jpg"), "leather_normal", True)
