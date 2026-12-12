"""
Generate:
  1. Offline `fc.weight / 9` weights so Global Average Pooling (3x3) on FPGA
     is simply a 9-element sum (no divide-by-9 hardware).
  2. Ready-to-use uniform 12-bit signed Q5.7 fixed-point integer exports
     (decimal, 3-digit hex, and 12-bit two's-complement binary) for Quartus.
"""

from __future__ import annotations

import json
from pathlib import Path

import numpy as np
import torch
import torch.nn.functional as F
from torchvision import datasets


def to_q57_int(arr: np.ndarray) -> np.ndarray:
    """Convert float32 array to 12-bit signed two's-complement Q5.7 integers in [-2048, +2047]."""
    return np.clip(np.rint(arr * 128.0), -2048, 2047).astype(np.int16)


def int12_to_hex(val: int) -> str:
    return f"{val & 0xFFF:03X}"


def int12_to_bin(val: int) -> str:
    return f"{val & 0xFFF:012b}"


def main() -> None:
    base_dir = Path(__file__).resolve().parent
    folded_dir = base_dir / "weights_folded"
    q57_dir = base_dir / "weights_q57"
    q57_dir.mkdir(parents=True, exist_ok=True)
    (q57_dir / "layers").mkdir(parents=True, exist_ok=True)

    npz = np.load(folded_dir / "tiny_resnet8_folded.npz")
    gap_sum_dict: dict[str, np.ndarray] = {}

    for k in npz.files:
        arr = npz[k].astype(np.float32)
        if k == "fc.weight":
            arr = (arr / 9.0).astype(np.float32)
        gap_sum_dict[k] = arr

    # Save float32 fc.weight / 9 alongside existing folded weights
    np.save(folded_dir / "layers" / "fc_div9__weight.npy", gap_sum_dict["fc.weight"])
    np.savetxt(folded_dir / "layers" / "fc_div9__weight.csv", gap_sum_dict["fc.weight"].reshape(-1), fmt="%.8f")
    np.savez_compressed(folded_dir / "tiny_resnet8_folded_gap_sum.npz", **gap_sum_dict)

    # Also update fc.weight in a clean Q5.7 integer export (all 20 tensors, with fc.weight already / 9)
    q57_npz: dict[str, np.ndarray] = {}
    summary: list[dict] = []

    for k, arr in gap_sum_dict.items():
        q_int = to_q57_int(arr)
        q57_npz[k] = q_int
        safe = k.replace(".", "__")
        flat = q_int.reshape(-1).tolist()

        np.save(q57_dir / "layers" / f"{safe}_q57.npy", q_int)
        (q57_dir / "layers" / f"{safe}_q57_dec.txt").write_text(
            "\n".join(str(v) for v in flat) + "\n", encoding="utf-8"
        )
        (q57_dir / "layers" / f"{safe}_q57_hex.txt").write_text(
            "\n".join(int12_to_hex(v) for v in flat) + "\n", encoding="utf-8"
        )
        (q57_dir / "layers" / f"{safe}_q57_bin.txt").write_text(
            "\n".join(int12_to_bin(v) for v in flat) + "\n", encoding="utf-8"
        )

        summary.append(
            {
                "key": k,
                "note": "divided by 9 offline (GAP = 9-element sum)" if k == "fc.weight" else "BN-folded",
                "shape": list(arr.shape),
                "num_elements": int(arr.size),
                "float_min": float(arr.min()),
                "float_max": float(arr.max()),
                "q57_int_min": int(q_int.min()),
                "q57_int_max": int(q_int.max()),
                "files": {
                    "npy": f"layers/{safe}_q57.npy",
                    "dec": f"layers/{safe}_q57_dec.txt",
                    "hex": f"layers/{safe}_q57_hex.txt",
                    "bin": f"layers/{safe}_q57_bin.txt",
                },
            }
        )

    np.savez_compressed(q57_dir / "tiny_resnet8_q57_gap_sum.npz", **q57_npz)

    # Exact bit-accurate integer hardware verification on all 10,000 MNIST test images!
    te = datasets.MNIST(root=str(base_dir.parent / "data"), train=False, download=False)
    x_f = F.interpolate(te.data.float().unsqueeze(1) / 255.0, (10, 10), mode="bilinear", align_corners=False, antialias=True)
    # 8-bit pixel [0..255] mapped to Q5.7 integer [0..128]
    x_q = torch.clamp(torch.round((torch.round(x_f * 255.0) / 255.0) * 128.0), -2048, 2047).to(torch.int64)
    y = te.targets.long()

    def conv_q57(inp: torch.Tensor, w_np: np.ndarray, b_np: np.ndarray, stride: int, pad: int, do_relu: bool) -> torch.Tensor:
        w = torch.from_numpy(w_np.astype(np.int64))
        b = torch.from_numpy(b_np.astype(np.int64))
        # Exact integer MAC in Q14.14 (28-bit signed)
        acc = F.conv2d(inp.double(), w.double(), stride=stride, padding=pad).round().to(torch.int64)
        acc = acc + (b.view(1, -1, 1, 1) << 7)
        # Round-to-nearest & arithmetic right-shift by 7 -> Q5.7
        out = (acc + 64) >> 7
        if do_relu:
            out = torch.clamp(out, min=0)
        return torch.clamp(out, -2048, 2047)

    with torch.no_grad():
        h = conv_q57(x_q, q57_npz["conv1.weight"], q57_npz["conv1.bias"], 1, 1, do_relu=True)
        for st, s in [("layer1", 1), ("layer2", 2), ("layer3", 2)]:
            o1 = conv_q57(h, q57_npz[f"{st}.conv1.weight"], q57_npz[f"{st}.conv1.bias"], s, 1, do_relu=True)
            o2 = conv_q57(o1, q57_npz[f"{st}.conv2.weight"], q57_npz[f"{st}.conv2.bias"], 1, 1, do_relu=False)
            sc = conv_q57(h, q57_npz[f"{st}.shortcut.weight"], q57_npz[f"{st}.shortcut.bias"], 2, 0, do_relu=False) if s == 2 else h
            h = torch.clamp(torch.clamp(o2 + sc, min=0), -2048, 2047)

        # GAP = pure 9-element sum in Q7.7 (no divide by 9!)
        sum9 = h.sum(dim=(2, 3))  # shape (10000, 16), max ~ 3672 (fits in 14-bit signed Q7.7)
        fc_w = torch.from_numpy(q57_npz["fc.weight"].astype(np.int64))
        fc_b = torch.from_numpy(q57_npz["fc.bias"].astype(np.int64))
        logits_acc = (sum9.double() @ fc_w.double().T).round().to(torch.int64) + (fc_b.view(1, -1) << 7)
        acc_bitexact = 100.0 * float((logits_acc.argmax(dim=1) == y).float().mean().item())
        max_sum9_int = int(sum9.abs().max().item())

    manifest = {
        "format": "Signed 12-bit Q5.7 (scale = 128 = 2^7, range [-2048..+2047] = [-16.0..+15.9921875])",
        "gap_mode": "9-element sum (fc.weight pre-divided by 9 offline)",
        "max_sum9_q77_int": max_sum9_int,
        "max_sum9_float": max_sum9_int / 128.0,
        "bit_exact_integer_test_accuracy_pct": round(acc_bitexact, 2),
        "total_parameters": int(sum(s["num_elements"] for s in summary)),
        "tensors": summary,
    }
    (q57_dir / "q57_manifest.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")

    print(
        f"Exported Q5.7 (GAP=sum9, fc.weight/9) to {q57_dir} | "
        f"Bit-exact integer test accuracy: {acc_bitexact:.2f}% | "
        f"max(sum9) int={max_sum9_int} ({max_sum9_int/128.0:.3f})"
    )


if __name__ == "__main__":
    main()
