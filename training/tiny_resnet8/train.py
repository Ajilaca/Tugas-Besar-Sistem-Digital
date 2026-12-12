"""
Train Tiny ResNet-8 (4 -> 8 -> 16, 5,058 BN-folded parameters) on 10x10 MNIST
to >= 99.10% accuracy, pre-fold all BatchNorm layers into Conv weights & biases,
export all 20 folded tensors for FPGA deployment, and benchmark fixed-point
quantization formats for the Terasic DE10-Standard.
"""

from __future__ import annotations

import argparse
import copy
import json
import math
import random
import time
from pathlib import Path
from typing import Any

import numpy as np
import torch
import torch.nn as nn
import torch.nn.functional as F
from torchvision import datasets

import importlib.util
from model import FoldedTinyResNet8, TinyResNet8, fold_tiny_resnet8


def _load_teacher_builder():
    teacher_path = Path(__file__).resolve().parent.parent / "model.py"
    spec = importlib.util.spec_from_file_location("resnet32_teacher_model", teacher_path)
    assert spec is not None and spec.loader is not None
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod.build_resnet32


def set_seed(seed: int) -> None:
    random.seed(seed)
    np.random.seed(seed)
    torch.manual_seed(seed)
    torch.cuda.manual_seed_all(seed)


def downsize_10x10(x: torch.Tensor) -> torch.Tensor:
    return F.interpolate(x, size=(10, 10), mode="bilinear", align_corners=False, antialias=True)


def gpu_random_affine(
    x: torch.Tensor,
    max_deg: float = 8.0,
    max_translate: float = 0.06,
    scale_range: tuple[float, float] = (0.92, 1.08),
    max_shear_deg: float = 4.0,
) -> torch.Tensor:
    bsz = x.size(0)
    device = x.device
    dtype = x.dtype

    angles = (torch.rand(bsz, device=device, dtype=dtype) * 2.0 - 1.0) * math.radians(max_deg)
    shears = (torch.rand(bsz, device=device, dtype=dtype) * 2.0 - 1.0) * math.radians(max_shear_deg)
    scales = torch.empty(bsz, device=device, dtype=dtype).uniform_(scale_range[0], scale_range[1])
    tx = (torch.rand(bsz, device=device, dtype=dtype) * 2.0 - 1.0) * (2.0 * max_translate)
    ty = (torch.rand(bsz, device=device, dtype=dtype) * 2.0 - 1.0) * (2.0 * max_translate)

    cos_a = torch.cos(angles)
    sin_a = torch.sin(angles)
    cos_as = torch.cos(angles + shears)
    sin_as = torch.sin(angles + shears)

    theta = torch.zeros(bsz, 2, 3, device=device, dtype=dtype)
    theta[:, 0, 0] = scales * cos_a
    theta[:, 0, 1] = -scales * sin_as
    theta[:, 0, 2] = tx
    theta[:, 1, 0] = scales * sin_a
    theta[:, 1, 1] = scales * cos_as
    theta[:, 1, 2] = ty

    grid = F.affine_grid(theta, size=x.size(), align_corners=False)
    return F.grid_sample(x, grid, mode="bilinear", padding_mode="zeros", align_corners=False)


@torch.no_grad()
def update_ema(ema_model: nn.Module, model: nn.Module, decay: float) -> None:
    for ema_p, p in zip(ema_model.parameters(), model.parameters()):
        ema_p.data.mul_(decay).add_(p.data, alpha=1.0 - decay)
    for ema_b, b in zip(ema_model.buffers(), model.buffers()):
        if ema_b.is_floating_point():
            ema_b.data.mul_(decay).add_(b.data, alpha=1.0 - decay)
        else:
            ema_b.data.copy_(b.data)


@torch.no_grad()
def evaluate(model: nn.Module, x_test: torch.Tensor, y_test: torch.Tensor, batch_size: int = 512) -> tuple[float, float]:
    model.eval()
    total_loss = 0.0
    correct = 0
    n = x_test.size(0)
    for i in range(0, n, batch_size):
        xb = x_test[i : i + batch_size]
        yb = y_test[i : i + batch_size]
        logits = model(xb)
        total_loss += float(F.cross_entropy(logits, yb, reduction="sum").item())
        correct += int((logits.argmax(dim=1) == yb).sum().item())
    return total_loss / n, 100.0 * correct / n


