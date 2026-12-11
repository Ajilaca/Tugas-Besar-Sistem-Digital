"""
ResNet-32 architecture adapted for 10x10 grayscale MNIST classification.

Follows the CIFAR/small-image ResNet-32 design from He et al. (2015),
"Deep Residual Learning for Image Recognition" (Section 4.2, depth = 6n + 2 with n = 5):
  - Stem:    3x3 Conv (1 -> 16, stride 1) + BN + ReLU            [10x10]  (1 conv)
  - Stage 1: 5 BasicBlocks (16 -> 16, stride 1)                  [10x10]  (10 convs)
  - Stage 2: 5 BasicBlocks (16 -> 32, block 0 stride 2 + 1x1)    [5x5]    (10 convs + 1 proj)
  - Stage 3: 5 BasicBlocks (32 -> 64, block 0 stride 2 + 1x1)    [3x3]    (10 convs + 1 proj)
  - Head:    Global Average Pool (3x3 -> 1x1) + Linear (64 -> 10)         (1 fc)

Total main-path weighted layers: 1 + 10 + 10 + 10 + 1 = 32 (ResNet-32).
"""

from __future__ import annotations

import torch
import torch.nn as nn


class BasicBlock(nn.Module):
    """Standard two-layer residual block with optional 1x1 projection shortcut (Option B)."""

    expansion: int = 1

    def __init__(self, in_planes: int, planes: int, stride: int = 1) -> None:
        super().__init__()
        self.conv1 = nn.Conv2d(
            in_planes,
            planes,
            kernel_size=3,
            stride=stride,
            padding=1,
            bias=False,
        )
        self.bn1 = nn.BatchNorm2d(planes)
        self.relu = nn.ReLU(inplace=True)
        self.conv2 = nn.Conv2d(
            planes,
            planes,
            kernel_size=3,
            stride=1,
            padding=1,
            bias=False,
        )
        self.bn2 = nn.BatchNorm2d(planes)

        self.shortcut: nn.Module
        if stride != 1 or in_planes != planes:
            self.shortcut = nn.Sequential(
                nn.Conv2d(
                    in_planes,
                    planes,
                    kernel_size=1,
                    stride=stride,
                    padding=0,
                    bias=False,
                ),
                nn.BatchNorm2d(planes),
            )
        else:
            self.shortcut = nn.Identity()

    def forward(self, x: torch.Tensor) -> torch.Tensor:
        out = self.relu(self.bn1(self.conv1(x)))
        out = self.bn2(self.conv2(out))
        out = out + self.shortcut(x)
        out = self.relu(out)
        return out


class ResNet32MNIST(nn.Module):
    """ResNet-32 (6n + 2, n = 5) for 1x10x10 grayscale MNIST images."""

    def __init__(self, num_classes: int = 10, zero_init_residual: bool = True) -> None:
        super().__init__()
        self.in_planes = 16

        # Layer 1: initial 3x3 stem convolution (1x10x10 -> 16x10x10)
        self.conv1 = nn.Conv2d(1, 16, kernel_size=3, stride=1, padding=1, bias=False)
        self.bn1 = nn.BatchNorm2d(16)
        self.relu = nn.ReLU(inplace=True)

        # Residual stages: 5 BasicBlocks each (30 main-path conv layers)
        self.layer1 = self._make_layer(planes=16, num_blocks=5, stride=1)  # 16x10x10
        self.layer2 = self._make_layer(planes=32, num_blocks=5, stride=2)  # 32x5x5
        self.layer3 = self._make_layer(planes=64, num_blocks=5, stride=2)  # 64x3x3

        # Classification head: Global Average Pooling + Linear (Layer 32)
        self.avgpool = nn.AdaptiveAvgPool2d((1, 1))
        self.fc = nn.Linear(64, num_classes)

        self._init_weights(zero_init_residual=zero_init_residual)

    def _make_layer(self, planes: int, num_blocks: int, stride: int) -> nn.Sequential:
        strides = [stride] + [1] * (num_blocks - 1)
        layers = []
        for s in strides:
            layers.append(BasicBlock(self.in_planes, planes, stride=s))
            self.in_planes = planes
        return nn.Sequential(*layers)

    def _init_weights(self, zero_init_residual: bool) -> None:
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
        out = self.fc(out)
        return out


def build_resnet32(num_classes: int = 10, zero_init_residual: bool = True) -> ResNet32MNIST:
    return ResNet32MNIST(num_classes=num_classes, zero_init_residual=zero_init_residual)
