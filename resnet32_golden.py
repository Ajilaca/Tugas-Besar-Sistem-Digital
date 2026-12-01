#!/usr/bin/env python3
"""
Python golden reference and verification tool for the ResNet-32 Residual BasicBlock
in custom 16-bit floating-point format (1 sign, 7 exponent [bias=63], 8 mantissa).

Usage:
  python3 resnet32_golden.py --self-test   # Verify FP16 RNE math against exact Fraction/Decimal
  python3 resnet32_golden.py --generate    # Generate test vectors + golden outputs in tb/vectors/
  python3 resnet32_golden.py --verify      # Compare VHDL simulation outputs against golden values
"""

import argparse
import decimal
import math
import os
import random
import sys
from fractions import Fraction
from pathlib import Path

# ---------------------------------------------------------------------------
# Custom FP16 (1 sign, 7 exp, 8 mantissa, bias = 63) constants & helpers
# ---------------------------------------------------------------------------
FP16_BIAS = 63
FP16_EXP_MASK = 0x7F
FP16_MANT_MASK = 0xFF

FP16_ZERO = 0x0000
FP16_ONE = 0x3F00
FP16_NEG_ONE = 0xBF00
FP16_POS_INF = 0x7F00
FP16_NEG_INF = 0xFF00
FP16_NAN = 0x7FFF
FP16_BN_EPS = 0x2E50  # ~1.001358e-5 (exp=46, mant=0x50)


def fp16_unpack(bits: int):
    bits &= 0xFFFF
    sign = (bits >> 15) & 1
    exp = (bits >> 8) & 0x7F
    mant = bits & 0xFF
    return sign, exp, mant


def fp16_is_zero(bits: int) -> bool:
    return ((bits >> 8) & 0x7F) == 0


def fp16_is_inf(bits: int) -> bool:
    return ((bits >> 8) & 0x7F) == 0x7F and (bits & 0xFF) == 0


def fp16_is_nan(bits: int) -> bool:
    return ((bits >> 8) & 0x7F) == 0x7F and (bits & 0xFF) != 0


def fp16_neg(bits: int) -> int:
    if fp16_is_nan(bits):
        return FP16_NAN
    if fp16_is_zero(bits):
        return FP16_ZERO
    return (bits ^ 0x8000) & 0xFFFF


def fp16_relu(bits: int) -> int:
    if fp16_is_nan(bits):
        return FP16_NAN
    if (bits & 0x8000) or fp16_is_zero(bits):
        return FP16_ZERO
    return bits & 0xFFFF


def _round_pack(sign: int, exp_in: int, mant_pre: int, g: int, r: int, s: int) -> int:
    round_up = 1 if (g and (r or s or (mant_pre & 1))) else 0
    exp_final = exp_in
    mant_ext = mant_pre + round_up
    if mant_ext >= 256:
        mant_final = 0
        exp_final += 1
    else:
        mant_final = mant_ext

    if exp_final <= 0:
        return FP16_ZERO
    if exp_final >= 127:
        return (sign << 15) | (0x7F << 8)
    return (sign << 15) | (exp_final << 8) | mant_final


def float_to_fp16(val: float) -> int:
    """Convert Python float64 to custom FP16 (1-7-8) with RNE rounding."""
    if math.isnan(val):
        return FP16_NAN
    if math.isinf(val):
        return FP16_NEG_INF if val < 0 else FP16_POS_INF
    if val == 0.0:
        return FP16_ZERO

    sign = 1 if val < 0.0 else 0
    aval = abs(val)
    # Use exact rational conversion via frexp so RNE rounding is exact
    m, e = math.frexp(aval)  # aval = m * 2^e, m in [0.5, 1.0)
    # Normalize to [1.0, 2.0): sig = m * 2, exp_unb = e - 1
    sig = m * 2.0
    exp_biased = (e - 1) + FP16_BIAS

    if exp_biased <= 0:
        return FP16_ZERO
    if exp_biased >= 127:
        return (sign << 15) | (0x7F << 8)

    # Extract exact 8 mantissa bits + G + R + S using exact integer scaling
    # sig in [1, 2) has at most 53 bits in IEEE-754 float64
    sig_int = int(round(sig * (1 << 52)))  # bit 52 is implicit 1
    # Mantissa bits: bits 51..44 (8 bits)
    mant_pre = (sig_int >> 44) & 0xFF
    g = (sig_int >> 43) & 1
    r = (sig_int >> 42) & 1
    s = 1 if (sig_int & ((1 << 42) - 1)) != 0 else 0
    return _round_pack(sign, exp_biased, mant_pre, g, r, s)