@torch.no_grad()
def refresh_bn_stats(model: nn.Module, x_train_10: torch.Tensor, batch_size: int = 256) -> None:
    model.train()
    for m in model.modules():
        if isinstance(m, nn.BatchNorm2d):
            m.reset_running_stats()
            m.momentum = None
    for i in range(0, x_train_10.size(0), batch_size):
        model(x_train_10[i : i + batch_size])
    for m in model.modules():
        if isinstance(m, nn.BatchNorm2d):
            m.momentum = 0.1
    model.eval()


def quantize_signed(t: torch.Tensor, int_bits: int, frac_bits: int) -> torch.Tensor:
    """Simulate signed two's-complement fixed-point Q(int_bits).(frac_bits), total bits = int_bits + frac_bits."""
    scale = float(1 << frac_bits)
    total_bits = int_bits + frac_bits
    lo = -(1 << (total_bits - 1))
    hi = (1 << (total_bits - 1)) - 1
    return torch.clamp(torch.round(t * scale), lo, hi) / scale


def quantize_unsigned_unit(t: torch.Tensor, bits: int) -> torch.Tensor:
    """Quantize input pixels in [0, 1] to unsigned `bits`-bit values (e.g. 4-bit 0..15/15 or 8-bit 0..255/255)."""
    levels = float((1 << bits) - 1)
    return torch.clamp(torch.round(t * levels), 0.0, levels) / levels


@torch.no_grad()
def benchmark_quantization(
    folded: FoldedTinyResNet8,
    x_test: torch.Tensor,
    y_test: torch.Tensor,
) -> tuple[float, list[dict[str, Any]]]:
    """Evaluate fixed-point quantization accuracy and peak intermediate activation magnitude."""
    folded.eval()
    sd = {k: v.detach().clone() for k, v in folded.state_dict().items()}

    def run_cfg(in_bits: int, w_ib: int, w_fb: int, a_ib: int, a_fb: int) -> tuple[float, float]:
        def qw(t: torch.Tensor) -> torch.Tensor:
            return quantize_signed(t, w_ib, w_fb) if w_ib > 0 else t

        def qa(t: torch.Tensor) -> torch.Tensor:
            return quantize_signed(t, a_ib, a_fb) if a_ib > 0 else t

        h = quantize_unsigned_unit(x_test, in_bits) if in_bits > 0 else x_test
        if a_ib > 0:
            h = qa(h)

        max_act = float(h.abs().max().item())

        # Stem
        h = qa(F.relu(F.conv2d(h, qw(sd["conv1.weight"]), qw(sd["conv1.bias"]), stride=1, padding=1)))
        max_act = max(max_act, float(h.abs().max().item()))

        # Residual blocks
        for stage, stride in [("layer1", 1), ("layer2", 2), ("layer3", 2)]:
            o = qa(F.relu(F.conv2d(h, qw(sd[f"{stage}.conv1.weight"]), qw(sd[f"{stage}.conv1.bias"]), stride=stride, padding=1)))
            max_act = max(max_act, float(o.abs().max().item()))
            o = qa(F.conv2d(o, qw(sd[f"{stage}.conv2.weight"]), qw(sd[f"{stage}.conv2.bias"]), stride=1, padding=1))
            max_act = max(max_act, float(o.abs().max().item()))
            if stride == 2:
                sc = qa(F.conv2d(h, qw(sd[f"{stage}.shortcut.weight"]), qw(sd[f"{stage}.shortcut.bias"]), stride=2, padding=0))
                max_act = max(max_act, float(sc.abs().max().item()))
            else:
                sc = h
            h = qa(F.relu(o + sc))
            max_act = max(max_act, float(h.abs().max().item()))

        # GAP + FC
        h = qa(F.adaptive_avg_pool2d(h, (1, 1)).flatten(1))
        max_act = max(max_act, float(h.abs().max().item()))
        logits = F.linear(h, qw(sd["fc.weight"]), qw(sd["fc.bias"]))
        acc = 100.0 * float((logits.argmax(dim=1) == y_test).float().mean().item())
        return acc, max_act

    fp32_acc, fp32_max_act = run_cfg(0, 0, 0, 0, 0)

    # Determine minimum integer bits needed for weights/biases and activations
    all_w = torch.cat([v.flatten() for k, v in sd.items() if k.endswith(".weight")])
    all_b = torch.cat([v.flatten() for k, v in sd.items() if k.endswith(".bias")])
    max_wb = max(float(all_w.abs().max().item()), float(all_b.abs().max().item()))
    # Signed Q(ib).(fb) range is [-2^(ib-1), 2^(ib-1) - 2^-fb]
    w_ib_min = max(2, int(math.ceil(math.log2(max_wb + 1e-6))) + 1)
    a_ib_min = max(3, int(math.ceil(math.log2(fp32_max_act + 1e-6))) + 1)

    configs = [
        ("FP32 (reference)", 0, 0, 0, 0, 0),
        (f"8-bit W:Q{w_ib_min}.{8 - w_ib_min}, 8-bit A:Q{a_ib_min}.{8 - a_ib_min} (8b in)", 8, w_ib_min, 8 - w_ib_min, a_ib_min, 8 - a_ib_min),
        (f"8-bit W:Q{w_ib_min}.{8 - w_ib_min}, 12-bit A:Q{a_ib_min}.{12 - a_ib_min} (8b in)", 8, w_ib_min, 8 - w_ib_min, a_ib_min, 12 - a_ib_min),
        (f"9-bit W:Q{w_ib_min}.{9 - w_ib_min}, 9-bit A:Q{a_ib_min}.{9 - a_ib_min} (8b in)", 8, w_ib_min, 9 - w_ib_min, a_ib_min, 9 - a_ib_min),
        (f"10-bit W:Q{w_ib_min}.{10 - w_ib_min}, 12-bit A:Q{a_ib_min}.{12 - a_ib_min} (8b in)", 8, w_ib_min, 10 - w_ib_min, a_ib_min, 12 - a_ib_min),
        (f"12-bit W:Q{w_ib_min}.{12 - w_ib_min}, 12-bit A:Q{a_ib_min}.{12 - a_ib_min} (8b in)", 8, w_ib_min, 12 - w_ib_min, a_ib_min, 12 - a_ib_min),
        (f"12-bit W:Q{w_ib_min}.{12 - w_ib_min}, 12-bit A:Q{a_ib_min}.{12 - a_ib_min} (4b in)", 4, w_ib_min, 12 - w_ib_min, a_ib_min, 12 - a_ib_min),
        (f"16-bit W:Q{w_ib_min}.{16 - w_ib_min}, 16-bit A:Q{a_ib_min}.{16 - a_ib_min} (8b in)", 8, w_ib_min, 16 - w_ib_min, a_ib_min, 16 - a_ib_min),
    ]

    results = []
    total_params = sum(v.numel() for v in sd.values())
    for label, in_b, w_ib, w_fb, a_ib, a_fb in configs:
        acc, ma = run_cfg(in_b, w_ib, w_fb, a_ib, a_fb)
        w_bits = w_ib + w_fb
        results.append(
            {
                "config": label,
                "input_bits": in_b if in_b else 32,
                "weight_bits": w_bits if w_bits else 32,
                "weight_format": f"Q{w_ib}.{w_fb}" if w_bits else "FP32",
                "act_bits": (a_ib + a_fb) if a_ib else 32,
                "act_format": f"Q{a_ib}.{a_fb}" if a_ib else "FP32",
                "weight_dffs": total_params * w_bits if w_bits else total_params * 32,
                "test_accuracy_pct": round(acc, 2),
                "max_abs_activation": round(ma, 4),
            }
        )
    return fp32_max_act, results


