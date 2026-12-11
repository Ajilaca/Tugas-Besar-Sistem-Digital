# ResNet-32 Training on 10x10 Downsized MNIST

This directory contains the Python implementation for training a **ResNet-32** (`6n + 2`, `n = 5`, Option B 1x1 projection shortcuts) on the **MNIST** dataset downsized from `28x28` to **`10x10` binary black-and-white** (`0` if pixel == 0, `1` if pixel > 0), along with exported weights and complete per-weight architecture documentation.

## Folder Structure

| File / Folder | Description |
|---|---|
| `model.py` | ResNet-32 architecture (`ResNet32MNIST`, `BasicBlock`) tailored for `1x10x10` grayscale input |
| `train.py` | GPU-accelerated training pipeline (RTX 3050) with pre-downsampling affine augmentation, cosine LR schedule, label smoothing, and EMA |
| `export_weights.py` | Exports trained weights to `.npz` + individual `layers/*.npy`, builds `weights_manifest.json` & `WEIGHTS_EXPLANATION.md`, and verifies reloaded accuracy |
| `requirements.txt` | Python dependencies (`torch`, `torchvision`, `numpy`) |
| `weights/` | Saved model checkpoint (`.pth`), NumPy archive (`.npz`), per-tensor `.npy` files (`layers/`), manifest JSON, and `WEIGHTS_EXPLANATION.md` |

## Setup & Usage

```bash
cd training
python3 -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt

# Train ResNet-32 on 10x10 MNIST and export all weights + documentation
python train.py --epochs 90 --batch-size 256 --lr 0.15 --weight-decay 3e-4 --label-smoothing 0.02 --target-acc 0.0

# Re-export or re-verify weights from an existing checkpoint
python export_weights.py
```

## Weight Documentation

See [`weights/WEIGHTS_EXPLANATION.md`](weights/WEIGHTS_EXPLANATION.md) for:
- The full ResNet-32 architecture diagram and tensor flow (`1x10x10 -> 16x10x10 -> 32x5x5 -> 64x3x3 -> 64 -> 10`)
- Mathematical roles of every parameter type (`conv`, `bn`, `shortcut`, `fc`) including BatchNorm folding equations
- Complete tensor-by-tensor inventory of all **167** exported weight and BatchNorm inference tensors
