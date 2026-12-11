"""
Export trained ResNet-32 weights into training/weights/ and generate complete
per-weight documentation (weights_manifest.json and WEIGHTS_EXPLANATION.md).
"""

from __future__ import annotations

import json
import math
from pathlib import Path
from typing import Any

import numpy as np
import torch
import torch.nn.functional as F
from torchvision import datasets

from model import build_resnet32


def _describe_tensor(key: str, shape: tuple[int, ...]) -> dict[str, Any]:
    """Return structured architectural location and explanation for any ResNet-32 state_dict key."""
    # Stem
    if key == "conv1.weight":
        return {
            "stage": "Stem (Input)",
            "block": "-",
            "layer_depth": "Layer 1 / 32",
            "module_type": "Conv2d (3x3, stride=1, pad=1, no bias)",
            "input_shape": "(1, 10, 10)",
            "output_shape": "(16, 10, 10)",
            "role": (
                "Initial 3x3 stem convolution filters extracting 16 low-level spatial features "
                "(edges, strokes, curves) directly from the 10x10 binary black-and-white {0, 1} MNIST input. "
                "Tensor layout: [out_channels=16, in_channels=1, kH=3, kW=3]."
            ),
        }
    if key.startswith("bn1."):
        param = key.split(".")[1]
        return {
            "stage": "Stem (Input)",
            "block": "-",
            "layer_depth": "After Layer 1 (conv1)",
            "module_type": "BatchNorm2d (16 channels)",
            "input_shape": "(16, 10, 10)",
            "output_shape": "(16, 10, 10)",
            "role": _bn_param_role(param, "stem conv1 output", 16),
        }

    # Classification head
    if key == "fc.weight":
        return {
            "stage": "Head (Classifier)",
            "block": "-",
            "layer_depth": "Layer 32 / 32",
            "module_type": "Linear (64 -> 10)",
            "input_shape": "(64,)",
            "output_shape": "(10,)",
            "role": (
                "Final fully-connected classifier weight matrix mapping the 64-dimensional "
                "Global Average Pooled feature vector to 10 digit class logits (digits 0-9). "
                "Tensor layout: [num_classes=10, in_features=64]."
            ),
        }
    if key == "fc.bias":
        return {
            "stage": "Head (Classifier)",
            "block": "-",
            "layer_depth": "Layer 32 / 32",
            "module_type": "Linear (64 -> 10)",
            "input_shape": "(64,)",
            "output_shape": "(10,)",
            "role": (
                "Final fully-connected classifier bias vector (10 values, one additive offset per digit class 0-9)."
            ),
        }

    # Residual stages: layer1, layer2, layer3
    parts = key.split(".")
    stage_name = parts[0]  # layer1, layer2, layer3
    block_idx = int(parts[1])  # 0..4
    sub = parts[2]  # conv1, bn1, conv2, bn2, shortcut

    stage_num = int(stage_name.replace("layer", ""))
    stage_cfg = {
        1: {"in_c": 16, "out_c": 16, "in_hw": 10, "out_hw": 10, "base_layer": 2},
        2: {"in_c": 16, "out_c": 32, "in_hw": 10, "out_hw": 5, "base_layer": 12},
        3: {"in_c": 32, "out_c": 64, "in_hw": 5, "out_hw": 3, "base_layer": 22},
    }[stage_num]

    is_downsample = stage_num in (2, 3) and block_idx == 0
    block_in_c = stage_cfg["in_c"] if is_downsample else stage_cfg["out_c"]
    block_out_c = stage_cfg["out_c"]
    block_in_hw = stage_cfg["in_hw"] if is_downsample else stage_cfg["out_hw"]
    block_out_hw = stage_cfg["out_hw"]
    stride = 2 if is_downsample else 1

    conv1_depth = stage_cfg["base_layer"] + 2 * block_idx
    conv2_depth = conv1_depth + 1
    stage_label = f"Stage {stage_num} ({stage_name})"
    block_label = f"Block {block_idx} / 4" + (" (Downsample)" if is_downsample else " (Identity)")

    if sub == "conv1":
        return {
            "stage": stage_label,
            "block": block_label,
            "layer_depth": f"Layer {conv1_depth} / 32",
            "module_type": f"Conv2d (3x3, stride={stride}, pad=1, no bias)",
            "input_shape": f"({block_in_c}, {block_in_hw}, {block_in_hw})",
            "output_shape": f"({block_out_c}, {block_out_hw}, {block_out_hw})",
            "role": (
                f"First 3x3 convolution of {stage_name} Block {block_idx}. "
                + (
                    f"Performs spatial downsampling (stride=2: {block_in_hw}x{block_in_hw} -> {block_out_hw}x{block_out_hw}) "
                    f"and doubles channels ({block_in_c} -> {block_out_c}). "
                    if is_downsample
                    else f"Extracts residual features at {block_out_hw}x{block_out_hw} keeping {block_out_c} channels. "
                )
                + f"Tensor layout: [out_c={shape[0]}, in_c={shape[1]}, kH={shape[2]}, kW={shape[3]}]."
            ),
        }
    if sub == "bn1":
        param = parts[3]
        return {
            "stage": stage_label,
            "block": block_label,
            "layer_depth": f"After Layer {conv1_depth} ({stage_name}.{block_idx}.conv1)",
            "module_type": f"BatchNorm2d ({block_out_c} channels)",
            "input_shape": f"({block_out_c}, {block_out_hw}, {block_out_hw})",
            "output_shape": f"({block_out_c}, {block_out_hw}, {block_out_hw})",
            "role": _bn_param_role(param, f"{stage_name}.{block_idx}.conv1 output (before inner ReLU)", block_out_c),
        }
    if sub == "conv2":
        return {
            "stage": stage_label,
            "block": block_label,
            "layer_depth": f"Layer {conv2_depth} / 32",
            "module_type": "Conv2d (3x3, stride=1, pad=1, no bias)",
            "input_shape": f"({block_out_c}, {block_out_hw}, {block_out_hw})",
            "output_shape": f"({block_out_c}, {block_out_hw}, {block_out_hw})",
            "role": (
                f"Second 3x3 convolution of {stage_name} Block {block_idx}. Produces the residual "
                f"correction map F(x) before BN2 and skip-connection addition (+ shortcut(x)). "
                f"Tensor layout: [out_c={shape[0]}, in_c={shape[1]}, kH={shape[2]}, kW={shape[3]}]."
            ),
        }
    if sub == "bn2":
        param = parts[3]
        return {
            "stage": stage_label,
            "block": block_label,
            "layer_depth": f"After Layer {conv2_depth} ({stage_name}.{block_idx}.conv2)",
            "module_type": f"BatchNorm2d ({block_out_c} channels)",
            "input_shape": f"({block_out_c}, {block_out_hw}, {block_out_hw})",
            "output_shape": f"({block_out_c}, {block_out_hw}, {block_out_hw})",
            "role": _bn_param_role(
                param,
                f"{stage_name}.{block_idx}.conv2 output (immediately before residual addition + post-add ReLU)",
                block_out_c,
            ),
        }
    if sub == "shortcut":
        idx = parts[3]  # "0" (1x1 conv) or "1" (bn)
        if idx == "0":
            return {
                "stage": stage_label,
                "block": block_label,
                "layer_depth": f"Projection Shortcut for Layers {conv1_depth}-{conv2_depth}",
                "module_type": "Conv2d (1x1, stride=2, pad=0, no bias)",
                "input_shape": f"({block_in_c}, {block_in_hw}, {block_in_hw})",
                "output_shape": f"({block_out_c}, {block_out_hw}, {block_out_hw})",
                "role": (
                    f"1x1 projection shortcut (Option B) on the skip connection of {stage_name} Block 0. "
                    f"Aligns both spatial size ({block_in_hw}x{block_in_hw} -> {block_out_hw}x{block_out_hw}, stride=2) "
                    f"and channel count ({block_in_c} -> {block_out_c}) so the identity branch can be added elementwise "
                    f"to bn2(conv2(...)). Tensor layout: [out_c={shape[0]}, in_c={shape[1]}, 1, 1]."
                ),
            }
        if idx == "1":
            param = parts[4]
            return {
                "stage": stage_label,
                "block": block_label,
                "layer_depth": f"Projection Shortcut BN for Layers {conv1_depth}-{conv2_depth}",
                "module_type": f"BatchNorm2d ({block_out_c} channels)",
                "input_shape": f"({block_out_c}, {block_out_hw}, {block_out_hw})",
                "output_shape": f"({block_out_c}, {block_out_hw}, {block_out_hw})",
                "role": _bn_param_role(
                    param,
                    f"{stage_name}.0 1x1 projection shortcut output (before elementwise addition with main branch)",
                    block_out_c,
                ),
            }

    raise ValueError(f"Unexpected state_dict key: {key}")