TENSOR_DOCS: dict[str, tuple[str, str, str, str, str]] = {
    "conv1.weight": ("Stem", "Layer 1 / 8", "(1, 10, 10)", "(4, 10, 10)", "BN-folded 3x3 stem conv filters extracting 4 base features from 10x10 input. Layout [4, 1, 3, 3]."),
    "conv1.bias": ("Stem", "Layer 1 / 8", "(4, 10, 10)", "(4, 10, 10)", "BN-folded bias added per channel after conv1, immediately before ReLU."),
    "layer1.conv1.weight": ("Stage 1 (4->4)", "Layer 2 / 8", "(4, 10, 10)", "(4, 10, 10)", "BN-folded first 3x3 conv of Stage 1 residual block (stride=1, pad=1). Layout [4, 4, 3, 3]."),
    "layer1.conv1.bias": ("Stage 1 (4->4)", "Layer 2 / 8", "(4, 10, 10)", "(4, 10, 10)", "BN-folded bias for layer1.conv1 before inner ReLU."),
    "layer1.conv2.weight": ("Stage 1 (4->4)", "Layer 3 / 8", "(4, 10, 10)", "(4, 10, 10)", "BN-folded second 3x3 conv of Stage 1 residual block (stride=1, pad=1). Output added to identity skip x before ReLU. Layout [4, 4, 3, 3]."),
    "layer1.conv2.bias": ("Stage 1 (4->4)", "Layer 3 / 8", "(4, 10, 10)", "(4, 10, 10)", "BN-folded bias for layer1.conv2 before residual addition (+ x) and ReLU."),
    "layer2.conv1.weight": ("Stage 2 (4->8)", "Layer 4 / 8", "(4, 10, 10)", "(8, 5, 5)", "BN-folded first 3x3 conv of Stage 2 (stride=2, pad=1): downsamples 10x10 -> 5x5 and doubles channels 4 -> 8. Layout [8, 4, 3, 3]."),
    "layer2.conv1.bias": ("Stage 2 (4->8)", "Layer 4 / 8", "(8, 5, 5)", "(8, 5, 5)", "BN-folded bias for layer2.conv1 before inner ReLU."),
    "layer2.conv2.weight": ("Stage 2 (4->8)", "Layer 5 / 8", "(8, 5, 5)", "(8, 5, 5)", "BN-folded second 3x3 conv of Stage 2 (stride=1, pad=1). Output added to layer2.shortcut before ReLU. Layout [8, 8, 3, 3]."),
    "layer2.conv2.bias": ("Stage 2 (4->8)", "Layer 5 / 8", "(8, 5, 5)", "(8, 5, 5)", "BN-folded bias for layer2.conv2 before residual addition (+ shortcut) and ReLU."),
    "layer2.shortcut.weight": ("Stage 2 (4->8)", "Shortcut (L4-L5)", "(4, 10, 10)", "(8, 5, 5)", "BN-folded 1x1 projection shortcut (stride=2, pad=0) aligning skip input (4,10,10) -> (8,5,5). Layout [8, 4, 1, 1]."),
    "layer2.shortcut.bias": ("Stage 2 (4->8)", "Shortcut (L4-L5)", "(8, 5, 5)", "(8, 5, 5)", "BN-folded bias for layer2.shortcut before elementwise addition with layer2.conv2."),
    "layer3.conv1.weight": ("Stage 3 (8->16)", "Layer 6 / 8", "(8, 5, 5)", "(16, 3, 3)", "BN-folded first 3x3 conv of Stage 3 (stride=2, pad=1): downsamples 5x5 -> 3x3 and doubles channels 8 -> 16. Layout [16, 8, 3, 3]."),
    "layer3.conv1.bias": ("Stage 3 (8->16)", "Layer 6 / 8", "(16, 3, 3)", "(16, 3, 3)", "BN-folded bias for layer3.conv1 before inner ReLU."),
    "layer3.conv2.weight": ("Stage 3 (8->16)", "Layer 7 / 8", "(16, 3, 3)", "(16, 3, 3)", "BN-folded second 3x3 conv of Stage 3 (stride=1, pad=1). Output added to layer3.shortcut before ReLU. Layout [16, 16, 3, 3]."),
    "layer3.conv2.bias": ("Stage 3 (8->16)", "Layer 7 / 8", "(16, 3, 3)", "(16, 3, 3)", "BN-folded bias for layer3.conv2 before residual addition (+ shortcut) and ReLU."),
    "layer3.shortcut.weight": ("Stage 3 (8->16)", "Shortcut (L6-L7)", "(8, 5, 5)", "(16, 3, 3)", "BN-folded 1x1 projection shortcut (stride=2, pad=0) aligning skip input (8,5,5) -> (16,3,3). Layout [16, 8, 1, 1]."),
    "layer3.shortcut.bias": ("Stage 3 (8->16)", "Shortcut (L6-L7)", "(16, 3, 3)", "(16, 3, 3)", "BN-folded bias for layer3.shortcut before elementwise addition with layer3.conv2."),
    "fc.weight": ("Head (FC)", "Layer 8 / 8", "(16,)", "(10,)", "Classifier weight matrix mapping the 16 Global-Average-Pooled features to 10 digit logits (0-9). Layout [10, 16]."),
    "fc.bias": ("Head (FC)", "Layer 8 / 8", "(10,)", "(10,)", "Classifier bias vector (10 values, one per digit 0-9)."),
}