def fp16_to_float(bits: int) -> float:
    sign, exp, mant = fp16_unpack(bits)
    if exp == 0:
        return 0.0
    if exp == 127:
        if mant != 0:
            return float("nan")
        return float("-inf") if sign else float("inf")
    val = math.ldexp(1.0 + mant / 256.0, exp - FP16_BIAS)
    return -val if sign else val


def fp16_add(a: int, b: int) -> int:
    if fp16_is_nan(a) or fp16_is_nan(b):
        return FP16_NAN
    if fp16_is_inf(a) and fp16_is_inf(b):
        return a if ((a >> 15) == (b >> 15)) else FP16_NAN
    if fp16_is_inf(a):
        return a
    if fp16_is_inf(b):
        return b
    if fp16_is_zero(a) and fp16_is_zero(b):
        return FP16_ZERO
    if fp16_is_zero(a):
        return b & 0xFFFF
    if fp16_is_zero(b):
        return a & 0xFFFF

    if (a & 0x7FFF) >= (b & 0x7FFF):
        s_hi, e_hi, m_hi = fp16_unpack(a)
        s_lo, e_lo, m_lo = fp16_unpack(b)
    else:
        s_hi, e_hi, m_hi = fp16_unpack(b)
        s_lo, e_lo, m_lo = fp16_unpack(a)

    sig_hi = ((1 << 8) | m_hi) << 3      # 12 bits
    sig_lo_raw = ((1 << 8) | m_lo) << 3  # 12 bits
    diff = e_hi - e_lo

    if diff == 0:
        sig_lo = sig_lo_raw
    elif diff >= 12:
        sig_lo = 1
    else:
        sig_lo = sig_lo_raw >> diff
        sticky = 1 if (sig_lo_raw & ((1 << diff) - 1)) != 0 else 0
        sig_lo |= sticky

    exp_res = e_hi
    if s_hi == s_lo:
        sum13 = sig_hi + sig_lo
        if sum13 & (1 << 12):
            norm12 = (sum13 >> 1) | (sum13 & 1)
            exp_res = e_hi + 1
        else:
            norm12 = sum13
    else:
        sum13 = sig_hi - sig_lo
        if sum13 == 0:
            return FP16_ZERO
        lz = 11 - (sum13.bit_length() - 1)
        norm12 = sum13 << lz
        exp_res = e_hi - lz

    return _round_pack(
        s_hi,
        exp_res,
        (norm12 >> 3) & 0xFF,
        (norm12 >> 2) & 1,
        (norm12 >> 1) & 1,
        norm12 & 1,
    )


def fp16_sub(a: int, b: int) -> int:
    return fp16_add(a, fp16_neg(b))


def fp16_mul(a: int, b: int) -> int:
    sa, ea, ma = fp16_unpack(a)
    sb, eb, mb = fp16_unpack(b)
    s_res = sa ^ sb

    if fp16_is_nan(a) or fp16_is_nan(b):
        return FP16_NAN
    if (fp16_is_inf(a) and fp16_is_zero(b)) or (fp16_is_zero(a) and fp16_is_inf(b)):
        return FP16_NAN
    if fp16_is_inf(a) or fp16_is_inf(b):
        return (s_res << 15) | (0x7F << 8)
    if fp16_is_zero(a) or fp16_is_zero(b):
        return FP16_ZERO

    exp_res = ea + eb - FP16_BIAS
    prod = ((1 << 8) | ma) * ((1 << 8) | mb)

    if prod & (1 << 17):
        exp_res += 1
        mant_pre = (prod >> 9) & 0xFF
        g = (prod >> 8) & 1
        r = (prod >> 7) & 1
        s = 1 if (prod & 0x7F) != 0 else 0
    else:
        mant_pre = (prod >> 8) & 0xFF
        g = (prod >> 7) & 1
        r = (prod >> 6) & 1
        s = 1 if (prod & 0x3F) != 0 else 0

    return _round_pack(s_res, exp_res, mant_pre, g, r, s)


