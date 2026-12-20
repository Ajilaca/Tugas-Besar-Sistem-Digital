#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
golden_model.py - model referensi bit-exact dari hardware ResNet-32.

Membaca file yang sama dengan ROM di FPGA (weights.hex, params.hex, images.hex),
lalu menghitung inferensi dengan aritmetika bilangan bulat yang identik dengan
RTL (saturasi 16 bit, pergeseran floor, LUT exp, pembagian floor). Hasilnya
dipakai untuk:
  * mengetahui digit yang seharusnya tampil di 7-segment (idx dan val)
  * memeriksa simulasi RTL (file expected_<i>.txt dibaca testbench)

Contoh:
  python golden_model.py                      # semua citra di images.hex
  python golden_model.py --image 3 --verbose  # satu citra, dengan statistik per layer
"""

import argparse
import math
import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
from resnet32_layout import (FC_P_BASE, FC_W_BASE, NORM_SHIFT, NUM_CLASSES, POOL_CH,  # noqa: E402
                             PROB_W, RECIP_SHIFT, WGT_FRAC, ACT_FRAC, layer_table)

A_MIN, A_MAX = -(1 << 15), (1 << 15) - 1
EXP_LUT = np.array([math.floor(math.exp(-n / 32.0) * 65535.0 + 0.5) for n in range(256)],
                   dtype=np.int64)


def sat(v):
    return np.clip(v, A_MIN, A_MAX)


def s16(v):
    v &= 0xFFFF
    return v - 0x10000 if v & 0x8000 else v


def load_rom(datadir: Path):
    w = np.array([int(l, 16) for l in (datadir / "weights.hex").read_text().split()], dtype=np.int64)
    w = np.where(w >= 128, w - 256, w)
    pw = [int(l, 16) for l in (datadir / "params.hex").read_text().split()]
    pr = np.array([[s16(v >> 32), s16(v >> 16), s16(v)] for v in pw], dtype=np.int64)
    return w, pr


def load_images(datadir: Path):
    b = np.array([int(l, 16) for l in (datadir / "images.hex").read_text().split()], dtype=np.int64)
    assert b.size % 1024 == 0
    return b.reshape(-1, 32, 32)


def conv(x, W, bias, stride):
    """x (C,D,D), W (K,C,3,3) -> sat(((sum x*w) >> 6) + bias), padding nol."""
    C, D, _ = x.shape
    od = D // stride
    xp = np.pad(x, ((0, 0), (1, 1), (1, 1)))
    acc = np.zeros((W.shape[0], od, od), dtype=np.int64)
    for ky in range(3):
        for kx in range(3):
            patch = xp[:, ky:ky + stride * od:stride, kx:kx + stride * od:stride]
            acc += np.einsum("kc,cyx->kyx", W[:, :, ky, kx], patch)
    return sat((acc >> WGT_FRAC) + bias[:, None, None])


def bn(x, gamma, beta):
    """Normalisasi min-max per kanal, identik dengan bn_unit.vhd."""
    y = np.empty_like(x)
    for k in range(x.shape[0]):
        ch = x[k]
        mn, mx = int(ch.min()), int(ch.max())
        rng = mx - mn
        recip = (1 << RECIP_SHIFT) // rng if rng > 0 else 0
        n = ((ch - mn) * recip) >> NORM_SHIFT
        y[k] = sat(((int(gamma[k]) * n) >> ACT_FRAC) + int(beta[k]))
    return y


def infer(img, w, pr, verbose=False):
    T = layer_table()
    log = []
    x = img[None, :, :].astype(np.int64)            # 1 x 32 x 32 (kanal R, raw = byte)
    X = None
    for L, c in enumerate(T):
        W = w[c["w"]:c["w"] + 9 * c["cin"] * c["cout"]].reshape(c["cout"], c["cin"], 3, 3)
        P = pr[c["p"]:c["p"] + c["cout"]]
        src = x if c["kind"] in ("stem", "conv2") else X
        y = conv(src, W, P[:, 0], 2 if c["s2"] else 1)
        if c["bn"]:
            y = bn(y, P[:, 1], P[:, 2])
        if c["kind"] == "stem":
            X = y
        elif c["kind"] == "conv1":
            x = np.maximum(y, 0)                    # ReLU
        else:                                       # ADD dengan shortcut
            sc = X
            if c["sc_down"]:
                sc = X[:, ::2, ::2]
                sc = np.concatenate([sc, np.zeros((c["cout"] - c["sc_ch"],) + sc.shape[1:], np.int64)])
            X = sat(y + sc)
            if c["relu_add"]:
                X = np.maximum(X, 0)
        if verbose:
            cur = X if c["kind"] != "conv1" else x
            log.append(f"  L{L:2d} {c['kind']:5s} {tuple(cur.shape)} min {cur.min():6d} "
                       f"max {cur.max():6d} jenuh {int(np.sum(np.abs(cur) >= A_MAX))}")
    g = X.reshape(POOL_CH, -1).max(axis=1)          # global max pooling
    fw = w[FC_W_BASE:FC_W_BASE + NUM_CLASSES * POOL_CH].reshape(NUM_CLASSES, POOL_CH)
    z = sat(((fw @ g) >> WGT_FRAC) + pr[FC_P_BASE:FC_P_BASE + NUM_CLASSES, 0])
    d = int(z.max()) - z                            # softmax
    e = EXP_LUT[np.minimum(255, d >> 3)]
    s = int(e.sum())
    p = np.minimum((e << 16) // s, (1 << PROB_W) - 1)
    idx = int(np.argmax(p))                         # comp max, seri -> indeks terkecil
    val = min(9, (int(p[idx]) * 10) >> 16)
    return dict(pooled=g, logits=z, probs=p, idx=idx, val=val, log=log)


def main():
    here = Path(__file__).resolve().parent
    ap = argparse.ArgumentParser(description="Golden model bit-exact ResNet-32 FPGA.")
    ap.add_argument("--datadir", type=Path, default=here.parent / "data")
    ap.add_argument("--image", type=int, help="hanya citra ini (default semua)")
    ap.add_argument("--verbose", action="store_true")
    ap.add_argument("--no-expected", action="store_true", help="jangan tulis expected_<i>.txt")
    a = ap.parse_args()

    w, pr = load_rom(a.datadir)
    imgs = load_images(a.datadir)
    sel = [a.image] if a.image is not None else range(len(imgs))
    print("SW  idx val  probabilitas (Q0.16)")
    for i in sel:
        r = infer(imgs[i], w, pr, a.verbose)
        print(f"{i:2d}   {r['idx']}   {r['val']}   {' '.join(f'{int(v):5d}' for v in r['probs'])}")
        for line in r["log"]:
            print(line)
        if not a.no_expected:
            vals = [r["idx"], r["val"]] + [int(v) for v in r["logits"]] + [int(v) for v in r["probs"]] \
                   + [int(v) for v in r["pooled"]]
            (a.datadir / f"expected_{i}.txt").write_text("".join(f"{v}\n" for v in vals))


if __name__ == "__main__":
    main()
