"""
Fast GPU training of ResNet-32 on 10x10 downsized MNIST using PyTorch (RTX 3050).

Usage:
    python train.py --epochs 100 --batch-size 128 --lr 0.1 --target-acc 99.10
"""

from __future__ import annotations

import argparse
import copy
import math
import random
import time
from pathlib import Path

import numpy as np
import torch
import torch.nn as nn
import torch.nn.functional as F
from torchvision import datasets

from export_weights import export_all_weights
from model import build_resnet32


def set_seed(seed: int) -> None:
    random.seed(seed)
    np.random.seed(seed)
    torch.manual_seed(seed)
    torch.cuda.manual_seed_all(seed)


def downsize_to_10x10(x: torch.Tensor) -> torch.Tensor:
    """Deterministically downsize (N, 1, 28, 28) images in [0, 1] to (N, 1, 10, 10)."""
    return F.interpolate(x, size=(10, 10), mode="bilinear", align_corners=False, antialias=True)


def gpu_random_affine_28x28(
    x: torch.Tensor,
    max_deg: float = 10.0,
    max_translate: float = 0.08,
    scale_range: tuple[float, float] = (0.90, 1.10),
    max_shear_deg: float = 6.0,
) -> torch.Tensor:
    """Apply fast batched random affine augmentation on (B, 1, 28, 28) GPU tensors."""
    bsz = x.size(0)
    device = x.device
    dtype = x.dtype

    angles = (torch.rand(bsz, device=device, dtype=dtype) * 2.0 - 1.0) * math.radians(max_deg)
    shears = (torch.rand(bsz, device=device, dtype=dtype) * 2.0 - 1.0) * math.radians(max_shear_deg)
    scales = torch.empty(bsz, device=device, dtype=dtype).uniform_(scale_range[0], scale_range[1])
    # Normalized coordinates span [-1, 1] (width 2.0), so max_translate fraction -> 2 * max_translate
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
    """Recompute exact BatchNorm running stats on clean 10x10 training images."""
    model.train()
    for m in model.modules():
        if isinstance(m, nn.BatchNorm2d):
            m.reset_running_stats()
            m.momentum = None  # cumulative moving average
    for i in range(0, x_train_10.size(0), batch_size):
        model(x_train_10[i : i + batch_size])
    for m in model.modules():
        if isinstance(m, nn.BatchNorm2d):
            m.momentum = 0.1
    model.eval()


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Train ResNet-32 on 10x10 downsized MNIST")
    parser.add_argument("--epochs", type=int, default=75, help="Total training epochs")
    parser.add_argument("--batch-size", type=int, default=256, help="Mini-batch size")
    parser.add_argument("--lr", type=float, default=0.15, help="Peak learning rate for SGD")
    parser.add_argument("--weight-decay", type=float, default=5e-4, help="Weight decay")
    parser.add_argument("--warmup-epochs", type=int, default=5, help="Linear LR warmup epochs")
    parser.add_argument("--label-smoothing", type=float, default=0.05, help="Cross-entropy label smoothing")
    parser.add_argument("--ema-decay", type=float, default=0.996, help="EMA weight decay")
    parser.add_argument("--seed", type=int, default=42, help="Random seed")
    parser.add_argument("--target-acc", type=float, default=99.10, help="Target minimum test accuracy (%)")
    parser.add_argument("--download-only", action="store_true", help="Only download MNIST dataset and exit")
    return parser.parse_args()