def fp16_div(a: int, b: int) -> int:
    sa, ea, ma = fp16_unpack(a)
    sb, eb, mb = fp16_unpack(b)
    s_res = sa ^ sb

    if fp16_is_nan(a) or fp16_is_nan(b):
        return FP16_NAN
    if (fp16_is_inf(a) and fp16_is_inf(b)) or (fp16_is_zero(a) and fp16_is_zero(b)):
        return FP16_NAN
    if fp16_is_inf(a) or fp16_is_zero(b):
        return (s_res << 15) | (0x7F << 8)
    if fp16_is_zero(a) or fp16_is_inf(b):
        return FP16_ZERO

    exp_res = ea - eb + FP16_BIAS
    num = (1 << 8) | ma
    den = (1 << 8) | mb
    if num < den:
        num <<= 1
        exp_res -= 1

    rem_v = num
    q = 0
    for i in range(10, -1, -1):
        if rem_v >= den:
            rem_v -= den
            q |= (1 << i)
        if i > 0:
            rem_v <<= 1

    s = 1 if rem_v != 0 else 0
    return _round_pack(s_res, exp_res, (q >> 2) & 0xFF, (q >> 1) & 1, q & 1, s)


def fp16_sqrt(a: int) -> int:
    sa, ea, ma = fp16_unpack(a)
    if fp16_is_nan(a):
        return FP16_NAN
    if fp16_is_zero(a):
        return FP16_ZERO
    if sa == 1:
        return FP16_NAN
    if fp16_is_inf(a):
        return FP16_POS_INF

    e_unb = ea - FP16_BIAS
    if e_unb % 2 == 0:
        exp_res = (e_unb // 2) + FP16_BIAS
        rad = ((1 << 8) | ma) << 12
    else:
        exp_res = ((e_unb - 1) // 2) + FP16_BIAS
        rad = ((1 << 8) | ma) << 13

    rem_v = 0
    root = 0
    for i in range(10, -1, -1):
        rem_v = (rem_v << 2) + ((rad >> (2 * i)) & 0x3)
        trial = (root << 2) + 1
        if rem_v >= trial:
            rem_v -= trial
            root = (root << 1) + 1
        else:
            root = root << 1

    s = 1 if rem_v != 0 else 0
    return _round_pack(0, exp_res, (root >> 2) & 0xFF, (root >> 1) & 1, root & 1, s)


# ---------------------------------------------------------------------------
# Exact rational oracle to self-test FP16 RNE arithmetic
# ---------------------------------------------------------------------------
def _exact_fraction_to_fp16(frac: Fraction) -> int:
    if frac == 0:
        return FP16_ZERO
    sign = 1 if frac < 0 else 0
    af = abs(frac)
    # Find floor(log2(af))
    num, den = af.numerator, af.denominator
    e = num.bit_length() - den.bit_length()
    if af < Fraction(1) * (Fraction(2) ** e):
        e -= 1
    elif af >= Fraction(1) * (Fraction(2) ** (e + 1)):
        e += 1
    exp_biased = e + FP16_BIAS
    if exp_biased <= 0:
        return FP16_ZERO
    if exp_biased >= 127:
        return (sign << 15) | (0x7F << 8)
    # Scale to [256, 512)
    scaled = af * (Fraction(2) ** (8 - e))
    lo = int(scaled)
    rem = scaled - lo
    if rem > Fraction(1, 2) or (rem == Fraction(1, 2) and (lo & 1) == 1):
        lo += 1
    if lo >= 512:
        lo = 256
        exp_biased += 1
    if exp_biased >= 127:
        return (sign << 15) | (0x7F << 8)
    return (sign << 15) | (exp_biased << 8) | (lo - 256)


def _fp16_to_fraction(bits: int) -> Fraction:
    s, e, m = fp16_unpack(bits)
    if e == 0:
        return Fraction(0)
    f = Fraction(256 + m, 256) * (Fraction(2) ** (e - FP16_BIAS))
    return -f if s else f


def run_self_test():
    rng = random.Random(2026)
    decimal.getcontext().prec = 60

    def rand_normal():
        s = rng.randint(0, 1)
        e = rng.randint(1, 126)
        m = rng.randint(0, 255)
        return (s << 15) | (e << 8) | m

    # Test add, sub, mul, div on 5000 pairs (including close exponents for cancellation)
    for idx in range(5000):
        a = rand_normal()
        if idx < 2500:
            # Close exponents to stress alignment, cancellation, and sticky rounding
            s_b = rng.randint(0, 1)
            ea = (a >> 8) & 0x7F
            eb = max(1, min(126, ea + rng.randint(-14, 14)))
            mb = rng.randint(0, 255)
            b = (s_b << 15) | (eb << 8) | mb
        else:
            b = rand_normal()

        fa, fb = _fp16_to_fraction(a), _fp16_to_fraction(b)
        for name, fn, ref in [
            ("add", fp16_add, fa + fb),
            ("sub", fp16_sub, fa - fb),
            ("mul", fp16_mul, fa * fb),
            ("div", fp16_div, fa / fb),
        ]:
            got = fn(a, b)
            exp = _exact_fraction_to_fp16(ref)
            assert got == exp, f"{name} mismatch: a=0x{a:04x}, b=0x{b:04x}, got=0x{got:04x}, exp=0x{exp:04x}"

    # Exhaustive test of sqrt over ALL positive normal values (126 * 256 = 32,256 values!)
    for ea in range(1, 127):
        for ma in range(256):
            a = (ea << 8) | ma
            got = fp16_sqrt(a)
            val_d = (decimal.Decimal(256 + ma) / decimal.Decimal(256)) * (decimal.Decimal(2) ** (ea - FP16_BIAS))
            sq_d = val_d.sqrt()
            # Convert exact Decimal sqrt to FP16
            e_res = int(math.floor(math.log2(float(sq_d))))
            while decimal.Decimal(2) ** (e_res + 1) <= sq_d:
                e_res += 1
            while decimal.Decimal(2) ** e_res > sq_d:
                e_res -= 1
            scaled = sq_d * (decimal.Decimal(2) ** (8 - e_res))
            lo = int(scaled)
            rem = scaled - lo
            if rem > decimal.Decimal("0.5") or (rem == decimal.Decimal("0.5") and (lo & 1) == 1):
                lo += 1
            exp_b = e_res + FP16_BIAS
            if lo >= 512:
                lo = 256
                exp_b += 1
            exp = (exp_b << 8) | (lo - 256)
            assert got == exp, f"sqrt mismatch: a=0x{a:04x}, got=0x{got:04x}, exp=0x{exp:04x}"

    print("[SELF-TEST PASS] Verified 20,000 add/sub/mul/div pairs + all 32,256 positive normal sqrts bit-exact against exact RNE oracle!")


# ---------------------------------------------------------------------------
# ResNet-32 Residual BasicBlock models: bit-exact FP16 and float64 reference
# ---------------------------------------------------------------------------
def bn_fp16(x: int, gamma: int, beta: int, mean: int, var: int) -> int:
    diff = fp16_sub(x, mean)
    var_eps = fp16_add(var, FP16_BN_EPS)
    std_dev = fp16_sqrt(var_eps)
    norm = fp16_div(diff, std_dev)
    scaled = fp16_mul(norm, gamma)
    return fp16_add(scaled, beta)


def resnet32_resblock_fp16(
    fmap_in, w1, bn1, w2, bn2,
    h_in: int, w_in: int, c_in: int, c_out: int, stride: int,
    use_proj_shortcut: bool = False, ws=None, bns=None,
):
    h_out = (h_in + stride - 1) // stride
    w_out = (w_in + stride - 1) // stride

    # Phase 1: Conv1 (3x3, stride, pad=1) -> BN1 -> ReLU1
    fmap_mid = [FP16_ZERO] * (c_out * h_out * w_out)
    for oc in range(c_out):
        for oy in range(h_out):
            for ox in range(w_out):
                acc = FP16_ZERO
                for ic in range(c_in):
                    for ky in range(3):
                        for kx in range(3):
                            iy = oy * stride + ky - 1
                            ix = ox * stride + kx - 1
                            if 0 <= iy < h_in and 0 <= ix < w_in:
                                in_idx = (ic * h_in + iy) * w_in + ix
                                w_idx = ((oc * c_in + ic) * 3 + ky) * 3 + kx
                                acc = fp16_add(acc, fp16_mul(fmap_in[in_idx], w1[w_idx]))
                bn_val = bn_fp16(acc, bn1["gamma"][oc], bn1["beta"][oc], bn1["mean"][oc], bn1["var"][oc])
                fmap_mid[(oc * h_out + oy) * w_out + ox] = fp16_relu(bn_val)

    # Phase 2 & 3: Conv2 (3x3, stride=1, pad=1) -> BN2 -> + Shortcut -> ReLU2
    fmap_out = [FP16_ZERO] * (c_out * h_out * w_out)
    for oc in range(c_out):
        for oy in range(h_out):
            for ox in range(w_out):
                acc = FP16_ZERO
                for ic in range(c_out):
                    for ky in range(3):
                        for kx in range(3):
                            iy = oy + ky - 1
                            ix = ox + kx - 1
                            if 0 <= iy < h_out and 0 <= ix < w_out:
                                in_idx = (ic * h_out + iy) * w_out + ix
                                w_idx = ((oc * c_out + ic) * 3 + ky) * 3 + kx
                                acc = fp16_add(acc, fp16_mul(fmap_mid[in_idx], w2[w_idx]))
                bn2_val = bn_fp16(acc, bn2["gamma"][oc], bn2["beta"][oc], bn2["mean"][oc], bn2["var"][oc])

                if use_proj_shortcut:
                    acc_s = FP16_ZERO
                    for ic in range(c_in):
                        in_idx = (ic * h_in + (oy * stride)) * w_in + (ox * stride)
                        w_idx = oc * c_in + ic
                        acc_s = fp16_add(acc_s, fp16_mul(fmap_in[in_idx], ws[w_idx]))
                    skip_val = bn_fp16(acc_s, bns["gamma"][oc], bns["beta"][oc], bns["mean"][oc], bns["var"][oc])
                else:
                    if oc < c_in:
                        in_idx = (oc * h_in + (oy * stride)) * w_in + (ox * stride)
                        skip_val = fmap_in[in_idx]
                    else:
                        skip_val = FP16_ZERO

                fmap_out[(oc * h_out + oy) * w_out + ox] = fp16_relu(fp16_add(bn2_val, skip_val))

    return fmap_out


def resnet32_resblock_fp64(
    fmap_in_bits, w1_bits, bn1_bits, w2_bits, bn2_bits,
    h_in: int, w_in: int, c_in: int, c_out: int, stride: int,
    use_proj_shortcut: bool = False, ws_bits=None, bns_bits=None,
):
    """Pure float64 reference using the exact same quantized FP16 inputs/weights."""
    eps = 1e-5
    fmap_in = [fp16_to_float(x) for x in fmap_in_bits]
    w1 = [fp16_to_float(x) for x in w1_bits]
    w2 = [fp16_to_float(x) for x in w2_bits]
    bn1 = {k: [fp16_to_float(x) for x in v] for k, v in bn1_bits.items()}
    bn2 = {k: [fp16_to_float(x) for x in v] for k, v in bn2_bits.items()}
    if use_proj_shortcut:
        ws = [fp16_to_float(x) for x in ws_bits]
        bns = {k: [fp16_to_float(x) for x in v] for k, v in bns_bits.items()}

    h_out = (h_in + stride - 1) // stride
    w_out = (w_in + stride - 1) // stride

    fmap_mid = [0.0] * (c_out * h_out * w_out)
    for oc in range(c_out):
        for oy in range(h_out):
            for ox in range(w_out):
                acc = 0.0
                for ic in range(c_in):
                    for ky in range(3):
                        for kx in range(3):
                            iy = oy * stride + ky - 1
                            ix = ox * stride + kx - 1
                            if 0 <= iy < h_in and 0 <= ix < w_in:
                                acc += fmap_in[(ic * h_in + iy) * w_in + ix] * w1[((oc * c_in + ic) * 3 + ky) * 3 + kx]
                bn_val = bn1["gamma"][oc] * ((acc - bn1["mean"][oc]) / math.sqrt(bn1["var"][oc] + eps)) + bn1["beta"][oc]
                fmap_mid[(oc * h_out + oy) * w_out + ox] = max(0.0, bn_val)

    fmap_out = [0.0] * (c_out * h_out * w_out)
    for oc in range(c_out):
        for oy in range(h_out):
            for ox in range(w_out):
                acc = 0.0
                for ic in range(c_out):
                    for ky in range(3):
                        for kx in range(3):
                            iy = oy + ky - 1
                            ix = ox + kx - 1
                            if 0 <= iy < h_out and 0 <= ix < w_out:
                                acc += fmap_mid[(ic * h_out + iy) * w_out + ix] * w2[((oc * c_out + ic) * 3 + ky) * 3 + kx]
                bn2_val = bn2["gamma"][oc] * ((acc - bn2["mean"][oc]) / math.sqrt(bn2["var"][oc] + eps)) + bn2["beta"][oc]

                if use_proj_shortcut:
                    acc_s = 0.0
                    for ic in range(c_in):
                        acc_s += fmap_in[(ic * h_in + (oy * stride)) * w_in + (ox * stride)] * ws[oc * c_in + ic]
                    skip_val = bns["gamma"][oc] * ((acc_s - bns["mean"][oc]) / math.sqrt(bns["var"][oc] + eps)) + bns["beta"][oc]
                else:
                    if oc < c_in:
                        skip_val = fmap_in[(oc * h_in + (oy * stride)) * w_in + (ox * stride)]
                    else:
                        skip_val = 0.0

                fmap_out[(oc * h_out + oy) * w_out + ox] = max(0.0, bn2_val + skip_val)

    return fmap_out


# ---------------------------------------------------------------------------
# Vector generation & verification
# ---------------------------------------------------------------------------
CASES = [
    {
        "name": "case1_identity",
        "desc": "ResNet-32 Stage-1 Identity BasicBlock (4x4, C=4->4, stride=1, Option A)",
        "h_in": 4, "w_in": 4, "c_in": 4, "c_out": 4, "stride": 1, "proj": False, "seed": 101,
    },
    {
        "name": "case2_downsample_optA",
        "desc": "ResNet-32 Stage-2/3 Downsampling BasicBlock (6x6, C=4->8, stride=2, Option A zero-pad)",
        "h_in": 6, "w_in": 6, "c_in": 4, "c_out": 8, "stride": 2, "proj": False, "seed": 202,
    },
    {
        "name": "case3_downsample_optB",
        "desc": "ResNet-32 Downsampling BasicBlock (4x4, C=2->4, stride=2, Option B 1x1 Conv+BN)",
        "h_in": 4, "w_in": 4, "c_in": 2, "c_out": 4, "stride": 2, "proj": True, "seed": 303,
    },
]


def write_hex_file(path: Path, values):
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w") as f:
        for v in values:
            f.write(f"{v & 0xFFFF:04X}\n")


def read_hex_file(path: Path):
    with path.open("r") as f:
        return [int(line.strip(), 16) for line in f if line.strip()]


def generate_bn_params(rng: random.Random, c_out: int):
    return {
        "gamma": [float_to_fp16(rng.uniform(0.5, 1.5)) for _ in range(c_out)],
        "beta":  [float_to_fp16(rng.uniform(-0.5, 0.5)) for _ in range(c_out)],
        "mean":  [float_to_fp16(rng.uniform(-0.4, 0.4)) for _ in range(c_out)],
        "var":   [float_to_fp16(rng.uniform(0.1, 2.0)) for _ in range(c_out)],
    }


def write_bn_file(path: Path, bn):
    # Written in fixed order: gamma[0..C-1], beta[0..C-1], mean[0..C-1], var[0..C-1]
    vals = bn["gamma"] + bn["beta"] + bn["mean"] + bn["var"]
    write_hex_file(path, vals)


def generate_all(vec_root: Path):
    vec_root.mkdir(parents=True, exist_ok=True)

    # 1) Generate FP16 arithmetic unit test vectors (curated edge cases + random)
    rng = random.Random(42)
    edge_vals = [
        FP16_ZERO, 0x8000, FP16_ONE, FP16_NEG_ONE,
        float_to_fp16(0.5), float_to_fp16(-0.5),
        float_to_fp16(2.0), float_to_fp16(-2.0),
        float_to_fp16(3.14159), float_to_fp16(-3.14159),
        float_to_fp16(1e-5), float_to_fp16(100.0),
        float_to_fp16(0.00390625),  # 2^-8
        0x0100,  # smallest positive normal (2^-62)
        0x7EFF,  # largest positive normal
        0xFEFF,  # most negative normal
        FP16_POS_INF, FP16_NEG_INF, FP16_NAN,
    ]

    arith_rows = []
    # Curated pairs
    for i in range(len(edge_vals)):
        a = edge_vals[i]
        b = edge_vals[(i * 7 + 3) % len(edge_vals)]
        arith_rows.append((a, b))
    # Specific cancellation & tie-to-even pairs
    arith_rows.extend([
        (FP16_ONE, FP16_NEG_ONE),
        (0x3F00, 0x3680),  # 1.0 + 0.5*2^-8 (exact tie to even -> stays 1.0)
        (0x3F01, 0x3680),  # (1 + 2^-8) + 0.5*2^-8 (exact tie to even -> rounds up to 0x3F02)
        (0x3F00, 0xB680),  # 1.0 - 0.5*2^-8
        (0x3F00, 0xB580),  # 1.0 - 0.25*2^-8
        (0x7EFF, 0x7EFF),  # overflow to +Inf
        (0x0100, 0x0100),  # tiny * tiny -> underflow to 0
    ])
    # Random normal pairs (total 400 rows)
    while len(arith_rows) < 400:
        if len(arith_rows) < 200:
            a = float_to_fp16(rng.uniform(-16.0, 16.0))
            b = float_to_fp16(rng.uniform(-16.0, 16.0))
        else:
            sa, ea, ma = rng.randint(0, 1), rng.randint(1, 126), rng.randint(0, 255)
            sb, eb, mb = rng.randint(0, 1), max(1, min(126, ea + rng.randint(-12, 12))), rng.randint(0, 255)
            a = (sa << 15) | (ea << 8) | ma
            b = (sb << 15) | (eb << 8) | mb
        arith_rows.append((a, b))

    arith_path = vec_root / "fp16_arith_vec.txt"
    with arith_path.open("w") as f:
        for a, b in arith_rows:
            r_add = fp16_add(a, b)
            r_sub = fp16_sub(a, b)
            r_mul = fp16_mul(a, b)
            r_div = fp16_div(a, b)
            r_sqr = fp16_sqrt(a)
            r_rel = fp16_relu(a)
            f.write(f"{a:04X} {b:04X} {r_add:04X} {r_sub:04X} {r_mul:04X} {r_div:04X} {r_sqr:04X} {r_rel:04X}\n")
    print(f"[GEN] Wrote {len(arith_rows)} FP16 arithmetic vectors -> {arith_path}")

    # 2) Generate ResNet-32 residual block test cases
    for case in CASES:
        cdir = vec_root / case["name"]
        cdir.mkdir(parents=True, exist_ok=True)
        crng = random.Random(case["seed"])

        h_in, w_in, c_in, c_out, stride = (
            case["h_in"], case["w_in"], case["c_in"], case["c_out"], case["stride"]
        )
        proj = case["proj"]

        # Realistic post-ReLU / feature-map activations & Kaiming-like weights
        fmap_in = [float_to_fp16(crng.uniform(-1.5, 2.0)) for _ in range(c_in * h_in * w_in)]
        w1 = [float_to_fp16(crng.gauss(0.0, 0.35)) for _ in range(c_out * c_in * 9)]
        bn1 = generate_bn_params(crng, c_out)
        w2 = [float_to_fp16(crng.gauss(0.0, 0.35)) for _ in range(c_out * c_out * 9)]
        bn2 = generate_bn_params(crng, c_out)

        ws, bns = None, None
        if proj:
            ws = [float_to_fp16(crng.gauss(0.0, 0.5)) for _ in range(c_out * c_in)]
            bns = generate_bn_params(crng, c_out)

        golden_fp16 = resnet32_resblock_fp16(
            fmap_in, w1, bn1, w2, bn2,
            h_in, w_in, c_in, c_out, stride,
            use_proj_shortcut=proj, ws=ws, bns=bns,
        )
        golden_fp64 = resnet32_resblock_fp64(
            fmap_in, w1, bn1, w2, bn2,
            h_in, w_in, c_in, c_out, stride,
            use_proj_shortcut=proj, ws_bits=ws, bns_bits=bns,
        )

        write_hex_file(cdir / "in.hex", fmap_in)
        write_hex_file(cdir / "w1.hex", w1)
        write_bn_file(cdir / "bn1.hex", bn1)
        write_hex_file(cdir / "w2.hex", w2)
        write_bn_file(cdir / "bn2.hex", bn2)
        if proj:
            write_hex_file(cdir / "ws.hex", ws)
            write_bn_file(cdir / "bns.hex", bns)
        write_hex_file(cdir / "golden_fp16.hex", golden_fp16)
        with (cdir / "golden_fp64.txt").open("w") as f:
            for v in golden_fp64:
                f.write(f"{v:.10f}\n")

        diffs = [abs(fp16_to_float(g16) - g64) for g16, g64 in zip(golden_fp16, golden_fp64)]
        max_e = max(diffs)
        mae = sum(diffs) / len(diffs)
        print(
            f"[GEN] {case['name']}: {len(golden_fp16)} outputs | "
            f"FP16 vs FP64 MAE={mae:.5e}, MaxAbsErr={max_e:.5e}"
        )


def verify_all(vec_root: Path) -> int:
    all_ok = True
    print("=" * 80)
    print("ResNet-32 Residual Block (FP16 1-7-8) — VHDL Simulation vs Python Golden Check")
    print("=" * 80)

    for case in CASES:
        cdir = vec_root / case["name"]
        gold_path = cdir / "golden_fp16.hex"
        sim_path = cdir / "sim_out.hex"
        fp64_path = cdir / "golden_fp64.txt"

        if not sim_path.exists():
            print(f"[FAIL] {case['name']}: missing simulation output file {sim_path}")
            all_ok = False
            continue

        gold = read_hex_file(gold_path)
        sim = read_hex_file(sim_path)
        with fp64_path.open("r") as f:
            fp64 = [float(line.strip()) for line in f if line.strip()]

        if len(gold) != len(sim):
            print(f"[FAIL] {case['name']}: length mismatch (sim={len(sim)} vs golden={len(gold)})")
            all_ok = False
            continue

        mismatches = 0
        for idx, (g, s) in enumerate(zip(gold, sim)):
            if g != s:
                if mismatches < 10:
                    print(
                        f"  MISMATCH idx={idx}: VHDL=0x{s:04X} ({fp16_to_float(s):.6f}) "
                        f"vs Golden=0x{g:04X} ({fp16_to_float(g):.6f})"
                    )
                mismatches += 1

        diffs_fp64 = [abs(fp16_to_float(s) - r) for s, r in zip(sim, fp64)]
        mae_fp64 = sum(diffs_fp64) / len(diffs_fp64)
        max_fp64 = max(diffs_fp64)
        nonzero = sum(1 for s in sim if not fp16_is_zero(s))

        status = "PASS (100% BIT-EXACT)" if mismatches == 0 else f"FAIL ({mismatches} mismatches)"
        if mismatches != 0:
            all_ok = False

        print(f"\nCase: {case['name']} — {case['desc']}")
        print(f"  Status          : {status}")
        print(f"  Elements        : {len(sim)} (non-zero after ReLU: {nonzero})")
        print(f"  VHDL vs FP16    : {len(sim) - mismatches}/{len(sim)} exact bit matches")
        print(f"  VHDL vs FP64    : MAE = {mae_fp64:.5e}, Max Abs Error = {max_fp64:.5e}")
        print("  Sample outputs  :")
        for idx in range(min(5, len(sim))):
            print(
                f"    [{idx:2d}] VHDL=0x{sim[idx]:04X} ({fp16_to_float(sim[idx]):+.6f}) | "
                f"Gold_FP16=0x{gold[idx]:04X} ({fp16_to_float(gold[idx]):+.6f}) | "
                f"Ref_FP64={fp64[idx]:+.6f}"
            )

    print("\n" + "=" * 80)
    if all_ok:
        print("OVERALL RESULT: ALL CASES PASSED — VHDL OUTPUTS MATCH PYTHON GOLDEN 100% BIT-EXACT!")
        return 0
    else:
        print("OVERALL RESULT: VERIFICATION FAILED!")
        return 1


def main():
    parser = argparse.ArgumentParser(description="ResNet-32 Residual Block FP16 (1-7-8) Golden Reference")
    parser.add_argument("--self-test", action="store_true", help="Self-test FP16 arithmetic against exact math")
    parser.add_argument("--generate", action="store_true", help="Generate VHDL testbench input & golden vectors")
    parser.add_argument("--verify", action="store_true", help="Compare VHDL simulation outputs vs golden values")
    parser.add_argument(
        "--vec-dir",
        type=Path,
        default=Path(__file__).resolve().parent / "tb" / "vectors",
        help="Directory for testbench vectors",
    )
    args = parser.parse_args()

    if not (args.self_test or args.generate or args.verify):
        args.self_test = True
        args.generate = True

    if args.self_test:
        run_self_test()
    if args.generate:
        generate_all(args.vec_dir)
    if args.verify:
        sys.exit(verify_all(args.vec_dir))


if __name__ == "__main__":
    main()
