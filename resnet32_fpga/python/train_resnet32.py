#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
train_resnet32.py - latih ResNet-32 yang strukturnya SAMA dengan hardware FPGA,
lalu simpan parameter float untuk export_params.py.

Kesamaan dengan RTL (wajib, karena bobot ResNet-32 standar tidak cocok):
  * input hanya kanal R, nilai = byte / 256 (raw Q7.8 = byte)
  * Stage 1: Conv 3x3 (16 kernel, dengan bias), tanpa BN dan ReLU
  * blok: Conv-BN-ReLU-Conv-BN-ADD, ReLU setelah ADD hanya di blok ke-5 tiap
    stage (RELU_EACH_BLOCK = False, sesuai diagram "do part 5x then ReLU")
  * BN = normalisasi min-max per kanal per citra:
        y = gamma * (x - min) / (max - min) + beta
  * shortcut blok pertama Stage 3/4: subsampling + kanal nol (opsi A)
  * global MAX pooling, FC 64 -> 10, softmax
  * --qat: bobot dibulatkan ke grid Q1.6 saat forward (straight-through
    estimator) agar akurasi setelah kuantisasi tidak turun banyak

Contoh:
  python train_resnet32.py --data ./data_cifar --epochs 60 --qat
  python export_params.py --npz resnet32_params.npz --mif
  python golden_model.py

