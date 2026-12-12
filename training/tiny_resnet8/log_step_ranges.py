"""
Log the exact min and max values (both Q5.7 / Q14.14 integers and real float equivalents)
at EVERY calculation step of the bit-exact Q5.7 Tiny ResNet-8 (GAP = sum9, fc.weight/9)
across all 10,000 MNIST test images.

Saves:
  - training/tiny_resnet8/weights_q57/layer_range_log.md
  - training/tiny_resnet8/weights_q57/layer_range_log.json
"""

from __future__ import annotations

import json
import math
from pathlib import Path

import numpy as np
import torch
import torch.nn.functional as F
from torchvision import datasets


def min_signed_bits(lo: int, hi: int) -> int:
    """Minimum two's-complement signed bit-width capable of holding [lo, hi]."""
    for bits in range(2, 65):
        if -(1 << (bits - 1)) <= lo and hi <= (1 << (bits - 1)) - 1:
            return bits
    return 64


def main() -> None:
    base_dir = Path(__file__).resolve().parent
    q57_dir = base_dir / "weights_q57"
    q57_npz = np.load(q57_dir / "tiny_resnet8_q57_gap_sum.npz")

    te = datasets.MNIST(root=str(base_dir.parent / "data"), train=False, download=False)
    x_f = F.interpolate(te.data.float().unsqueeze(1) / 255.0, (10, 10), mode="bilinear", align_corners=False, antialias=True)
    x_q = torch.clamp(torch.round((torch.round(x_f * 255.0) / 255.0) * 128.0), -2048, 2047).to(torch.int64)
    y = te.targets.long()

    steps: list[dict] = []

    def record_simple(name: str, q_fmt: str, scale: int, tensor: torch.Tensor, note: str) -> None:
        lo = int(tensor.min().item())
        hi = int(tensor.max().item())
        steps.append(
            {
                "step": name,
                "format": q_fmt,
                "scale": scale,
                "int_min": lo,
                "int_max": hi,
                "real_min": lo / scale,
                "real_max": hi / scale,
                "min_signed_bits": min_signed_bits(lo, hi),
                "note": note,
            }
        )

    def run_conv(
        name: str,
        inp: torch.Tensor,
        w_key: str,
        b_key: str,
        stride: int,
        pad: int,
        do_relu: bool,
    ) -> torch.Tensor:
        w = torch.from_numpy(q57_npz[w_key].astype(np.int64))
        b = torch.from_numpy(q57_npz[b_key].astype(np.int64))
        num_macs = int(w.shape[1] * w.shape[2] * w.shape[3])

        # 1. Single-product worst-case bounds from actual input & weight extrema
        in_lo, in_hi = int(inp.min().item()), int(inp.max().item())
        w_lo, w_hi = int(w.min().item()), int(w.max().item())
        corners = [in_lo * w_lo, in_lo * w_hi, in_hi * w_lo, in_hi * w_hi]
        prod_lo, prod_hi = min(corners), max(corners)
        steps.append(
            {
                "step": f"{name} :: single product (a*w)",
                "format": "Q?.14",
                "scale": 16384,
                "int_min": prod_lo,
                "int_max": prod_hi,
                "real_min": prod_lo / 16384.0,
                "real_max": prod_hi / 16384.0,
                "min_signed_bits": min_signed_bits(prod_lo, prod_hi),
                "note": f"12b x 12b product bounds (a in [{in_lo},{in_hi}], w in [{w_lo},{w_hi}])",
            }
        )

        # 2. Strict upper bound on ANY running partial sum: sum(|a| * |w|) + |b<<7|
        abs_sum = F.conv2d(inp.abs().double(), w.abs().double(), stride=stride, padding=pad).round().to(torch.int64)
        abs_sum = abs_sum + (b.abs().view(1, -1, 1, 1) << 7)
        abs_hi = int(abs_sum.max().item())
        steps.append(
            {
                "step": f"{name} :: worst partial sum bound",
                "format": "Q?.14",
                "scale": 16384,
                "int_min": -abs_hi,
                "int_max": abs_hi,
                "real_min": -abs_hi / 16384.0,
                "real_max": abs_hi / 16384.0,
                "min_signed_bits": min_signed_bits(-abs_hi, abs_hi),
                "note": f"Guaranteed bound on intermediate acc across all {num_macs} MACs (+bias)",
            }
        )

        # 3. Actual final accumulator before >> 7
        acc = F.conv2d(inp.double(), w.double(), stride=stride, padding=pad).round().to(torch.int64)
        acc = acc + (b.view(1, -1, 1, 1) << 7)
        record_simple(
            f"{name} :: final acc (before >>7)",
            "Q?.14",
            16384,
            acc,
            f"Final MAC accumulator after {num_macs} MACs + (bias<<7)",
        )

        # 4. After (acc + 64) >> 7 (before ReLU/clamp)
        shifted = (acc + 64) >> 7
        record_simple(
            f"{name} :: after (acc+64)>>7",
            "Q?.7",
            128,
            shifted,
            "Scaled back to 7 fractional bits (before ReLU/clamp)",
        )

        # 5. Stored output in Q5.7 flip-flop
        out = torch.clamp(shifted, min=0) if do_relu else shifted
        clamped_count = int(((out < -2048) | (out > 2047)).sum().item())
        out = torch.clamp(out, -2048, 2047)
        record_simple(
            f"{name} :: stored Q5.7 output",
            "Q5.7",
            128,
            out,
            f"{'ReLU + ' if do_relu else ''}clamp [-2048,2047] (clamped values: {clamped_count})",
        )
        return out

    with torch.no_grad():
        record_simple("input (10x10 grayscale)", "Q5.7", 128, x_q, "8-bit [0..255] mapped to Q5.7 [0..128]")

        h = run_conv("conv1", x_q, "conv1.weight", "conv1.bias", stride=1, pad=1, do_relu=True)

        for st, s in [("layer1", 1), ("layer2", 2), ("layer3", 2)]:
            o1 = run_conv(f"{st}.conv1", h, f"{st}.conv1.weight", f"{st}.conv1.bias", stride=s, pad=1, do_relu=True)
            o2 = run_conv(f"{st}.conv2", o1, f"{st}.conv2.weight", f"{st}.conv2.bias", stride=1, pad=1, do_relu=False)
            if s == 2:
                sc = run_conv(f"{st}.shortcut", h, f"{st}.shortcut.weight", f"{st}.shortcut.bias", stride=2, pad=0, do_relu=False)
            else:
                sc = h
            add_raw = o2 + sc
            record_simple(f"{st}.add (o2 + shortcut)", "Q?.7", 128, add_raw, "Residual elementwise addition before ReLU")
            h_relu = torch.clamp(add_raw, min=0)
            clamped_add = int((h_relu > 2047).sum().item())
            h = torch.clamp(h_relu, -2048, 2047)
            record_simple(f"{st}.out (ReLU + Q5.7)", "Q5.7", 128, h, f"Stored block output (clamped values: {clamped_add})")

        # GAP = 9-element sum
        sum9 = h.sum(dim=(2, 3))
        record_simple("gap_sum9 (sum of 3x3)", "Q7.7", 128, sum9, "Pure 9-element sum (no divide by 9); fits 14-bit signed Q7.7")

        # FC layer (with fc.weight pre-divided by 9)
        fc_w = torch.from_numpy(q57_npz["fc.weight"].astype(np.int64))
        fc_b = torch.from_numpy(q57_npz["fc.bias"].astype(np.int64))
        abs_fc = (sum9.abs().double() @ fc_w.abs().double().T).round().to(torch.int64) + (fc_b.abs().view(1, -1) << 7)
        abs_fc_hi = int(abs_fc.max().item())
        steps.append(
            {
                "step": "fc :: worst partial sum bound",
                "format": "Q?.14",
                "scale": 16384,
                "int_min": -abs_fc_hi,
                "int_max": abs_fc_hi,
                "real_min": -abs_fc_hi / 16384.0,
                "real_max": abs_fc_hi / 16384.0,
                "min_signed_bits": min_signed_bits(-abs_fc_hi, abs_fc_hi),
                "note": "Guaranteed bound on intermediate FC acc across all 16 MACs (+bias)",
            }
        )
        logits = (sum9.double() @ fc_w.double().T).round().to(torch.int64) + (fc_b.view(1, -1) << 7)
        record_simple("fc :: final logits acc", "Q?.14", 16384, logits, "Compare directly with argmax (no >>7 needed!)")
        acc = 100.0 * float((logits.argmax(dim=1) == y).float().mean().item())

    (q57_dir / "layer_range_log.json").write_text(
        json.dumps({"num_test_images": len(y), "bit_exact_accuracy_pct": round(acc, 2), "steps": steps}, indent=2) + "\n",
        encoding="utf-8",
    )

    md = [
        "# Bit-Exact Calculation Step Range Log (Tiny ResNet-8, Q5.7, GAP = sum9)",
        "",
        f"Measured across **all {len(y):,} MNIST test images** using bit-exact integer arithmetic (`fc.weight` pre-divided by 9). Verified test accuracy: **{acc:.2f}%**.",
        "",
        "- `Q5.7` scale = `128` (`2^7`), range `[-2048, +2047]` = `[-16.0, +15.9921875]`.",
        "- `Q?.14` scale = `16384` (`2^14`) for MAC products and accumulators (before `(acc + 64) >> 7`).",
        "- `Min Signed Bits` is the smallest two's-complement bit-width that holds `[int_min, int_max]` without overflow.",
        "",
        "| # | Calculation Step | Format | Int Min | Int Max | Real Min | Real Max | Min Signed Bits | Notes |",
        "|---:|---|---|---:|---:|---:|---:|---:|---|",
    ]
    for i, s in enumerate(steps, start=1):
        md.append(
            f"| {i} | `{s['step']}` | `{s['format']}` | `{s['int_min']:,}` | `{s['int_max']:,}` | "
            f"`{s['real_min']:+.4f}` | `{s['real_max']:+.4f}` | **{s['min_signed_bits']}b** | {s['note']} |"
        )
    md.append("")
    (q57_dir / "layer_range_log.md").write_text("\n".join(md), encoding="utf-8")

    # Print key summary to stdout
    max_acc_bits = max(s["min_signed_bits"] for s in steps if s["scale"] == 16384)
    print(f"Logged {len(steps)} calculation steps (acc={acc:.2f}%). Max observed/bounded Q?.14 bits needed: {max_acc_bits}b")
    for s in steps:
        if "worst partial sum" in s["step"] or "final acc" in s["step"] or "gap_sum9" in s["step"] or "logits" in s["step"] or "clamped values" in s["note"]:
            print(f"  {s['step']:40s} | real=[{s['real_min']:+8.3f}, {s['real_max']:+8.3f}] | int=[{s['int_min']:9d}, {s['int_max']:9d}] | {s['min_signed_bits']:2d}b")


if __name__ == "__main__":
    main()