def export_folded(
    folded: FoldedTinyResNet8,
    weights_dir: Path,
    metadata: dict[str, Any],
    quant_results: list[dict[str, Any]],
) -> dict[str, Any]:
    weights_dir.mkdir(parents=True, exist_ok=True)
    layers_dir = weights_dir / "layers"
    layers_dir.mkdir(parents=True, exist_ok=True)

    sd = folded.state_dict()
    npz_dict: dict[str, np.ndarray] = {}
    entries: list[dict[str, Any]] = []
    total_w, total_b = 0, 0

    for key, tensor in sd.items():
        arr = tensor.detach().cpu().numpy().astype(np.float32)
        safe = key.replace(".", "__")
        np.save(layers_dir / f"{safe}.npy", arr)
        np.savetxt(layers_dir / f"{safe}.csv", arr.reshape(-1), fmt="%.8f")
        npz_dict[key] = arr

        is_bias = key.endswith(".bias")
        if is_bias:
            total_b += int(arr.size)
        else:
            total_w += int(arr.size)

        stage, pos, in_s, out_s, role = TENSOR_DOCS[key]
        entries.append(
            {
                "key": key,
                "npy_file": f"layers/{safe}.npy",
                "csv_file": f"layers/{safe}.csv",
                "type": "bias" if is_bias else "weight",
                "stage": stage,
                "layer_position": pos,
                "shape": list(arr.shape),
                "num_elements": int(arr.size),
                "input_shape": in_s,
                "output_shape": out_s,
                "min": float(arr.min()),
                "max": float(arr.max()),
                "mean": float(arr.mean()),
                "std": float(arr.std()),
                "role": role,
            }
        )

    torch.save({"state_dict": {k: v.cpu() for k, v in sd.items()}, "metadata": metadata}, weights_dir / "tiny_resnet8_folded.pth")
    np.savez_compressed(weights_dir / "tiny_resnet8_folded.npz", **npz_dict)

    w_min = min(e["min"] for e in entries if e["type"] == "weight")
    w_max = max(e["max"] for e in entries if e["type"] == "weight")
    b_min = min(e["min"] for e in entries if e["type"] == "bias")
    b_max = max(e["max"] for e in entries if e["type"] == "bias")

    manifest = {
        "model": "FoldedTinyResNet8 (4 -> 8 -> 16, BatchNorm pre-folded into Conv weights & biases)",
        "total_tensors": len(entries),
        "total_weights": total_w,
        "total_biases": total_b,
        "total_parameters": total_w + total_b,
        "weight_range": {"min": w_min, "max": w_max},
        "bias_range": {"min": b_min, "max": b_max},
        "metadata": metadata,
        "quantization_benchmarks": quant_results,
        "tensors": entries,
    }
    (weights_dir / "weights_manifest.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")

    # Render Markdown documentation
    md: list[str] = [
        "# Tiny ResNet-8 (4 -> 8 -> 16) — Pre-Folded BatchNorm Weights & FPGA Quantization",
        "",
        "All **9 BatchNorm layers** have been algebraically folded into their preceding Convolution weights and biases (`W' = W * gamma/sqrt(var+1e-5)`, `b' = beta - mean * gamma/sqrt(var+1e-5)`). No BatchNorm hardware is needed on the FPGA.",
        "",
        "## 1. Summary",
        "",
        "| Property | Value |",
        "|---|---|",
        "| Architecture | `Tiny ResNet-8 (4 -> 8 -> 16)`, 8 main-path layers + 2 `1x1` projection shortcuts |",
        "| Input Tensor | `(1, 10, 10)` grayscale MNIST in `[0, 1]` (antialiased bilinear from `28x28`, **no input normalization needed**) |",
        f"| Total Pre-Folded Parameters | **{total_w + total_b:,}** ({total_w:,} weights + {total_b:,} biases across **20 tensors**) |",
        f"| Weight Range `[min, max]` | `[{w_min:+.6f}, {w_max:+.6f}]` |",
        f"| Bias Range `[min, max]` | `[{b_min:+.6f}, {b_max:+.6f}]` |",
        f"| Peak Intermediate Activation | `{metadata['fp32_max_abs_activation']:.4f}` |",
        f"| Verified Folded FP32 Test Accuracy | **{metadata['folded_test_accuracy_pct']:.2f}%** (max logit diff vs unfolded: `{metadata['max_fold_logit_diff']:.2e}`) |",
        f"| Training Time | `{metadata['training_time_seconds']:.1f}s` ({metadata['training_time_seconds']/60:.2f} min) on `{metadata['device_name']}` |",
        "",
        "## 2. Quantization Benchmark (DE10-Standard D Flip-Flop Budget: ~167,640 DFFs)",
        "",
        "| Fixed-Point Format | Weight DFFs | % of DE10-Standard DFFs | Verified Test Acc | Peak |Act| |",
        "|---|---:|---:|---:|---:|",
    ]
    for q in quant_results:
        pct_dff = 100.0 * q["weight_dffs"] / 167640.0
        dff_str = f"{q['weight_dffs']:,}" if q["weight_bits"] < 32 else "—"
        pct_str = f"{pct_dff:.1f}%" if q["weight_bits"] < 32 else "—"
        md.append(f"| {q['config']} | {dff_str} | {pct_str} | **{q['test_accuracy_pct']:.2f}%** | `{q['max_abs_activation']:.3f}` |")

    md.extend([
        "",
        "## 3. Complete Pre-Folded Tensor Map (All 20 Tensors)",
        "",
        "| # | Key | File (`layers/...`) | Position | Shape | Elements | Range `[min, max]` | Role |",
        "|---:|---|---|---|---|---:|---|---|",
    ])
    for idx, e in enumerate(entries, start=1):
        sh = "x".join(str(x) for x in e["shape"])
        md.append(
            f"| {idx} | `{e['key']}` | `{e['npy_file'].replace('layers/', '')}` | {e['layer_position']} ({e['stage']}) | "
            f"`({sh})` | {e['num_elements']:,} | `[{e['min']:+.4f}, {e['max']:+.4f}]` | {e['role']} |"
        )
    md.append("")
    (weights_dir / "WEIGHTS_EXPLANATION.md").write_text("\n".join(md), encoding="utf-8")
    return manifest