Dependensi: pip install torch torchvision numpy
"""

import argparse
import sys
from pathlib import Path

import numpy as np
import torch
import torch.nn as nn
import torch.nn.functional as F

sys.path.insert(0, str(Path(__file__).resolve().parent))
from resnet32_layout import RELU_EACH_BLOCK, WGT_FRAC, layer_table  # noqa: E402

W_MIN, W_MAX = -128 / (1 << WGT_FRAC), 127 / (1 << WGT_FRAC)
A_MIN, A_MAX = -128.0, 32767 / 256.0


def fake_quant_w(w: torch.Tensor) -> torch.Tensor:
    """Bulatkan ke grid Q1.6 saat forward, gradien diteruskan apa adanya (STE)."""
    q = torch.clamp(torch.round(w * (1 << WGT_FRAC)) / (1 << WGT_FRAC), W_MIN, W_MAX)
    return w + (q - w).detach()


class QConv(nn.Conv2d):
    def __init__(self, cin, cout, stride, qat):
        super().__init__(cin, cout, 3, stride=stride, padding=1, bias=True)
        self.qat = qat

    def forward(self, x):
        w = fake_quant_w(self.weight) if self.qat else self.weight
        return torch.clamp(F.conv2d(x, w, self.bias, self.stride, self.padding), A_MIN, A_MAX)


class MinMaxNorm(nn.Module):
    """Blok BN pada diagram: comp min, comp max, lalu normalisasi per kanal."""

    def __init__(self, ch):
        super().__init__()
        self.gamma = nn.Parameter(torch.ones(ch))
        self.beta = nn.Parameter(torch.zeros(ch))

    def forward(self, x):
        mn = x.amin(dim=(2, 3), keepdim=True)
        mx = x.amax(dim=(2, 3), keepdim=True)
        rng = mx - mn
        n = torch.where(rng > 0, (x - mn) / rng.clamp_min(1e-12), torch.zeros_like(x))
        y = n * self.gamma.view(1, -1, 1, 1) + self.beta.view(1, -1, 1, 1)
        return torch.clamp(y, A_MIN, A_MAX)


class Block(nn.Module):
    def __init__(self, c1, c2, qat):
        super().__init__()
        self.conv1 = QConv(c1["cin"], c1["cout"], 2 if c1["s2"] else 1, qat)
        self.bn1 = MinMaxNorm(c1["cout"])
        self.conv2 = QConv(c2["cin"], c2["cout"], 1, qat)
        self.bn2 = MinMaxNorm(c2["cout"])
        self.down = c2["sc_down"]
        self.pad_ch = c2["cout"] - c2["sc_ch"]
        self.relu_after = c2["relu_add"]

    def forward(self, x):
        y = F.relu(self.bn1(self.conv1(x)))
        y = self.bn2(self.conv2(y))
        sc = x
        if self.down:
            sc = x[:, :, ::2, ::2]
            sc = F.pad(sc, (0, 0, 0, 0, 0, self.pad_ch))
        y = torch.clamp(y + sc, A_MIN, A_MAX)
        return F.relu(y) if self.relu_after else y


class ResNet32HW(nn.Module):
    def __init__(self, qat=False):
        super().__init__()
        t = layer_table(RELU_EACH_BLOCK)
        self.stem = QConv(1, 16, 1, qat)
        self.blocks = nn.ModuleList(Block(t[i], t[i + 1], qat) for i in range(1, 31, 2))
        self.fc = nn.Linear(64, 10)
        self.qat = qat

    def forward(self, x):
        x = self.stem(x)                        # Stage 1: tanpa BN/ReLU
        for b in self.blocks:
            x = b(x)
        g = x.amax(dim=(2, 3))                  # global max pooling
        w = fake_quant_w(self.fc.weight) if self.qat else self.fc.weight
        return F.linear(g, w, self.fc.bias)     # logit (softmax ada di loss / hardware)

    def export_npz(self, path):
        P = {"conv0_w": self.stem.weight, "conv0_b": self.stem.bias}
        L = 1
        for b in self.blocks:
            for conv, bn in ((b.conv1, b.bn1), (b.conv2, b.bn2)):
                P[f"conv{L}_w"] = conv.weight
                P[f"conv{L}_b"] = conv.bias
                P[f"bn{L}_gamma"] = bn.gamma
                P[f"bn{L}_beta"] = bn.beta
                L += 1
        P["fc_w"] = self.fc.weight
        P["fc_b"] = self.fc.bias
        np.savez(path, **{k: v.detach().cpu().numpy() for k, v in P.items()})


def red_channel_loader(root, train, batch, workers):
    import torchvision
    import torchvision.transforms as T

    def to_r(img):                              # PIL RGB -> 1x32x32, nilai byte/256
        a = np.asarray(img, dtype=np.float32)[:, :, 0] / 256.0
        return torch.from_numpy(a).unsqueeze(0)

    tf = [T.RandomCrop(32, padding=4), T.RandomHorizontalFlip()] if train else []
    ds = torchvision.datasets.CIFAR10(root, train=train, download=True,
                                      transform=T.Compose(tf + [T.Lambda(to_r)]))
    return torch.utils.data.DataLoader(ds, batch_size=batch, shuffle=train,
                                       num_workers=workers, drop_last=train)


def evaluate(model, loader, dev):
    model.eval()
    ok = n = 0
    with torch.no_grad():
        for x, y in loader:
            ok += (model(x.to(dev)).argmax(1).cpu() == y).sum().item()
            n += y.numel()
    return ok / n


def main():
    ap = argparse.ArgumentParser(description="Latih ResNet-32 versi hardware FPGA.")
    ap.add_argument("--data", default="./data_cifar")
    ap.add_argument("--epochs", type=int, default=60)
    ap.add_argument("--batch", type=int, default=128)
    ap.add_argument("--lr", type=float, default=0.1)
    ap.add_argument("--qat", action="store_true", help="latih dengan bobot terkuantisasi Q1.6")
    ap.add_argument("--workers", type=int, default=2)
    ap.add_argument("--out", type=Path, default=Path("resnet32_params.npz"))
    a = ap.parse_args()

    dev = "cuda" if torch.cuda.is_available() else "cpu"
    model = ResNet32HW(a.qat).to(dev)
    tr = red_channel_loader(a.data, True, a.batch, a.workers)
    te = red_channel_loader(a.data, False, 256, a.workers)
    opt = torch.optim.SGD(model.parameters(), lr=a.lr, momentum=0.9, weight_decay=5e-4)
    sched = torch.optim.lr_scheduler.CosineAnnealingLR(opt, a.epochs)

    best = 0.0
    for ep in range(a.epochs):
        model.train()
        for x, y in tr:
            x, y = x.to(dev), y.to(dev)
            loss = F.cross_entropy(model(x), y)
            opt.zero_grad()
            loss.backward()
            opt.step()
        sched.step()
        acc = evaluate(model, te, dev)
        print(f"epoch {ep + 1:3d}  loss {loss.item():.3f}  akurasi uji {acc * 100:.2f}%")
        if acc > best:
            best = acc
            model.export_npz(a.out)
    print(f"Akurasi terbaik {best * 100:.2f}%, parameter disimpan ke {a.out}")


if __name__ == "__main__":
    main()
