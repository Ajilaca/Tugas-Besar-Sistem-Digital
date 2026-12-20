#!/usr/bin/env python3
"""Akurasi Tiny ResNet-8 pada 10.000 gambar uji MNIST: model float vs model integer hardware.

Yang diukur:
  1. Model float (PyTorch, bobot BN-folded) dengan input abu-abu bilinear 10x10 (cara training).
  2. Model float yang sama dengan input biner 10x10 (piksel > 0 -> 1, nearest), sama dengan switch di board.
  3. Model integer Q5.7 dengan feature map 12 bit (desain lama yang memakai M4K).
  4. Model integer Q5.7 dengan feature map 8 bit Q3.5 (desain FPGA sekarang, tanpa memori).
Model 3 dan 4 memakai input biner dan head yang sama dengan hardware (FC, argmax, softmax CORDIC).
Model 4 dicek bit-exact terhadap forward_sum9() di gen_head_vhdl.py (yang juga dipakai untuk testbench).

Butuh torch, torchvision, dan dataset MNIST di training/data (lihat README.md di folder ini).
Pemakaian (dari folder training):
  .venv/bin/python tiny_resnet8/akurasi_mnist.py
"""
import sys
from pathlib import Path

import numpy as np
import torch
import torch.nn.functional as F
from torchvision import datasets

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import gen_head_vhdl as gh  # noqa: E402  (bobot Q5.7, forward_sum9, tabel exp CORDIC)
from model import FoldedTinyResNet8  # noqa: E402

P = gh.P


def conv_int(x, name, stride, pad, relu):
    """conv_q57 versi batch. Dihitung dalam float64: semua nilai integer < 2^53, jadi hasilnya persis."""
    w = torch.from_numpy(P[name + ".weight"].astype(np.float64))
    b = torch.from_numpy(P[name + ".bias"].astype(np.float64)) * 128
    acc = F.conv2d(x, w, b, stride=stride, padding=pad)
    out = torch.floor((acc + 64) / 128)
    if relu:
        out = out.clamp(min=0)
    return out.clamp(-2048, 2047)


def simpan8(x):
    """Penyimpanan feature map 8 bit Q3.5: clamp((x+2)>>2, -128, 127), dibaca kembali << 2."""
    return torch.floor((x + 2) / 4).clamp(-128, 127) * 4


def sum9_int(img01, delapan_bit):
    """Bagian 1-8 (conv1, 3 residual block, GAP sum9) untuk satu batch gambar biner."""
    s8 = simpan8 if delapan_bit else (lambda t: t)
    h = img01.double() * 128
    h = s8(conv_int(h, "conv1", 1, 1, True))
    for st, s in [("layer1", 1), ("layer2", 2), ("layer3", 2)]:
        o1 = s8(conv_int(h, f"{st}.conv1", s, 1, True))
        o2 = conv_int(o1, f"{st}.conv2", 1, 1, False)
        sc = s8(conv_int(h, f"{st}.shortcut", 2, 0, False)) if s == 2 else h
        h = (o2 + sc).clamp(min=0).clamp(-2048, 2047)
        if st != "layer3":
            h = s8(h)
    return h.sum(dim=(2, 3)).numpy().astype(np.int64)


def head(sum9):
    """Bagian 9-11 sama dengan hardware: GAP jenuh 8191, FC, argmax, persen softmax CORDIC."""
    jenuh = int((sum9 > 8191).sum())
    sum9 = np.minimum(sum9, 8191)
    logits = sum9 @ P["fc.weight"].T + (P["fc.bias"] << 7)
    idx = logits.argmax(1)
    zmax = logits.max(1, keepdims=True)
    k = np.minimum((zmax - logits + 256) >> 9, 255)
    S = np.array(gh.EXP_CORDIC)[k].sum(1)
    pct = np.minimum((100 * 32768 + (S >> 1)) // S, 99)
    return idx, pct, jenuh


def main():
    te = datasets.MNIST(root=str(HERE.parent / "data"), train=False, download=False)
    x28 = te.data.float().unsqueeze(1)
    y = te.targets.numpy()
    x_abu = F.interpolate(x28 / 255.0, size=(10, 10), mode="bilinear", align_corners=False, antialias=True)
    x_bin = F.interpolate((x28 > 0).float(), size=(10, 10), mode="nearest")   # sama dengan training/samples

    cek = x_bin[:300]
    ref = np.array([gh.forward_sum9(im[0].numpy().astype(int)) for im in cek])
    assert np.array_equal(sum9_int(cek, True), ref), "model batch tidak sama dengan forward_sum9"
    print("Cek bit-exact model batch vs forward_sum9: OK (300 gambar)")

    ck = torch.load(HERE / "weights_folded" / "tiny_resnet8_folded.pth", map_location="cpu", weights_only=False)
    m = FoldedTinyResNet8()
    m.load_state_dict(ck["state_dict"])
    m.eval()
    with torch.no_grad():
        a_abu = (m(x_abu).argmax(1).numpy() == y).mean() * 100
        a_bin = (m(x_bin).argmax(1).numpy() == y).mean() * 100

    i12, _, j12 = head(sum9_int(x_bin, False))
    i8, p8, j8 = head(sum9_int(x_bin, True))
    print(f"Float, input abu-abu (cara training)          : {a_abu:.2f} %")
    print(f"Float, input biner (seperti switch)           : {a_bin:.2f} %")
    print(f"Integer Q5.7, feature map 12 bit (desain lama): {(i12 == y).mean() * 100:.2f} %  (GAP jenuh {j12})")
    print(f"Integer Q5.7, feature map 8 bit (FPGA kini)   : {(i8 == y).mean() * 100:.2f} %  (GAP jenuh {j8})")
    print(f"Prediksi 12 bit vs 8 bit beda pada {int((i12 != i8).sum())} gambar; "
          f"8 bit benar & 12 bit salah: {int(((i8 == y) & (i12 != y)).sum())}, "
          f"12 bit benar & 8 bit salah: {int(((i12 == y) & (i8 != y)).sum())}")
    print("Akurasi per digit (8 bit):")
    for d in range(10):
        mk = y == d
        print(f"  {d}: {(i8[mk] == d).mean() * 100:6.2f} %  ({int((i8[mk] == d).sum())}/{int(mk.sum())})")
    print(f"Rata-rata keyakinan 8 bit: benar {p8[i8 == y].mean():.1f} %, salah {p8[i8 != y].mean():.1f} %")


if __name__ == "__main__":
    main()
