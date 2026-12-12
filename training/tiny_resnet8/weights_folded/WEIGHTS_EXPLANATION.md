# Tiny ResNet-8 (4 -> 8 -> 16) — Pre-Folded BatchNorm Weights & FPGA Quantization

All **9 BatchNorm layers** have been algebraically folded into their preceding Convolution weights and biases (`W' = W * gamma/sqrt(var+1e-5)`, `b' = beta - mean * gamma/sqrt(var+1e-5)`). No BatchNorm hardware is needed on the FPGA.

## 1. Summary

| Property | Value |
|---|---|
| Architecture | `Tiny ResNet-8 (4 -> 8 -> 16)`, 8 main-path layers + 2 `1x1` projection shortcuts |
| Input Tensor | `(1, 10, 10)` grayscale MNIST in `[0, 1]` (antialiased bilinear from `28x28`, **no input normalization needed**) |
| Total Pre-Folded Parameters | **5,058** (4,964 weights + 94 biases across **20 tensors**) |
| Weight Range `[min, max]` | `[-13.734071, +15.703613]` |
| Bias Range `[min, max]` | `[-0.490259, +2.492265]` |
| Peak Intermediate Activation | `10.5198` |
| Verified Folded FP32 Test Accuracy | **99.10%** (max logit diff vs unfolded: `5.35e-06`) |
| Training Time | `607.2s` (10.12 min) on `NVIDIA GeForce RTX 3050 Laptop GPU` |

## 2. Quantization Benchmark (DE10-Standard D Flip-Flop Budget: ~167,640 DFFs)

| Fixed-Point Format | Weight DFFs | % of DE10-Standard DFFs | Verified Test Acc | Peak |Act| |
|---|---:|---:|---:|---:|
| FP32 (reference) | — | — | **99.10%** | `10.520` |
| 8-bit W:Q5.3, 8-bit A:Q5.3 (8b in) | 40,464 | 24.1% | **90.07%** | `14.375` |
| 8-bit W:Q5.3, 12-bit A:Q5.7 (8b in) | 40,464 | 24.1% | **94.06%** | `12.070` |
| 9-bit W:Q5.4, 9-bit A:Q5.4 (8b in) | 45,522 | 27.2% | **98.30%** | `11.188` |
| 10-bit W:Q5.5, 12-bit A:Q5.7 (8b in) | 50,580 | 30.2% | **98.98%** | `10.875` |
| 12-bit W:Q5.7, 12-bit A:Q5.7 (8b in) | 60,696 | 36.2% | **99.03%** | `10.289` |
| 12-bit W:Q5.7, 12-bit A:Q5.7 (4b in) | 60,696 | 36.2% | **98.91%** | `9.953` |
| 16-bit W:Q5.11, 16-bit A:Q5.11 (8b in) | 80,928 | 48.3% | **99.12%** | `10.626` |

### Per-Layer Fixed-Point Quantization (Recommended for DFF-Only FPGA!)

Because only `layer3.conv2.weight` reaches `[-13.73, +15.70]` while all other 19 tensors stay within `[-2.05, +2.50]`, using a **per-layer power-of-2 Q-format** (just a constant right-shift per layer in hardware — zero extra logic) recovers almost full FP32 accuracy at **8–9 bits**:

| Per-Layer Config | Weight DFFs | % of DE10-Standard DFFs | Verified Test Acc |
|---|---:|---:|---:|
| **Per-layer 8-bit W + 12-bit A (`Q5.7`)** | **40,464** | **24.1%** | **99.03%** |
| **Per-layer 9-bit W + 12-bit A (`Q5.7`)** | **45,522** | **27.2%** | **99.09%** |
| **Per-layer 10-bit W + 12-bit A (`Q5.7`)** | **50,580** | **30.2%** | **99.07%** |
| Per-layer 8-bit W + 8-bit A (`Q5.3`) | 40,464 | 24.1% | 98.01% |
| Per-layer 9-bit W + 9-bit A (`Q5.4`) | 45,522 | 27.2% | 98.73% |