def _bn_param_role(param: str, target: str, channels: int) -> str:
    if param == "weight":
        return (
            f"BatchNorm learnable scale parameter (gamma, {channels} channels) applied to {target}: "
            "y = gamma * (x - running_mean) / sqrt(running_var + 1e-5) + beta."
        )
    if param == "bias":
        return (
            f"BatchNorm learnable shift parameter (beta, {channels} channels) added after scaling {target}."
        )
    if param == "running_mean":
        return (
            f"BatchNorm inference running mean (mu, {channels} channels) accumulated during training for {target}."
        )
    if param == "running_var":
        return (
            f"BatchNorm inference running variance (sigma^2, {channels} channels) accumulated during training for {target}."
        )
    if param == "num_batches_tracked":
        return f"Training step counter buffer for BatchNorm on {target} (unused during inference)."
    raise ValueError(f"Unknown BN parameter: {param}")


def export_all_weights(
    checkpoint_path: Path,
    weights_dir: Path,
    data_dir: Path | None = None,
    verify: bool = True,
) -> dict[str, Any]:
    """Export .npz, per-tensor .npy files, weights_manifest.json, and WEIGHTS_EXPLANATION.md."""
    weights_dir.mkdir(parents=True, exist_ok=True)
    layers_dir = weights_dir / "layers"
    layers_dir.mkdir(parents=True, exist_ok=True)

    ckpt = torch.load(checkpoint_path, map_location="cpu", weights_only=False)
    state_dict: dict[str, torch.Tensor] = ckpt["state_dict"]
    meta: dict[str, Any] = ckpt.get("metadata", {})

    npz_dict: dict[str, np.ndarray] = {}
    manifest_entries: list[dict[str, Any]] = []
    total_trainable_params = 0
    total_bn_buffer_elements = 0

    for key, tensor in state_dict.items():
        if key.endswith("num_batches_tracked"):
            continue  # Training-only counter, not needed for inference

        arr = tensor.detach().cpu().numpy().astype(np.float32)
        safe_filename = f"{key.replace('.', '__')}.npy"
        np.save(layers_dir / safe_filename, arr)
        npz_dict[key] = arr

        is_buffer = key.endswith("running_mean") or key.endswith("running_var")
        num_el = int(arr.size)
        if is_buffer:
            total_bn_buffer_elements += num_el
        else:
            total_trainable_params += num_el

        info = _describe_tensor(key, tuple(arr.shape))
        manifest_entries.append(
            {
                "key": key,
                "file": f"layers/{safe_filename}",
                "category": "bn_inference_buffer" if is_buffer else "trainable_parameter",
                "shape": list(arr.shape),
                "num_elements": num_el,
                "dtype": str(arr.dtype),
                "min": float(np.min(arr)),
                "max": float(np.max(arr)),
                "mean": float(np.mean(arr)),
                "std": float(np.std(arr)),
                **info,
            }
        )

    npz_path = weights_dir / "resnet32_mnist10x10.npz"
    np.savez_compressed(npz_path, **npz_dict)

    verified_acc = None
    if verify and data_dir is not None:
        verified_acc = verify_exported_npz(
            npz_path=npz_path,
            data_dir=data_dir,
            mean=float(meta["normalization"]["mean"]),
            std=float(meta["normalization"]["std"]),
        )

    manifest = {
        "model": "ResNet-32 (6n+2, n=5, Option B 1x1 projection shortcuts)",
        "dataset": "MNIST downsized to 10x10 binary black-and-white (0 if pixel == 0 else 1, nearest)",
        "input_shape": [1, 10, 10],
        "num_classes": 10,
        "total_exported_tensors": len(manifest_entries),
        "total_trainable_parameters": total_trainable_params,
        "total_bn_inference_buffer_elements": total_bn_buffer_elements,
        "total_inference_floats": total_trainable_params + total_bn_buffer_elements,
        "verified_npz_test_accuracy_pct": verified_acc,
        "training_metadata": meta,
        "tensors": manifest_entries,
    }

    manifest_path = weights_dir / "weights_manifest.json"
    manifest_path.write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")

    md_path = weights_dir / "WEIGHTS_EXPLANATION.md"
    md_path.write_text(_render_markdown(manifest), encoding="utf-8")

    return manifest


