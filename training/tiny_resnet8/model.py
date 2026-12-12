"""
Tiny ResNet-8 (channels 4 -> 8 -> 16) for 10x10 MNIST classification,
plus a BatchNorm-folded inference model (FoldedTinyResNet8) containing
ONLY Conv2d(bias=True) and Linear(bias=True) for direct FPGA deployment.

Total BN-folded parameters: 4,964 weights + 94 biases = 5,058 parameters
(only 10 weight tensors + 10 bias vectors = 20 tensors total).
"""

from __future__ import annotations

import torch
import torch.nn as nn


class BasicBlock(nn.Module):
    """Residual BasicBlock with BatchNorm (used during training)."""

    def __init__(self, in_planes: int, planes: int, stride: int = 1) -> None:
        super().__init__()
        self.conv1 = nn.Conv2d(in_planes, planes, kernel_size=3, stride=stride, padding=1, bias=False)
        self.bn1 = nn.BatchNorm2d(planes)
        self.relu = nn.ReLU(inplace=True)
        self.conv2 = nn.Conv2d(planes, planes, kernel_size=3, stride=1, padding=1, bias=False)
        self.bn2 = nn.BatchNorm2d(planes)

        if stride != 1 or in_planes != planes:
            self.shortcut: nn.Module = nn.Sequential(
                nn.Conv2d(in_planes, planes, kernel_size=1, stride=stride, padding=0, bias=False),
                nn.BatchNorm2d(planes),
            )
        else:
            self.shortcut = nn.Identity()

    def forward(self, x: torch.Tensor) -> torch.Tensor:
        out = self.relu(self.bn1(self.conv1(x)))
        out = self.bn2(self.conv2(out))
        out = self.relu(out + self.shortcut(x))
        return out


class TinyResNet8(nn.Module):
    """Tiny ResNet-8 (6n + 2, n = 1, channels 4 -> 8 -> 16) for 1x10x10 MNIST."""

    def __init__(self, num_classes: int = 10, zero_init_residual: bool = False) -> None:
        super().__init__()
        self.conv1 = nn.Conv2d(1, 4, kernel_size=3, stride=1, padding=1, bias=False)
        self.bn1 = nn.BatchNorm2d(4)
        self.relu = nn.ReLU(inplace=True)

        self.layer1 = BasicBlock(4, 4, stride=1)    # (4, 10, 10) -> (4, 10, 10)
        self.layer2 = BasicBlock(4, 8, stride=2)    # (4, 10, 10) -> (8, 5, 5)
        self.layer3 = BasicBlock(8, 16, stride=2)   # (8, 5, 5)   -> (16, 3, 3)

        self.avgpool = nn.AdaptiveAvgPool2d((1, 1))
        self.fc = nn.Linear(16, num_classes)

        for m in self.modules():
            if isinstance(m, nn.Conv2d):
                nn.init.kaiming_normal_(m.weight, mode="fan_out", nonlinearity="relu")
            elif isinstance(m, nn.BatchNorm2d):
                nn.init.ones_(m.weight)
                nn.init.zeros_(m.bias)
            elif isinstance(m, nn.Linear):
                nn.init.normal_(m.weight, 0, 0.01)
                nn.init.zeros_(m.bias)

        if zero_init_residual:
            for m in self.modules():
                if isinstance(m, BasicBlock):
                    nn.init.zeros_(m.bn2.weight)

    def forward(self, x: torch.Tensor) -> torch.Tensor:
        out = self.relu(self.bn1(self.conv1(x)))
        out = self.layer1(out)
        out = self.layer2(out)
        out = self.layer3(out)
        out = self.avgpool(out)
        out = torch.flatten(out, 1)
        return self.fc(out)