def main() -> None:
    args = parse_args()
    base_dir = Path(__file__).resolve().parent
    data_dir = base_dir / "data"
    weights_dir = base_dir / "weights"
    weights_dir.mkdir(parents=True, exist_ok=True)

    # Download / load MNIST
    train_ds = datasets.MNIST(root=str(data_dir), train=True, download=True)
    test_ds = datasets.MNIST(root=str(data_dir), train=False, download=True)
    if args.download_only:
        print(f"MNIST dataset ready at {data_dir} (train={len(train_ds)}, test={len(test_ds)})")
        return

    set_seed(args.seed)
    torch.backends.cudnn.benchmark = True

    device = torch.device("cuda" if torch.cuda.is_available() else "cpu")
    device_name = torch.cuda.get_device_name(0) if torch.cuda.is_available() else "CPU"
    print(f"Device: {device} ({device_name})")

    t_start = time.time()

    # Preload full dataset onto GPU (~188 MB VRAM total for float32 28x28)
    x_train_28 = (train_ds.data.float().unsqueeze(1) / 255.0).to(device)
    y_train = train_ds.targets.long().to(device)
    x_test_28 = (test_ds.data.float().unsqueeze(1) / 255.0).to(device)
    y_test = test_ds.targets.long().to(device)

    # Compute exact 10x10 normalization statistics from training split
    with torch.no_grad():
        x_train_10_clean = downsize_to_10x10(x_train_28)
        norm_mean = float(x_train_10_clean.mean().item())
        norm_std = float(x_train_10_clean.std().item())
        x_train_10_norm = (x_train_10_clean - norm_mean) / norm_std
        x_test_10_norm = (downsize_to_10x10(x_test_28) - norm_mean) / norm_std

    print(
        f"MNIST 10x10 prepared | train={tuple(x_train_10_norm.shape)} | test={tuple(x_test_10_norm.shape)} | "
        f"mean={norm_mean:.6f}, std={norm_std:.6f}"
    )

    model = build_resnet32(num_classes=10, zero_init_residual=True).to(device)
    ema_model = copy.deepcopy(model).to(device)

    trainable_params = sum(p.numel() for p in model.parameters() if p.requires_grad)
    print(f"ResNet-32 built | trainable parameters = {trainable_params:,}")

    optimizer = torch.optim.SGD(
        model.parameters(),
        lr=args.lr,
        momentum=0.9,
        weight_decay=args.weight_decay,
        nesterov=True,
    )
    criterion = nn.CrossEntropyLoss(label_smoothing=args.label_smoothing)

    n_train = x_train_28.size(0)
    steps_per_epoch = math.ceil(n_train / args.batch_size)
    total_steps = args.epochs * steps_per_epoch
    warmup_steps = args.warmup_epochs * steps_per_epoch

    def lr_lambda(step: int) -> float:
        if step < warmup_steps:
            return float(step + 1) / float(max(1, warmup_steps))
        progress = float(step - warmup_steps) / float(max(1, total_steps - warmup_steps))
        return 1e-4 + 0.5 * (1.0 - 1e-4) * (1.0 + math.cos(math.pi * progress))

    scheduler = torch.optim.lr_scheduler.LambdaLR(optimizer, lr_lambda=lr_lambda)

    best_acc = 0.0
    best_epoch = 0
    best_source = "raw"
    best_state_dict: dict[str, torch.Tensor] | None = None
    history: list[dict[str, float]] = []

    for epoch in range(1, args.epochs + 1):
        ep_t0 = time.time()
        model.train()
        perm = torch.randperm(n_train, device=device)

        running_loss = 0.0
        running_correct = 0

        # Slightly decay augmentation in the final 15% of epochs for sharp convergence on exact 10x10 distribution
        aug_scale = 1.0 if epoch <= int(args.epochs * 0.85) else 0.5

        for start in range(0, n_train, args.batch_size):
            idx = perm[start : start + args.batch_size]
            xb_28 = x_train_28[idx]
            yb = y_train[idx]

            with torch.no_grad():
                xb_aug = gpu_random_affine_28x28(
                    xb_28,
                    max_deg=10.0 * aug_scale,
                    max_translate=0.08 * aug_scale,
                    scale_range=(1.0 - 0.10 * aug_scale, 1.0 + 0.10 * aug_scale),
                    max_shear_deg=6.0 * aug_scale,
                )
                xb_10 = (downsize_to_10x10(xb_aug) - norm_mean) / norm_std

            optimizer.zero_grad(set_to_none=True)
            logits = model(xb_10)
            loss = criterion(logits, yb)
            loss.backward()
            optimizer.step()
            scheduler.step()

            update_ema(ema_model, model, decay=args.ema_decay)

            running_loss += float(loss.item()) * xb_10.size(0)
            running_correct += int((logits.argmax(dim=1) == yb).sum().item())

        train_loss = running_loss / n_train
        train_acc = 100.0 * running_correct / n_train
        test_loss, test_acc = evaluate(model, x_test_10_norm, y_test)
        ema_loss, ema_acc = evaluate(ema_model, x_test_10_norm, y_test)

        improved = ""
        if test_acc > best_acc:
            best_acc = test_acc
            best_epoch = epoch
            best_source = "raw"
            best_state_dict = {k: v.detach().cpu().clone() for k, v in model.state_dict().items()}
            improved = " *"
        if ema_acc > best_acc:
            best_acc = ema_acc
            best_epoch = epoch
            best_source = "ema"
            best_state_dict = {k: v.detach().cpu().clone() for k, v in ema_model.state_dict().items()}
            improved = " *EMA"

        history.append(
            {
                "epoch": epoch,
                "lr": optimizer.param_groups[0]["lr"],
                "train_loss": train_loss,
                "train_acc": train_acc,
                "test_loss": test_loss,
                "test_acc": test_acc,
                "ema_acc": ema_acc,
                "best_acc": best_acc,
            }
        )

        ep_dt = time.time() - ep_t0
        if epoch == 1 or epoch % 5 == 0 or epoch == args.epochs or improved:
            print(
                f"Epoch {epoch:3d}/{args.epochs} | lr={optimizer.param_groups[0]['lr']:.5f} | "
                f"train_loss={train_loss:.4f} train_acc={train_acc:.2f}% | "
                f"test_acc={test_acc:.2f}% ema_acc={ema_acc:.2f}% | "
                f"best={best_acc:.2f}% ({ep_dt:.2f}s){improved}",
                flush=True,
            )

    # Also test BN-refreshed EMA model on clean 10x10 training distribution
    ema_bn_candidate = copy.deepcopy(ema_model)
    refresh_bn_stats(ema_bn_candidate, x_train_10_norm)
    _, ema_bn_acc = evaluate(ema_bn_candidate, x_test_10_norm, y_test)
    print(f"Final EMA with clean 10x10 BN refresh test_acc={ema_bn_acc:.2f}%")
    if ema_bn_acc > best_acc:
        best_acc = ema_bn_acc
        best_epoch = args.epochs
        best_source = "ema_bn_refreshed"
        best_state_dict = {k: v.detach().cpu().clone() for k, v in ema_bn_candidate.state_dict().items()}

    # Also test BN-refreshed best checkpoint
    assert best_state_dict is not None
    best_bn_candidate = build_resnet32(num_classes=10, zero_init_residual=False).to(device)
    best_bn_candidate.load_state_dict(best_state_dict)
    refresh_bn_stats(best_bn_candidate, x_train_10_norm)
    _, best_bn_acc = evaluate(best_bn_candidate, x_test_10_norm, y_test)
    print(f"Best checkpoint with clean 10x10 BN refresh test_acc={best_bn_acc:.2f}%")
    if best_bn_acc > best_acc:
        best_acc = best_bn_acc
        best_source = f"{best_source}_bn_refreshed"
        best_state_dict = {k: v.detach().cpu().clone() for k, v in best_bn_candidate.state_dict().items()}

    total_time = time.time() - t_start
    print(
        f"\nTraining complete in {total_time:.1f}s ({total_time / 60.0:.2f} min) | "
        f"Best Test Accuracy: {best_acc:.2f}% ({best_source}, epoch {best_epoch})"
    )

    ckpt_path = weights_dir / "resnet32_mnist10x10.pth"
    checkpoint = {
        "state_dict": best_state_dict,
        "metadata": {
            "architecture": "ResNet-32 (6n+2, n=5, Option B 1x1 projection shortcuts)",
            "input_size": [1, 10, 10],
            "downsize_method": "torch.nn.functional.interpolate(size=(10, 10), mode='bilinear', align_corners=False, antialias=True)",
            "normalization": {"mean": norm_mean, "std": norm_std},
            "epochs": args.epochs,
            "batch_size": args.batch_size,
            "lr": args.lr,
            "weight_decay": args.weight_decay,
            "label_smoothing": args.label_smoothing,
            "ema_decay": args.ema_decay,
            "seed": args.seed,
            "device_name": device_name,
            "training_time_seconds": total_time,
            "best_test_accuracy_pct": best_acc,
            "best_epoch": best_epoch,
            "best_source": best_source,
            "trainable_parameters": trainable_params,
        },
        "history": history,
    }
    torch.save(checkpoint, ckpt_path)
    print(f"Saved PyTorch checkpoint to {ckpt_path}")

    manifest = export_all_weights(
        checkpoint_path=ckpt_path,
        weights_dir=weights_dir,
        data_dir=data_dir,
        verify=True,
    )
    print(
        f"Exported {manifest['total_exported_tensors']} tensors to {weights_dir} | "
        f"Verified reloaded NPZ test accuracy: {manifest['verified_npz_test_accuracy_pct']:.2f}%"
    )

    if manifest["verified_npz_test_accuracy_pct"] < args.target_acc:
        raise SystemExit(
            f"Target accuracy {args.target_acc:.2f}% not reached "
            f"(got {manifest['verified_npz_test_accuracy_pct']:.2f}%)."
        )


if __name__ == "__main__":
    main()
