#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
make_image_rom.py - buat rtl/image_rom_pkg.vhd berisi citra uji yang dipilih
dengan switch SW[3:0] di FPGA.

Sesuai diagram Stage 1, hanya kanal R yang dipakai: tiap citra 32x32 = 1.024 byte,
row-major (offset = y*32 + x). Citra ke-i dipilih saat SW[3:0] = i.

Sumber citra:
  --cifar-batch FILE  : satu citra per kelas dari batch CIFAR-10 versi Python
                        (urutan kelas 0..9, jadi SW = i seharusnya menampilkan idx = i
                        bila klasifikasi benar). --occurrence memilih citra ke-n tiap kelas.
  --files A B ...     : file gambar milik sendiri (crop tengah, resize 32x32), maks. 16
  --synthetic N       : N citra acak, HANYA untuk uji simulasi (bukan citra asli)

Keluaran:
  image_rom_pkg.vhd   : konstanta IMG_ROM (dikompilasi bersama RTL)
  images.hex          : byte yang sama, satu per baris (dibaca golden_model.py)

Contoh:
  python make_image_rom.py --cifar-batch cifar-10-batches-py/test_batch
  python make_image_rom.py --files kucing.jpg kapal.png
"""

import argparse
import pickle
import sys
from pathlib import Path

import numpy as np

CLASSES = ["airplane", "automobile", "bird", "cat", "deer",
           "dog", "frog", "horse", "ship", "truck"]
IMG_PIX = 32 * 32
MAX_IMAGES = 16


def load_file_r(path: Path) -> np.ndarray:
    from PIL import Image
    img = Image.open(path).convert("RGB")
    w, h = img.size
    side = min(w, h)
    left, top = (w - side) // 2, (h - side) // 2
    img = img.crop((left, top, left + side, top + side))
    resample = getattr(Image, "Resampling", Image).BICUBIC
    img = img.resize((32, 32), resample)
    return np.asarray(img, dtype=np.uint8)[:, :, 0].copy()      # kanal R


def from_cifar(batch: Path, occurrence: int):
    with open(batch, "rb") as f:
        d = pickle.load(f, encoding="bytes")
    data, labels = d[b"data"], list(d[b"labels"])
    imgs, names, labs = [], [], []
    for c in range(10):
        found = [i for i, l in enumerate(labels) if l == c]
        if len(found) <= occurrence:
            sys.exit(f"Kelas {c} hanya punya {len(found)} citra di batch")
        i = found[occurrence]
        r = np.asarray(data[i][:IMG_PIX], dtype=np.uint8).reshape(32, 32)  # 1024 byte pertama = R
        imgs.append(r)
        names.append(f"{CLASSES[c]} (kelas {c}, indeks batch {i})")
        labs.append(c)
    return imgs, names, labs


def write_vhdl(path: Path, imgs, names, labels, note: str) -> None:
    n = len(imgs)
    o = ["--------------------------------------------------------------------------------",
         "-- image_rom_pkg.vhd - DIBUAT OTOMATIS oleh python/make_image_rom.py (jangan diedit).",
         f"-- {note}",
         f"-- {n} citra x 1.024 byte (kanal R, row-major). Citra ke-i dipilih SW[3:0] = i.",
         "-- Urutan kompilasi: 2 (setelah resnet32_pkg.vhd).",
         "--------------------------------------------------------------------------------",
         "library ieee;",
         "use ieee.std_logic_1164.all;",
         "",
         "package image_rom_pkg is",
         f"  constant NUM_IMAGES : natural := {n};",
         "  type img_rom_t is array (natural range <>) of natural range 0 to 255;",
         "  type img_label_t is array (natural range <>) of integer;",
         "  -- label sebenarnya tiap citra (-1 bila tidak diketahui)",
         "  constant IMG_LABELS : img_label_t(0 to NUM_IMAGES - 1) := ("
         + ", ".join(f"{i} => {l}" for i, l in enumerate(labels)) + ");",
         "  constant IMG_ROM : img_rom_t(0 to NUM_IMAGES * 1024 - 1) := ("]
    flat = []
    for k, img in enumerate(imgs):
        flat.append((k, img.reshape(-1)))
    for k, vals in flat:
        o.append(f"    -- citra {k}: {names[k]}")
        for s in range(0, IMG_PIX, 24):
            chunk = vals[s:s + 24]
            last = (k == n - 1) and (s + 24 >= IMG_PIX)
            o.append("    " + ", ".join(f"{int(v):3d}" for v in chunk) + ("" if last else ","))
    o += ["  );", "end package image_rom_pkg;", ""]
    path.write_text("\n".join(o))


def main() -> None:
    here = Path(__file__).resolve().parent
    ap = argparse.ArgumentParser(description="Buat image_rom_pkg.vhd (kanal R) untuk input switch.")
    src = ap.add_mutually_exclusive_group(required=True)
    src.add_argument("--cifar-batch", type=Path)
    src.add_argument("--files", type=Path, nargs="+")
    src.add_argument("--synthetic", type=int, metavar="N", help="N citra acak untuk uji simulasi")
    ap.add_argument("--occurrence", type=int, default=0)
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--out", type=Path, default=here.parent / "rtl" / "image_rom_pkg.vhd")
    ap.add_argument("--hex", type=Path, default=here.parent / "data" / "images.hex")
    a = ap.parse_args()

    if a.cifar_batch:
        imgs, names, labels = from_cifar(a.cifar_batch, a.occurrence)
        note = f"Sumber: {a.cifar_batch}, kemunculan ke-{a.occurrence} tiap kelas"
    elif a.files:
        if len(a.files) > MAX_IMAGES:
            sys.exit(f"Maksimum {MAX_IMAGES} citra")
        imgs = [load_file_r(p) for p in a.files]
        names = [p.name for p in a.files]
        labels = [-1] * len(imgs)
        note = "Sumber: file gambar"
    else:
        if not 1 <= a.synthetic <= MAX_IMAGES:
            sys.exit(f"--synthetic harus 1..{MAX_IMAGES}")
        rng = np.random.default_rng(a.seed)
        imgs = []
        yy, xx = np.mgrid[0:32, 0:32]
        for k in range(a.synthetic):          # pola halus + derau, bukan citra asli
            fx, fy = rng.uniform(0.05, 0.4, 2)
            base = 128 + 90 * np.sin(fx * xx + k) * np.cos(fy * yy - k)
            imgs.append(np.clip(base + rng.normal(0, 20, (32, 32)), 0, 255).astype(np.uint8))
        names = [f"citra sintetis {k} (PLACEHOLDER uji simulasi)" for k in range(a.synthetic)]
        labels = [-1] * a.synthetic
        note = f"Sumber: SINTETIS (seed {a.seed}) - hanya untuk uji simulasi, ganti dengan citra asli"

    a.out.parent.mkdir(parents=True, exist_ok=True)
    a.hex.parent.mkdir(parents=True, exist_ok=True)
    write_vhdl(a.out, imgs, names, labels, note)
    a.hex.write_text("".join(f"{int(v):02X}\n" for img in imgs for v in img.reshape(-1)))
    print(f"Ditulis: {a.out} dan {a.hex} ({len(imgs)} citra)")
    for k, nm in enumerate(names):
        print(f"  SW = {k:2d} -> {nm}")


if __name__ == "__main__":
    main()