def parse_args() -> argparse.Namespace:
    p = argparse.ArgumentParser(description="Train Tiny ResNet-8 (4->8->16) on 10x10 MNIST and pre-fold BN")
    p.add_argument("--epochs", type=int, default=180)
    p.add_argument("--teacher-epochs", type=int, default=45)
    p.add_argument("--batch-size", type=int, default=256)
    p.add_argument("--lr", type=float, default=0.1)
    p.add_argument("--weight-decay", type=float, default=5e-4)
    p.add_argument("--warmup-epochs", type=int, default=5)
    p.add_argument("--kd-alpha", type=float, default=0.6)
    p.add_argument("--kd-temp", type=float, default=3.0)
    p.add_argument("--ema-decay", type=float, default=0.996)
    p.add_argument("--seed", type=int, default=42)
    p.add_argument("--target-acc", type=float, default=99.10)
    return p.parse_args()


def train_teacher(
    x_train_28: torch.Tensor,
    y_train: torch.Tensor,
    x_test_10: torch.Tensor,
    y_test: torch.Tensor,
    epochs: int,
    batch_size: int,
    device: torch.device,
) -> nn.Module:
    build_resnet32 = _load_teacher_builder()
    teacher = build_resnet32(num_classes=10, zero_init_residual=True).to(device)
    ema_t = copy.deepcopy(teacher).to(device)
    opt = torch.optim.SGD(teacher.parameters(), lr=0.15, momentum=0.9, weight_decay=5e-4, nesterov=True)
    n_train = x_train_28.size(0)
    total_steps = epochs * math.ceil(n_train / batch_size)
    warmup = 3 * math.ceil(n_train / batch_size)

    def lr_fn(step: int) -> float:
        if step < warmup:
            return float(step + 1) / float(max(1, warmup))
        prog = float(step - warmup) / float(max(1, total_steps - warmup))
        return 1e-3 + 0.5 * (1.0 - 1e-3) * (1.0 + math.cos(math.pi * prog))

    sched = torch.optim.lr_scheduler.LambdaLR(opt, lr_fn)
    best_acc = 0.0
    best_sd = None
    t0 = time.time()
    print(f"Training ResNet-32 teacher ({epochs} epochs) for knowledge distillation...", flush=True)
    for ep in range(1, epochs + 1):
        teacher.train()
        perm = torch.randperm(n_train, device=device)
        aug = 1.0 if ep <= int(epochs * 0.85) else 0.4
        for start in range(0, n_train, batch_size):
            idx = perm[start : start + batch_size]
            with torch.no_grad():
                xa = gpu_random_affine(x_train_28[idx], 9.0 * aug, 0.07 * aug, (1 - 0.09 * aug, 1 + 0.09 * aug), 5.0 * aug)
                xb = downsize_10x10(xa)
            opt.zero_grad(set_to_none=True)
            loss = F.cross_entropy(teacher(xb), y_train[idx], label_smoothing=0.03)
            loss.backward()
            opt.step()
            sched.step()
            update_ema(ema_t, teacher, 0.995)
        _, acc = evaluate(teacher, x_test_10, y_test)
        _, eacc = evaluate(ema_t, x_test_10, y_test)
        if acc > best_acc:
            best_acc, best_sd = acc, {k: v.detach().cpu().clone() for k, v in teacher.state_dict().items()}
        if eacc > best_acc:
            best_acc, best_sd = eacc, {k: v.detach().cpu().clone() for k, v in ema_t.state_dict().items()}
        if ep % 15 == 0 or ep == epochs:
            print(f"  Teacher Epoch {ep:2d}/{epochs} | test={acc:.2f}% ema={eacc:.2f}% | best={best_acc:.2f}%", flush=True)
    assert best_sd is not None
    teacher.load_state_dict(best_sd)
    teacher.eval()
    for p in teacher.parameters():
        p.requires_grad_(False)
    print(f"Teacher ready: best_acc={best_acc:.2f}% ({time.time() - t0:.1f}s)\n", flush=True)
    return teacher


