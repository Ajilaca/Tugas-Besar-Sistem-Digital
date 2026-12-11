# 10x10 Binary MNIST Samples (3 per Digit)

Contains **30 test samples** (3 samples for each digit `0`–`9`) preprocessed identically to the binary ResNet-32 model (`0` = black if original pixel == 0, `1` = white if original pixel > 0, nearest-neighbor `10x10`).

## Folder Layout

- `images/digit_<d>_sample_<k>.png` — Exact `10x10` grayscale PNG (`0` = black, `255` = white) for each digit `0..9` and sample `0..2`.
- `samples_overview.png` — Upscaled visual contact sheet (16x nearest-neighbor with pixel grid) of all 30 samples.
- `values/digit_<d>_sample_<k>.txt` — `10x10` matrix of `0` and `1` values (10 lines, space-separated).
- `all_samples.txt` — All 30 samples in human-readable `0`/`1` matrix format plus 100-bit flattened strings.
- `all_samples.json` — Machine-readable JSON containing every sample's `10x10` matrix, 100-bit string, MNIST test index, and ResNet-32 prediction.

## Sample Index

| Sample | MNIST Test Index | True Digit | Predicted | Confidence | Image | Values |
|---|---:|---:|---:|---:|---|---|
| `digit_0_sample_0` | 3 | 0 | 0 | 98.20% | `images/digit_0_sample_0.png` | `values/digit_0_sample_0.txt` |
| `digit_0_sample_1` | 10 | 0 | 0 | 98.29% | `images/digit_0_sample_1.png` | `values/digit_0_sample_1.txt` |
| `digit_0_sample_2` | 13 | 0 | 0 | 98.26% | `images/digit_0_sample_2.png` | `values/digit_0_sample_2.txt` |
| `digit_1_sample_0` | 2 | 1 | 1 | 98.16% | `images/digit_1_sample_0.png` | `values/digit_1_sample_0.txt` |
| `digit_1_sample_1` | 5 | 1 | 1 | 97.92% | `images/digit_1_sample_1.png` | `values/digit_1_sample_1.txt` |
| `digit_1_sample_2` | 14 | 1 | 1 | 93.05% | `images/digit_1_sample_2.png` | `values/digit_1_sample_2.txt` |
| `digit_2_sample_0` | 1 | 2 | 2 | 98.29% | `images/digit_2_sample_0.png` | `values/digit_2_sample_0.txt` |
| `digit_2_sample_1` | 35 | 2 | 2 | 98.42% | `images/digit_2_sample_1.png` | `values/digit_2_sample_1.txt` |
| `digit_2_sample_2` | 38 | 2 | 2 | 97.66% | `images/digit_2_sample_2.png` | `values/digit_2_sample_2.txt` |
| `digit_3_sample_0` | 18 | 3 | 3 | 97.56% | `images/digit_3_sample_0.png` | `values/digit_3_sample_0.txt` |
| `digit_3_sample_1` | 30 | 3 | 3 | 97.67% | `images/digit_3_sample_1.png` | `values/digit_3_sample_1.txt` |
| `digit_3_sample_2` | 32 | 3 | 3 | 98.15% | `images/digit_3_sample_2.png` | `values/digit_3_sample_2.txt` |
| `digit_4_sample_0` | 4 | 4 | 4 | 98.37% | `images/digit_4_sample_0.png` | `values/digit_4_sample_0.txt` |
| `digit_4_sample_1` | 6 | 4 | 4 | 97.36% | `images/digit_4_sample_1.png` | `values/digit_4_sample_1.txt` |
| `digit_4_sample_2` | 19 | 4 | 4 | 98.05% | `images/digit_4_sample_2.png` | `values/digit_4_sample_2.txt` |
| `digit_5_sample_0` | 8 | 5 | 5 | 90.82% | `images/digit_5_sample_0.png` | `values/digit_5_sample_0.txt` |
| `digit_5_sample_1` | 15 | 5 | 5 | 97.84% | `images/digit_5_sample_1.png` | `values/digit_5_sample_1.txt` |
| `digit_5_sample_2` | 23 | 5 | 5 | 98.00% | `images/digit_5_sample_2.png` | `values/digit_5_sample_2.txt` |
| `digit_6_sample_0` | 11 | 6 | 6 | 98.20% | `images/digit_6_sample_0.png` | `values/digit_6_sample_0.txt` |
| `digit_6_sample_1` | 21 | 6 | 6 | 72.32% | `images/digit_6_sample_1.png` | `values/digit_6_sample_1.txt` |
| `digit_6_sample_2` | 22 | 6 | 6 | 98.25% | `images/digit_6_sample_2.png` | `values/digit_6_sample_2.txt` |
| `digit_7_sample_0` | 0 | 7 | 7 | 98.11% | `images/digit_7_sample_0.png` | `values/digit_7_sample_0.txt` |
| `digit_7_sample_1` | 17 | 7 | 7 | 98.13% | `images/digit_7_sample_1.png` | `values/digit_7_sample_1.txt` |
| `digit_7_sample_2` | 26 | 7 | 7 | 98.36% | `images/digit_7_sample_2.png` | `values/digit_7_sample_2.txt` |
| `digit_8_sample_0` | 61 | 8 | 8 | 79.51% | `images/digit_8_sample_0.png` | `values/digit_8_sample_0.txt` |
| `digit_8_sample_1` | 84 | 8 | 8 | 98.24% | `images/digit_8_sample_1.png` | `values/digit_8_sample_1.txt` |
| `digit_8_sample_2` | 110 | 8 | 8 | 96.27% | `images/digit_8_sample_2.png` | `values/digit_8_sample_2.txt` |
| `digit_9_sample_0` | 7 | 9 | 9 | 97.68% | `images/digit_9_sample_0.png` | `values/digit_9_sample_0.txt` |
| `digit_9_sample_1` | 9 | 9 | 9 | 92.77% | `images/digit_9_sample_1.png` | `values/digit_9_sample_1.txt` |
| `digit_9_sample_2` | 12 | 9 | 9 | 97.96% | `images/digit_9_sample_2.png` | `values/digit_9_sample_2.txt` |
