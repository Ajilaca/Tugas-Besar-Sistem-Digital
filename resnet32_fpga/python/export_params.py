#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
export_params.py - ubah parameter model (float) menjadi file inisialisasi ROM.

Masukan (--npz, dibuat oleh train_resnet32.py):
  conv{L}_w  (Cout, Cin, 3, 3)   L = 0..30   (L = 0 adalah Stage 1)
  conv{L}_b  (Cout,)
  bn{L}_gamma, bn{L}_beta (Cout,) L = 1..30
  fc_w (10, 64), fc_b (10,)

Keluaran (default ke folder data/):
  weights.hex : 461.584 baris, bobot 8 bit Q1.6 (two's complement, 2 digit hex)
                urutan: layer 0..30 (k, c, ky, kx), lalu FC (j, c)
  params.hex  : 1.146 baris, 48 bit {bias, gamma, beta} Q7.8 (12 digit hex)
                urutan: layer 0..30 per kanal keluaran, lalu bias FC 0..9
  weights.mif, params.mif (opsional, --mif) untuk Quartus

--random SEED membuat parameter acak (inisialisasi He) HANYA untuk uji simulasi;
hasil klasifikasinya tidak bermakna.

Contoh:
  python export_params.py --npz resnet32_params.npz --mif
  python export_params.py --random 7
"""

import argparse
import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
from resnet32_layout import (ACT_FRAC, FC_P_BASE, FC_W_BASE, NUM_CLASSES, POOL_CH,  # noqa: E402
                             P_DEPTH, W_DEPTH, WGT_FRAC, layer_table)


def q(x, frac, bits):
    lo, hi = -(1 << (bits - 1)), (1 << (bits - 1)) - 1
    v = np.round(np.asarray(x, dtype=np.float64) * (1 << frac))
    clipped = int(np.sum((v < lo) | (v > hi)))
    return np.clip(v, lo, hi).astype(np.int64), clipped


def random_params(seed: int):
    rng = np.random.default_rng(seed)
    P = {}
    for L, c in enumerate(layer_table()):
        std = np.sqrt(2.0 / (9 * c["cin"]))
        P[f"conv{L}_w"] = rng.normal(0, std, (c["cout"], c["cin"], 3, 3))
        P[f"conv{L}_b"] = rng.normal(0, 0.05, c["cout"])
        if c["bn"]:
            P[f"bn{L}_gamma"] = rng.uniform(0.5, 1.5, c["cout"])
            P[f"bn{L}_beta"] = rng.normal(-0.3, 0.3, c["cout"])
    P["fc_w"] = rng.normal(0, 0.03, (NUM_CLASSES, POOL_CH))
    P["fc_b"] = rng.normal(0, 0.1, NUM_CLASSES)
    return P


def build(P):
    W = np.zeros(W_DEPTH, dtype=np.int64)
    PR = np.zeros((P_DEPTH, 3), dtype=np.int64)      # bias, gamma, beta
    clip = {"w": 0, "p": 0}
    for L, c in enumerate(layer_table()):
        w = np.asarray(P[f"conv{L}_w"])
        assert w.shape == (c["cout"], c["cin"], 3, 3), (L, w.shape)
        wq, n = q(w, WGT_FRAC, 8)
        clip["w"] += n
        W[c["w"]:c["w"] + wq.size] = wq.reshape(-1)
        bq, n1 = q(P[f"conv{L}_b"], ACT_FRAC, 16)
        if c["bn"]:
            gq, n2 = q(P[f"bn{L}_gamma"], ACT_FRAC, 16)
            eq, n3 = q(P[f"bn{L}_beta"], ACT_FRAC, 16)
        else:
            gq, n2 = np.zeros(c["cout"], np.int64), 0
            eq, n3 = np.zeros(c["cout"], np.int64), 0
        clip["p"] += n1 + n2 + n3
        PR[c["p"]:c["p"] + c["cout"]] = np.stack([bq, gq, eq], axis=1)
    fw, n = q(P["fc_w"], WGT_FRAC, 8)
    assert fw.shape == (NUM_CLASSES, POOL_CH)
    clip["w"] += n
    W[FC_W_BASE:] = fw.reshape(-1)
    fb, n = q(P["fc_b"], ACT_FRAC, 16)
    clip["p"] += n
    PR[FC_P_BASE:, 0] = fb
    return W, PR, clip


def word48(row):
    b, g, e = (int(v) & 0xFFFF for v in row)
    return (b << 32) | (g << 16) | e


def write_mif(path: Path, values, width: int):
    lines = [f"WIDTH={width};", f"DEPTH={len(values)};", "ADDRESS_RADIX=UNS;",
             "DATA_RADIX=HEX;", "CONTENT BEGIN"]
    digits = (width + 3) // 4
    lines += [f"  {i} : {v:0{digits}X};" for i, v in enumerate(values)]
    lines += ["END;", ""]
    path.write_text("\n".join(lines))


def main():
    here = Path(__file__).resolve().parent
    ap = argparse.ArgumentParser(description="Ekspor parameter ResNet-32 ke file hex ROM.")
    src = ap.add_mutually_exclusive_group(required=True)
    src.add_argument("--npz", type=Path, help="parameter float hasil train_resnet32.py")
    src.add_argument("--random", type=int, metavar="SEED", help="parameter acak (uji simulasi)")
    ap.add_argument("--outdir", type=Path, default=here.parent / "data")
    ap.add_argument("--mif", action="store_true", help="tulis juga .mif untuk Quartus")
    a = ap.parse_args()

    P = dict(np.load(a.npz)) if a.npz else random_params(a.random)
    W, PR, clip = build(P)
    a.outdir.mkdir(parents=True, exist_ok=True)

    wvals = [int(v) & 0xFF for v in W]
    pvals = [word48(r) for r in PR]
    (a.outdir / "weights.hex").write_text("".join(f"{v:02X}\n" for v in wvals))
    (a.outdir / "params.hex").write_text("".join(f"{v:012X}\n" for v in pvals))
    if a.mif:
        write_mif(a.outdir / "weights.mif", wvals, 8)
        write_mif(a.outdir / "params.mif", pvals, 48)

    src_name = str(a.npz) if a.npz else f"ACAK seed {a.random} (hanya uji simulasi)"
    print(f"Sumber   : {src_name}")
    print(f"Ditulis  : {a.outdir / 'weights.hex'} ({len(wvals)} baris), "
          f"{a.outdir / 'params.hex'} ({len(pvals)} baris)")
    print(f"Terpotong: {clip['w']} bobot, {clip['p']} parameter (di luar rentang fixed point)")


if __name__ == "__main__":
    main()