def verify_exported_npz(npz_path: Path, data_dir: Path, mean: float, std: float) -> float:
    """Reload weights purely from resnet32_mnist10x10.npz and verify test accuracy on 10x10 MNIST."""
    device = torch.device("cuda" if torch.cuda.is_available() else "cpu")
    model = build_resnet32(num_classes=10, zero_init_residual=False)

    data = np.load(npz_path)
    new_sd = model.state_dict()
    for key in data.files:
        new_sd[key] = torch.from_numpy(data[key])
    model.load_state_dict(new_sd, strict=True)
    model.to(device)
    model.eval()

    test_ds = datasets.MNIST(root=str(data_dir), train=False, download=False)
    x_test = (test_ds.data.unsqueeze(1) > 0).float()  # (10000, 1, 28, 28) in {0.0, 1.0}
    y_test = test_ds.targets.long()

    with torch.no_grad():
        x_10 = F.interpolate(x_test, size=(10, 10), mode="nearest")
        x_10 = (x_10 - mean) / std
        correct = 0
        batch_size = 512
        for i in range(0, len(x_10), batch_size):
            xb = x_10[i : i + batch_size].to(device)
            yb = y_test[i : i + batch_size].to(device)
            preds = model(xb).argmax(dim=1)
            correct += int((preds == yb).sum().item())

    return 100.0 * correct / len(y_test)