Per-layer 8-bit Q-formats (for 9-bit, add `+1` fractional bit to every tensor):
`conv1.weight: Q3.5`, `conv1.bias: Q1.7`, `layer1.conv1.{w,b}: Q1.7`, `layer1.conv2.w: Q2.6`, `layer1.conv2.b: Q1.7`, `layer2.conv1.w: Q1.7`, `layer2.conv1.b: Q2.6`, `layer2.conv2.{w,b}: Q1.7`, `layer2.shortcut.{w,b}: Q1.7`, `layer3.conv1.{w,b}: Q1.7`, `layer3.conv2.w: Q5.3`, `layer3.conv2.b: Q3.5`, `layer3.shortcut.{w,b}: Q1.7`, `fc.weight: Q2.6`, `fc.bias: Q1.7`.

## 3. Complete Pre-Folded Tensor Map (All 20 Tensors)

| # | Key | File (`layers/...`) | Position | Shape | Elements | Range `[min, max]` | Role |
|---:|---|---|---|---|---:|---|---|
| 1 | `conv1.weight` | `conv1__weight.npy` | Layer 1 / 8 (Stem) | `(4x1x3x3)` | 36 | `[-2.0470, +1.4899]` | BN-folded 3x3 stem conv filters extracting 4 base features from 10x10 input. Layout [4, 1, 3, 3]. |
| 2 | `conv1.bias` | `conv1__bias.npy` | Layer 1 / 8 (Stem) | `(4)` | 4 | `[-0.0164, +0.3792]` | BN-folded bias added per channel after conv1, immediately before ReLU. |
| 3 | `layer1.conv1.weight` | `layer1__conv1__weight.npy` | Layer 2 / 8 (Stage 1 (4->4)) | `(4x4x3x3)` | 144 | `[-0.8894, +0.7164]` | BN-folded first 3x3 conv of Stage 1 residual block (stride=1, pad=1). Layout [4, 4, 3, 3]. |
| 4 | `layer1.conv1.bias` | `layer1__conv1__bias.npy` | Layer 2 / 8 (Stage 1 (4->4)) | `(4)` | 4 | `[-0.0852, +0.3425]` | BN-folded bias for layer1.conv1 before inner ReLU. |
| 5 | `layer1.conv2.weight` | `layer1__conv2__weight.npy` | Layer 3 / 8 (Stage 1 (4->4)) | `(4x4x3x3)` | 144 | `[-1.3555, +0.8181]` | BN-folded second 3x3 conv of Stage 1 residual block (stride=1, pad=1). Output added to identity skip x before ReLU. Layout [4, 4, 3, 3]. |
| 6 | `layer1.conv2.bias` | `layer1__conv2__bias.npy` | Layer 3 / 8 (Stage 1 (4->4)) | `(4)` | 4 | `[-0.1666, +0.3553]` | BN-folded bias for layer1.conv2 before residual addition (+ x) and ReLU. |
| 7 | `layer2.conv1.weight` | `layer2__conv1__weight.npy` | Layer 4 / 8 (Stage 2 (4->8)) | `(8x4x3x3)` | 288 | `[-0.4870, +0.3360]` | BN-folded first 3x3 conv of Stage 2 (stride=2, pad=1): downsamples 10x10 -> 5x5 and doubles channels 4 -> 8. Layout [8, 4, 3, 3]. |
| 8 | `layer2.conv1.bias` | `layer2__conv1__bias.npy` | Layer 4 / 8 (Stage 2 (4->8)) | `(8)` | 8 | `[-0.2765, +1.0932]` | BN-folded bias for layer2.conv1 before inner ReLU. |
| 9 | `layer2.conv2.weight` | `layer2__conv2__weight.npy` | Layer 5 / 8 (Stage 2 (4->8)) | `(8x8x3x3)` | 576 | `[-0.7213, +0.6676]` | BN-folded second 3x3 conv of Stage 2 (stride=1, pad=1). Output added to layer2.shortcut before ReLU. Layout [8, 8, 3, 3]. |
| 10 | `layer2.conv2.bias` | `layer2__conv2__bias.npy` | Layer 5 / 8 (Stage 2 (4->8)) | `(8)` | 8 | `[-0.4903, +0.8408]` | BN-folded bias for layer2.conv2 before residual addition (+ shortcut) and ReLU. |
| 11 | `layer2.shortcut.weight` | `layer2__shortcut__weight.npy` | Shortcut (L4-L5) (Stage 2 (4->8)) | `(8x4x1x1)` | 32 | `[-0.1922, +0.1747]` | BN-folded 1x1 projection shortcut (stride=2, pad=0) aligning skip input (4,10,10) -> (8,5,5). Layout [8, 4, 1, 1]. |
| 12 | `layer2.shortcut.bias` | `layer2__shortcut__bias.npy` | Shortcut (L4-L5) (Stage 2 (4->8)) | `(8)` | 8 | `[+0.0385, +0.1642]` | BN-folded bias for layer2.shortcut before elementwise addition with layer2.conv2. |
| 13 | `layer3.conv1.weight` | `layer3__conv1__weight.npy` | Layer 6 / 8 (Stage 3 (8->16)) | `(16x8x3x3)` | 1,152 | `[-0.5360, +0.3649]` | BN-folded first 3x3 conv of Stage 3 (stride=2, pad=1): downsamples 5x5 -> 3x3 and doubles channels 8 -> 16. Layout [16, 8, 3, 3]. |
| 14 | `layer3.conv1.bias` | `layer3__conv1__bias.npy` | Layer 6 / 8 (Stage 3 (8->16)) | `(16)` | 16 | `[-0.4310, +0.4594]` | BN-folded bias for layer3.conv1 before inner ReLU. |
| 15 | `layer3.conv2.weight` | `layer3__conv2__weight.npy` | Layer 7 / 8 (Stage 3 (8->16)) | `(16x16x3x3)` | 2,304 | `[-13.7341, +15.7036]` | BN-folded second 3x3 conv of Stage 3 (stride=1, pad=1). Output added to layer3.shortcut before ReLU. Layout [16, 16, 3, 3]. |
| 16 | `layer3.conv2.bias` | `layer3__conv2__bias.npy` | Layer 7 / 8 (Stage 3 (8->16)) | `(16)` | 16 | `[+0.9063, +2.4923]` | BN-folded bias for layer3.conv2 before residual addition (+ shortcut) and ReLU. |
| 17 | `layer3.shortcut.weight` | `layer3__shortcut__weight.npy` | Shortcut (L6-L7) (Stage 3 (8->16)) | `(16x8x1x1)` | 128 | `[-0.9180, +0.4880]` | BN-folded 1x1 projection shortcut (stride=2, pad=0) aligning skip input (8,5,5) -> (16,3,3). Layout [16, 8, 1, 1]. |
| 18 | `layer3.shortcut.bias` | `layer3__shortcut__bias.npy` | Shortcut (L6-L7) (Stage 3 (8->16)) | `(16)` | 16 | `[-0.2094, +0.7011]` | BN-folded bias for layer3.shortcut before elementwise addition with layer3.conv2. |
| 19 | `fc.weight` | `fc__weight.npy` | Layer 8 / 8 (Head (FC)) | `(10x16)` | 160 | `[-1.0815, +1.4929]` | Classifier weight matrix mapping the 16 Global-Average-Pooled features to 10 digit logits (0-9). Layout [10, 16]. |
| 20 | `fc.bias` | `fc__bias.npy` | Layer 8 / 8 (Head (FC)) | `(10)` | 10 | `[-0.2706, +0.3008]` | Classifier bias vector (10 values, one per digit 0-9). |