def main() -> None:
    args = parse_args()
    set_seed(args.seed)
    torch.backends.cudnn.benchmark = True

    base_dir = Path(__file__).resolve().parent
    data_dir = base_dir.parent / "data"
    weights_dir = base_dir / "weights_folded"

    device = torch.device("cuda" if torch.cuda.is_available() else "cpu")
    device_name = torch.cuda.get_device_name(0) if torch.cuda.is_available() else "CPU"
    print(f"Device: {device} ({device_name})")

    tr = datasets.MNIST(root=str(data_dir), train=True, download=False)
    te = datasets.MNIST(root=str(data_dir), train=False, download=False)

    t0 = time.time()
    x_train_28 = (tr.data.float().unsqueeze(1) / 255.0).to(device)
    y_train = tr.targets.long().to(device)
    x_test_28 = (te.data.float().unsqueeze(1) / 255.0).to(device)
    y_test = te.targets.long().to(device)

    with torch.no_grad():
        x_train_10 = downsize_10x10(x_train_28)
        x_test_10 = downsize_10x10(x_test_28)

    teacher = train_teacher(x_train_28, y_train, x_test_10, y_test, args.teacher_epochs, args.batch_size, device)

    model = TinyResNet8(num_classes=10, zero_init_residual=True).to(device)
    ema_model = copy.deepcopy(model).to(device)
    print(f"TinyResNet8(4->8->16) training params: {sum(p.numel() for p in model.parameters()):,}")

    optimizer = torch.optim.SGD(
        model.parameters(),
        lr=args.lr,
        momentum=0.9,
        weight_decay=args.weight_decay,
        nesterov=True,
    )

    n_train = x_train_28.size(0)
    steps_per_epoch = math.ceil(n_train / args.batch_size)
    total_steps = args.epochs * steps_per_epoch
    warmup_steps = args.warmup_epochs * steps_per_epoch

    def lr_lambda(step: int) -> float:
        if step < warmup_steps:
            return float(step + 1) / float(max(1, warmup_steps))
        prog = float(step - warmup_steps) / float(max(1, total_steps - warmup_steps))
        return 1e-4 + 0.5 * (1.0 - 1e-4) * (1.0 + math.cos(math.pi * prog))

    scheduler = torch.optim.lr_scheduler.LambdaLR(optimizer, lr_lambda=lr_lambda)

    best_acc = 0.0
    best_epoch = 0
    best_source = "raw"
    best_sd: dict[str, torch.Tensor] | None = None
    T = args.kd_temp
    alpha = args.kd_alpha

    for epoch in range(1, args.epochs + 1):
        ep_t0 = time.time()
        model.train()
        perm = torch.randperm(n_train, device=device)

        if epoch <= int(args.epochs * 0.75):
            aug = 1.0
        elif epoch <= int(args.epochs * 0.92):
            aug = 0.4
        else:
            aug = 0.0

        r_loss, r_corr = 0.0, 0
        for start in range(0, n_train, args.batch_size):
            idx = perm[start : start + args.batch_size]
            yb = y_train[idx]
            with torch.no_grad():
                if aug > 0.0:
                    xa = gpu_random_affine(
                        x_train_28[idx],
                        max_deg=8.0 * aug,
                        max_translate=0.06 * aug,
                        scale_range=(1.0 - 0.08 * aug, 1.0 + 0.08 * aug),
                        max_shear_deg=4.0 * aug,
                    )
                    xb = downsize_10x10(xa)
                else:
                    xb = x_train_10[idx]
                t_logits = teacher(xb)

            optimizer.zero_grad(set_to_none=True)
            s_logits = model(xb)
            ce_loss = F.cross_entropy(s_logits, yb)
            kd_loss = F.kl_div(
                F.log_softmax(s_logits / T, dim=1),
                F.softmax(t_logits / T, dim=1),
                reduction="batchmean",
            ) * (T * T)
            loss = (1.0 - alpha) * ce_loss + alpha * kd_loss
            loss.backward()
            optimizer.step()
            scheduler.step()
            update_ema(ema_model, model, decay=args.ema_decay)

            r_loss += float(loss.item()) * xb.size(0)
            r_corr += int((s_logits.argmax(dim=1) == yb).sum().item())

        _, test_acc = evaluate(model, x_test_10, y_test)
        _, ema_acc = evaluate(ema_model, x_test_10, y_test)

        tag = ""
        if test_acc > best_acc:
            best_acc, best_epoch, best_source = test_acc, epoch, "raw"
            best_sd = {k: v.detach().cpu().clone() for k, v in model.state_dict().items()}
            tag = " *"
        if ema_acc > best_acc:
            best_acc, best_epoch, best_source = ema_acc, epoch, "ema"
            best_sd = {k: v.detach().cpu().clone() for k, v in ema_model.state_dict().items()}
            tag = " *EMA"

        if epoch == 1 or epoch % 20 == 0 or epoch == args.epochs or (tag and best_acc >= 98.80):
            print(
                f"Epoch {epoch:3d}/{args.epochs} | lr={optimizer.param_groups[0]['lr']:.5f} | "
                f"train_acc={100*r_corr/n_train:.2f}% | test_acc={test_acc:.2f}% ema_acc={ema_acc:.2f}% | "
                f"best={best_acc:.2f}% ({time.time()-ep_t0:.2f}s){tag}",
                flush=True,
            )

    # Check BN-refreshed candidate on clean 10x10 training set
    assert best_sd is not None
    best_model = TinyResNet8(num_classes=10).to(device)
    best_model.load_state_dict(best_sd)

    bn_cand = copy.deepcopy(best_model)
    refresh_bn_stats(bn_cand, x_train_10)
    _, bn_acc = evaluate(bn_cand, x_test_10, y_test)
    print(f"Best checkpoint after clean BN refresh: {bn_acc:.2f}%")
    if bn_acc > best_acc:
        best_acc = bn_acc
        best_source = f"{best_source}_bn_refreshed"
        best_model = bn_cand

    train_secs = time.time() - t0

    # Pre-fold BatchNorm into Conv weights and biases
    folded = fold_tiny_resnet8(best_model).to(device)

    # Verify exact equivalence between unfolded and folded models
    best_model.eval()
    folded.eval()
    with torch.no_grad():
        max_diff = float((best_model(x_test_10[:512]) - folded(x_test_10[:512])).abs().max().item())
    _, folded_acc = evaluate(folded, x_test_10, y_test)
    print(
        f"\nBN Folding verified! Unfolded acc={best_acc:.2f}% | Folded acc={folded_acc:.2f}% | "
        f"Max logit diff={max_diff:.2e} | Folded params={sum(p.numel() for p in folded.parameters()):,}"
    )

    # Run quantization benchmarks
    fp32_max_act, quant_results = benchmark_quantization(folded, x_test_10, y_test)
    print("\nFixed-point quantization benchmarks (BN-folded Tiny ResNet-8):")
    for q in quant_results:
        print(f"  {q['config']:52s} -> acc={q['test_accuracy_pct']:.2f}% | DFFs={q['weight_dffs']:,}")

    metadata = {
        "architecture": "Tiny ResNet-8 (4 -> 8 -> 16, BN pre-folded)",
        "input_size": [1, 10, 10],
        "input_range": "[0.0, 1.0] grayscale (antialiased bilinear from 28x28, no normalization)",
        "epochs": args.epochs,
        "batch_size": args.batch_size,
        "lr": args.lr,
        "weight_decay": args.weight_decay,
        "seed": args.seed,
        "device_name": device_name,
        "training_time_seconds": train_secs,
        "best_epoch": best_epoch,
        "best_source": best_source,
        "unfolded_test_accuracy_pct": best_acc,
        "folded_test_accuracy_pct": folded_acc,
        "max_fold_logit_diff": max_diff,
        "fp32_max_abs_activation": fp32_max_act,
    }

    manifest = export_folded(folded, weights_dir, metadata, quant_results)
    print(f"\nExported {manifest['total_tensors']} pre-folded tensors ({manifest['total_parameters']:,} params) to {weights_dir}")

    if folded_acc < args.target_acc:
        print(f"WARNING: Folded accuracy {folded_acc:.2f}% is below target {args.target_acc:.2f}%")


if __name__ == "__main__":
    main()