class FoldedBasicBlock(nn.Module):
    """BatchNorm-free residual block with pre-folded Conv2d(bias=True) layers."""

    def __init__(self, in_planes: int, planes: int, stride: int = 1) -> None:
        super().__init__()
        self.conv1 = nn.Conv2d(in_planes, planes, kernel_size=3, stride=stride, padding=1, bias=True)
        self.relu = nn.ReLU(inplace=True)
        self.conv2 = nn.Conv2d(planes, planes, kernel_size=3, stride=1, padding=1, bias=True)

        if stride != 1 or in_planes != planes:
            self.shortcut: nn.Module = nn.Conv2d(in_planes, planes, kernel_size=1, stride=stride, padding=0, bias=True)
        else:
            self.shortcut = nn.Identity()

    def forward(self, x: torch.Tensor) -> torch.Tensor:
        out = self.relu(self.conv1(x))
        out = self.conv2(out)
        return self.relu(out + self.shortcut(x))


class FoldedTinyResNet8(nn.Module):
    """Exact BatchNorm-folded Tiny ResNet-8 (4 -> 8 -> 16) ready for FPGA hardware."""

    def __init__(self, num_classes: int = 10) -> None:
        super().__init__()
        self.conv1 = nn.Conv2d(1, 4, kernel_size=3, stride=1, padding=1, bias=True)
        self.relu = nn.ReLU(inplace=True)
        self.layer1 = FoldedBasicBlock(4, 4, stride=1)
        self.layer2 = FoldedBasicBlock(4, 8, stride=2)
        self.layer3 = FoldedBasicBlock(8, 16, stride=2)
        self.avgpool = nn.AdaptiveAvgPool2d((1, 1))
        self.fc = nn.Linear(16, num_classes, bias=True)

    def forward(self, x: torch.Tensor) -> torch.Tensor:
        out = self.relu(self.conv1(x))
        out = self.layer1(out)
        out = self.layer2(out)
        out = self.layer3(out)
        out = self.avgpool(out)
        out = torch.flatten(out, 1)
        return self.fc(out)


@torch.no_grad()
def _fold_conv_bn(conv: nn.Conv2d, bn: nn.BatchNorm2d) -> tuple[torch.Tensor, torch.Tensor]:
    """Fold BatchNorm2d into preceding Conv2d (bias=False): W' = W * g/std, b' = beta - mu * g/std."""
    assert conv.bias is None
    std = torch.sqrt(bn.running_var + bn.eps)
    scale = bn.weight / std
    w_folded = conv.weight * scale.view(-1, 1, 1, 1)
    b_folded = bn.bias - bn.running_mean * scale
    return w_folded.clone(), b_folded.clone()


@torch.no_grad()
def fold_tiny_resnet8(model: TinyResNet8) -> FoldedTinyResNet8:
    """Convert a trained TinyResNet8 into an algebraically identical FoldedTinyResNet8 (zero BN layers)."""
    model.eval()
    folded = FoldedTinyResNet8(num_classes=model.fc.out_features)

    # Stem
    w, b = _fold_conv_bn(model.conv1, model.bn1)
    folded.conv1.weight.copy_(w)
    folded.conv1.bias.copy_(b)

    # Residual stages
    for src_blk, dst_blk in [
        (model.layer1, folded.layer1),
        (model.layer2, folded.layer2),
        (model.layer3, folded.layer3),
    ]:
        w1, b1 = _fold_conv_bn(src_blk.conv1, src_blk.bn1)
        dst_blk.conv1.weight.copy_(w1)
        dst_blk.conv1.bias.copy_(b1)

        w2, b2 = _fold_conv_bn(src_blk.conv2, src_blk.bn2)
        dst_blk.conv2.weight.copy_(w2)
        dst_blk.conv2.bias.copy_(b2)

        if isinstance(src_blk.shortcut, nn.Sequential):
            ws, bs = _fold_conv_bn(src_blk.shortcut[0], src_blk.shortcut[1])
            assert isinstance(dst_blk.shortcut, nn.Conv2d)
            dst_blk.shortcut.weight.copy_(ws)
            dst_blk.shortcut.bias.copy_(bs)

    # FC head
    folded.fc.weight.copy_(model.fc.weight)
    folded.fc.bias.copy_(model.fc.bias)
    folded.eval()
    return folded