def _render_markdown(manifest: dict[str, Any]) -> str:
    meta = manifest.get("training_metadata", {})
    norm = meta.get("normalization", {})
    verified_acc = manifest.get("verified_npz_test_accuracy_pct")
    best_acc = meta.get("best_test_accuracy_pct")
    train_secs = meta.get("training_time_seconds")

    lines: list[str] = []
    lines.append("# ResNet-32 (10x10 MNIST) — Weights & Architecture Mapping")
    lines.append("")
    lines.append(
        "This document explains **every exported weight and BatchNorm inference tensor** in "
        "`training/weights/`, showing its exact position in the **ResNet-32** architecture, "
        "its shape, parameter count, numerical range, and mathematical role."
    )
    lines.append("")
    lines.append("## 1. Model & Evaluation Summary")
    lines.append("")
    lines.append("| Property | Value |")
    lines.append("|---|---|")
    lines.append(f"| Architecture | `{manifest['model']}` |")
    lines.append("| Input Tensor | `(1, 10, 10)` binary black-and-white MNIST (`0` if pixel == 0, `1` if pixel > 0), downsized from `28x28` via nearest-neighbor |")
    if norm:
        lines.append(f"| Input Scaling | Raw binary `{{0.0, 1.0}}` (`mean={norm['mean']:.1f}, std={norm['std']:.1f}` — no floating-point input normalization required) |")
    lines.append(f"| Trainable Parameters | **{manifest['total_trainable_parameters']:,}** (`float32`) |")
    lines.append(f"| BatchNorm Inference Buffers (`running_mean`, `running_var`) | **{manifest['total_bn_inference_buffer_elements']:,}** (`float32`) |")
    lines.append(f"| Total Exported Inference Floats | **{manifest['total_inference_floats']:,}** ({manifest['total_exported_tensors']} tensors) |")
    if best_acc is not None:
        lines.append(f"| Best Test Accuracy (10,000 test images) | **{best_acc:.2f}%** ({meta.get('best_source', 'model')}, epoch {meta.get('best_epoch', '-')}) |")
    if verified_acc is not None:
        lines.append(f"| Reloaded `.npz` Verified Test Accuracy | **{verified_acc:.2f}%** |")
    if train_secs is not None:
        lines.append(f"| Total Training Time | `{train_secs:.1f}s` ({train_secs / 60.0:.2f} min) on `{meta.get('device_name', 'GPU')}` |")
    lines.append("")

    lines.append("## 2. Saved Weight Files")
    lines.append("")
    lines.append("- `resnet32_mnist10x10.pth` — Full PyTorch checkpoint (`state_dict` + preprocessing/training metadata).")
    lines.append("- `resnet32_mnist10x10.npz` — Compressed NumPy archive containing all 167 float32 inference tensors keyed by exact PyTorch parameter name.")
    lines.append("- `layers/<key>.npy` — Individual `.npy` files for every single weight and BatchNorm tensor (dots replaced by `__`, e.g. `layer2__0__shortcut__0__weight.npy`).")
    lines.append("- `weights_manifest.json` — Machine-readable metadata (shape, stats, stage, layer depth, input/output shapes, description) for all 167 tensors.")
    lines.append("")

    lines.append("## 3. ResNet-32 Architecture Flow for 10x10 MNIST")
    lines.append("")
    lines.append(
        "ResNet-32 uses depth $6n + 2$ with $n = 5$: **1 stem conv + (5 + 5 + 5) blocks x 2 convs + 1 FC head = 32 main-path weighted layers**, "
        "plus **2 projection shortcut 1x1 convs** (`layer2.0.shortcut.0` and `layer3.0.shortcut.0`) to match channels and stride during downsampling."
    )
    lines.append("")
    lines.append("```text")
    lines.append("Input (1 x 10 x 10)")
    lines.append("  │")
    lines.append("  ▼  [Layer 1]   conv1 (3x3, 1->16, s=1, p=1) -> bn1 -> ReLU       => (16 x 10 x 10)")
    lines.append("  │")
    lines.append("  ▼  [Stage 1]   layer1.0 .. layer1.4  (5 BasicBlocks, 16->16, s=1)")
    lines.append("  │              Layers 2..11 (10 convs, identity shortcuts)      => (16 x 10 x 10)")
    lines.append("  │")
    lines.append("  ▼  [Stage 2]   layer2.0 (16->32, s=2 + 1x1 proj shortcut)       => (32 x 5 x 5)")
    lines.append("  │              layer2.1 .. layer2.4 (4 BasicBlocks, 32->32, s=1)")
    lines.append("  │              Layers 12..21 (10 convs + 1 proj shortcut)       => (32 x 5 x 5)")
    lines.append("  │")
    lines.append("  ▼  [Stage 3]   layer3.0 (32->64, s=2 + 1x1 proj shortcut)       => (64 x 3 x 3)")
    lines.append("  │              layer3.1 .. layer3.4 (4 BasicBlocks, 64->64, s=1)")
    lines.append("  │              Layers 22..31 (10 convs + 1 proj shortcut)       => (64 x 3 x 3)")
    lines.append("  │")
    lines.append("  ▼  [AvgPool]   Global Average Pooling over 3x3                  => (64,)")
    lines.append("  │")
    lines.append("  ▼  [Layer 32]  fc (Linear 64->10 + bias)                        => (10,) logits [0..9]")
    lines.append("```")
    lines.append("")

    lines.append("## 4. Parameter Types & Inference Equations")
    lines.append("")
    lines.append("Every exported tensor belongs to one of four component types:")
    lines.append("")
    lines.append("1. **Convolution Kernels (`*.conv1.weight`, `*.conv2.weight`, `conv1.weight`)**")
    lines.append("   - Shape `[C_out, C_in, 3, 3]`, no bias (absorbed by the immediately following BatchNorm).")
    lines.append("2. **Projection Shortcut Kernels (`layer2.0.shortcut.0.weight`, `layer3.0.shortcut.0.weight`)**")
    lines.append("   - Shape `[C_out, C_in, 1, 1]`, stride 2, no bias. Projects the skip-connection tensor `x` to match the halved spatial map and doubled channel count.")
    lines.append("3. **Batch Normalization (`*.bn1.*`, `*.bn2.*`, `bn1.*`, `*.shortcut.1.*`)**")
    lines.append("   - Each BN layer exports 4 vectors of length `C_out`: `weight` ($\\gamma$), `bias` ($\\beta$), `running_mean` ($\\mu$), and `running_var` ($\\sigma^2$).")
    lines.append("   - At inference time, per channel $c$: $y_c = \\gamma_c \\frac{x_c - \\mu_c}{\\sqrt{\\sigma_c^2 + 10^{-5}}} + \\beta_c$.")
    lines.append("   - *Hardware/FPGA note:* Since every Conv is followed directly by a BN, you can algebraically fold BN into Conv weights and bias for inference:")
    lines.append("     $W'_c = W_c \\cdot \\frac{\\gamma_c}{\\sqrt{\\sigma_c^2 + 10^{-5}}}$ and $b'_c = \\beta_c - \\mu_c \\cdot \\frac{\\gamma_c}{\\sqrt{\\sigma_c^2 + 10^{-5}}}$.")
    lines.append("4. **Fully-Connected Classifier (`fc.weight`, `fc.bias`)**")
    lines.append("   - `fc.weight` has shape `[10, 64]` and `fc.bias` has shape `[10]`. Computes $\\text{logits} = W x + b$, and predicted digit is $\\arg\\max_k \\text{logits}_k$.")
    lines.append("")

    # Stage summary table
    lines.append("## 5. Parameter Breakdown by Stage")
    lines.append("")
    stage_totals: dict[str, dict[str, int]] = {}
    for t in manifest["tensors"]:
        s = t["stage"]
        if s not in stage_totals:
            stage_totals[s] = {"tensors": 0, "trainable": 0, "buffers": 0}
        stage_totals[s]["tensors"] += 1
        if t["category"] == "trainable_parameter":
            stage_totals[s]["trainable"] += t["num_elements"]
        else:
            stage_totals[s]["buffers"] += t["num_elements"]

    lines.append("| Stage | Exported Tensors | Trainable Params | BN Buffers | Total Floats |")
    lines.append("|---|---:|---:|---:|---:|")
    for s, vals in stage_totals.items():
        tot = vals["trainable"] + vals["buffers"]
        lines.append(f"| {s} | {vals['tensors']} | {vals['trainable']:,} | {vals['buffers']:,} | {tot:,} |")
    lines.append(
        f"| **Total** | **{manifest['total_exported_tensors']}** | "
        f"**{manifest['total_trainable_parameters']:,}** | "
        f"**{manifest['total_bn_inference_buffer_elements']:,}** | "
        f"**{manifest['total_inference_floats']:,}** |"
    )
    lines.append("")

    # Complete per-tensor table grouped by stage
    lines.append("## 6. Complete Tensor-by-Tensor Explanation (All 167 Exported Tensors)")
    lines.append("")
    lines.append(
        "Every weight and BatchNorm tensor saved under `training/weights/layers/` and inside "
        "`resnet32_mnist10x10.npz` / `.pth` is listed below in exact forward-pass order."
    )
    lines.append("")

    current_stage = None
    for idx, t in enumerate(manifest["tensors"], start=1):
        if t["stage"] != current_stage:
            current_stage = t["stage"]
            lines.append(f"### {current_stage}")
            lines.append("")
            lines.append("| # | Parameter Key | File (`layers/...`) | Layer Position | Shape | Elements | Range `[min, max]` | Mean ± Std | Role in ResNet-32 |")
            lines.append("|---:|---|---|---|---|---:|---|---|---|")

        shape_str = "x".join(str(d) for d in t["shape"])
        rng_str = f"`[{t['min']:+.4f}, {t['max']:+.4f}]`"
        stat_str = f"`{t['mean']:+.4f} ± {t['std']:.4f}`"
        file_name = t["file"].replace("layers/", "")
        lines.append(
            f"| {idx} | `{t['key']}` | `{file_name}` | {t['layer_depth']} ({t['block']}) | "
            f"`({shape_str})` | {t['num_elements']:,} | {rng_str} | {stat_str} | {t['role']} |"
        )
        # Blank line only when next stage changes
        next_stage = manifest["tensors"][idx]["stage"] if idx < len(manifest["tensors"]) else None
        if next_stage != current_stage:
            lines.append("")

    lines.append("## 7. Quick Python Loading Example")
    lines.append("")
    lines.append("```python")
    lines.append("import numpy as np")
    lines.append("import torch")
    lines.append("from model import build_resnet32")
    lines.append("")
    lines.append("# Option 1: Load full PyTorch model")
    lines.append("ckpt = torch.load('weights/resnet32_mnist10x10.pth', map_location='cpu', weights_only=False)")
    lines.append("model = build_resnet32()")
    lines.append("model.load_state_dict(ckpt['state_dict'])")
    lines.append("model.eval()")
    lines.append("")
    lines.append("# Option 2: Load any individual weight array via NumPy")
    lines.append("conv1_w = np.load('weights/layers/conv1__weight.npy')         # shape (16, 1, 3, 3)")
    lines.append("fc_w    = np.load('weights/layers/fc__weight.npy')            # shape (10, 64)")
    lines.append("all_w   = np.load('weights/resnet32_mnist10x10.npz')          # all 167 tensors")
    lines.append("```")
    lines.append("")

    return "\n".join(lines)


if __name__ == "__main__":
    base = Path(__file__).resolve().parent
    manifest = export_all_weights(
        checkpoint_path=base / "weights" / "resnet32_mnist10x10.pth",
        weights_dir=base / "weights",
        data_dir=base / "data",
        verify=True,
    )
    print(
        f"Exported {manifest['total_exported_tensors']} tensors "
        f"({manifest['total_trainable_parameters']:,} trainable params). "
        f"Verified NPZ test accuracy: {manifest['verified_npz_test_accuracy_pct']:.2f}%"
    )
