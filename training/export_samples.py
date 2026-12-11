"""
Export 3 samples per digit (0-9) from the 10x10 binary MNIST test set in both:
  1. Image format (exact 10x10 binary PNGs + an upscaled visual overview grid PNG)
  2. Values format (10x10 grids of 0s and 1s in .txt and consolidated .json/.txt)

Saved under training/samples/.
"""

from __future__ import annotations

import json
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw
import torch
import torch.nn.functional as F
from torchvision import datasets

from model import build_resnet32


def main() -> None:
    base_dir = Path(__file__).resolve().parent
    data_dir = base_dir / "data"
    weights_path = base_dir / "weights" / "resnet32_mnist10x10.pth"
    samples_dir = base_dir / "samples"
    images_dir = samples_dir / "images"
    values_dir = samples_dir / "values"

    images_dir.mkdir(parents=True, exist_ok=True)
    values_dir.mkdir(parents=True, exist_ok=True)

    # Load MNIST test set and apply exact binary 10x10 preprocessing
    test_ds = datasets.MNIST(root=str(data_dir), train=False, download=False)
    x_test_28 = (test_ds.data.unsqueeze(1) > 0).float()
    x_test_10 = F.interpolate(x_test_28, size=(10, 10), mode="nearest")  # (10000, 1, 10, 10) in {0.0, 1.0}
    y_test = test_ds.targets.long()

    # Load trained ResNet-32 to record model predictions on exported samples
    ckpt = torch.load(weights_path, map_location="cpu", weights_only=False)
    model = build_resnet32(num_classes=10, zero_init_residual=False)
    model.load_state_dict(ckpt["state_dict"])
    model.eval()

    with torch.no_grad():
        logits = model(x_test_10)
        probs = F.softmax(logits, dim=1)
        preds = logits.argmax(dim=1)

    samples_per_digit = 3
    records: list[dict] = []
    all_txt_lines: list[str] = [
        "# 10x10 Binary MNIST Test Samples (3 per digit, 30 total)",
        "# Pixel values: 0 = black (original pixel == 0), 1 = white (original pixel > 0)",
        "",
    ]

    # Build upscaled visual overview grid (10 rows = digits 0..9, 3 cols = samples 0..2)
    scale = 16  # each 10x10 image rendered at 160x160
    cell_w = 10 * scale
    cell_h = 10 * scale
    pad = 12
    label_w = 56
    header_h = 34
    grid_w = label_w + samples_per_digit * (cell_w + pad) + pad
    grid_h = header_h + 10 * (cell_h + pad) + pad
    overview = Image.new("RGB", (grid_w, grid_h), color=(32, 32, 36))
    draw = ImageDraw.Draw(overview)
    for k in range(samples_per_digit):
        cx = label_w + k * (cell_w + pad) + cell_w // 2 - 28
        draw.text((cx, 10), f"Sample {k}", fill=(230, 230, 230))

    for digit in range(10):
        # Select the first 3 test indices of this digit (preferring correctly classified ones)
        digit_indices = torch.where(y_test == digit)[0].tolist()
        chosen = [idx for idx in digit_indices if int(preds[idx].item()) == digit][:samples_per_digit]

        ry = header_h + digit * (cell_h + pad)
        draw.text((10, ry + cell_h // 2 - 6), f"Digit {digit}", fill=(240, 240, 240))

        for k, test_idx in enumerate(chosen):
            grid = x_test_10[test_idx, 0].to(torch.uint8).numpy()  # shape (10, 10), values in {0, 1}
            pred_label = int(preds[test_idx].item())
            conf = float(probs[test_idx, pred_label].item())

            stem = f"digit_{digit}_sample_{k}"

            # 1. Exact 10x10 binary PNG image (0 = black, 255 = white)
            img_arr = (grid * 255).astype(np.uint8)
            img = Image.fromarray(img_arr, mode="L")
            img_path = images_dir / f"{stem}.png"
            img.save(img_path)

            # Paste upscaled cell into overview image with subtle pixel grid lines
            rx = label_w + k * (cell_w + pad)
            up = img.convert("RGB").resize((cell_w, cell_h), resample=Image.Resampling.NEAREST)
            overview.paste(up, (rx, ry))
            for g in range(11):
                gx = rx + g * scale
                gy = ry + g * scale
                draw.line([(gx, ry), (gx, ry + cell_h)], fill=(65, 65, 72), width=1)
                draw.line([(rx, gy), (rx + cell_w, gy)], fill=(65, 65, 72), width=1)

            # 2. Values format (10x10 grid of 0s and 1s)
            rows_str = [" ".join(str(int(v)) for v in row) for row in grid]
            bitstring_100 = "".join(str(int(v)) for v in grid.flatten())
            val_path = values_dir / f"{stem}.txt"
            val_path.write_text("\n".join(rows_str) + "\n", encoding="utf-8")

            all_txt_lines.append(
                f"=== {stem} | mnist_test_idx={test_idx} | label={digit} | pred={pred_label} ({conf * 100:.2f}%) ==="
            )
            all_txt_lines.extend(rows_str)
            all_txt_lines.append(f"flat_100b: {bitstring_100}")
            all_txt_lines.append("")

            records.append(
                {
                    "name": stem,
                    "digit": digit,
                    "sample_index": k,
                    "mnist_test_index": int(test_idx),
                    "predicted_digit": pred_label,
                    "confidence": round(conf, 6),
                    "image_file": f"images/{stem}.png",
                    "values_file": f"values/{stem}.txt",
                    "bitstring_100": bitstring_100,
                    "matrix_10x10": grid.tolist(),
                }
            )

    overview.save(samples_dir / "samples_overview.png")
    (samples_dir / "all_samples.txt").write_text("\n".join(all_txt_lines) + "\n", encoding="utf-8")
    (samples_dir / "all_samples.json").write_text(
        json.dumps(
            {
                "description": "3 binary 10x10 MNIST test samples per digit (0-9), 30 samples total",
                "encoding": {"0": "black (original pixel == 0)", "1": "white (original pixel > 0)"},
                "samples": records,
            },
            indent=2,
        )
        + "\n",
        encoding="utf-8",
    )

    readme_lines = [
        "# 10x10 Binary MNIST Samples (3 per Digit)",
        "",
        "Contains **30 test samples** (3 samples for each digit `0`–`9`) preprocessed identically to the binary ResNet-32 model (`0` = black if original pixel == 0, `1` = white if original pixel > 0, nearest-neighbor `10x10`).",
        "",
        "## Folder Layout",
        "",
        "- `images/digit_<d>_sample_<k>.png` — Exact `10x10` grayscale PNG (`0` = black, `255` = white) for each digit `0..9` and sample `0..2`.",
        "- `samples_overview.png` — Upscaled visual contact sheet (16x nearest-neighbor with pixel grid) of all 30 samples.",
        "- `values/digit_<d>_sample_<k>.txt` — `10x10` matrix of `0` and `1` values (10 lines, space-separated).",
        "- `all_samples.txt` — All 30 samples in human-readable `0`/`1` matrix format plus 100-bit flattened strings.",
        "- `all_samples.json` — Machine-readable JSON containing every sample's `10x10` matrix, 100-bit string, MNIST test index, and ResNet-32 prediction.",
        "",
        "## Sample Index",
        "",
        "| Sample | MNIST Test Index | True Digit | Predicted | Confidence | Image | Values |",
        "|---|---:|---:|---:|---:|---|---|",
    ]
    for r in records:
        readme_lines.append(
            f"| `{r['name']}` | {r['mnist_test_index']} | {r['digit']} | {r['predicted_digit']} | "
            f"{r['confidence'] * 100:.2f}% | `{r['image_file']}` | `{r['values_file']}` |"
        )
    readme_lines.append("")
    (samples_dir / "README.md").write_text("\n".join(readme_lines), encoding="utf-8")

    print(f"Exported {len(records)} samples (3 per digit) to {samples_dir}")


if __name__ == "__main__":
    main()
