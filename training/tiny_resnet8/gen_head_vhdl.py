#!/usr/bin/env python3
"""Generator konstanta VHDL + referensi bit-exact untuk bagian 9-11 (FC, softmax, final prediction).

Hanya dipakai di PC (tidak masuk FPGA). Menghasilkan:
  quartus/residual/head_const_pkg.vhd  : bobot/bias FC (Q5.7), ROM 30 sampel uji (sum9 hasil GAP)
  quartus/residual/tb/head_ref.txt     : nilai yang diharapkan per sampel (logit, idx, persen) untuk testbench

Inferensi integer di sini meniru export_q57_gap_sum.py (tanpa torch):
  conv: acc = sum(a*w) + (b<<7); out = (acc+64)>>7; ReLU; clamp [-2048,2047]
  simpan feature map: 8 bit Q3.5 = clamp((out+2)>>2, -128, 127), dibaca lagi sebagai << 2
  GAP : sum9 (tanpa dibagi 9, fc.weight sudah /9)
  FC  : logit = sum9 . w + (b<<7)   (skala 2^14, tanpa >>7)

Model softmax hardware (harus sama dengan softmax_pct.vhd):
  k_j  = (zmax - z_j + 256) >> 9, clamp 255          (langkah 1/32)
  E[k] = 32768 * exp(-k/32) dihitung CORDIC hiperbolik (exp_cordic.vhd, bit-exact di cordic_exp()):
         k/32 = q*ln2 + r (0 <= r < ln2), e^-r = cosh(-r) + sinh(-r) dari cordic_hyp (Q3.17, 16 stage),
         E = round(e^-r * 2^15 / 2^q);  k = 0 -> E = 32768 (e^0 = 1 persis)
  S    = sum_j E[k_j]
  pct  = floor((100*32768 + S>>1) / S), clamp 99
Pemakaian: python3 gen_head_vhdl.py
"""
import json
import math
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[1]
NPZ = HERE / "weights_q57" / "tiny_resnet8_q57_gap_sum.npz"
SAMPLES = REPO / "training" / "samples" / "all_samples.json"
OUT_PKG = REPO / "quartus" / "residual" / "head_const_pkg.vhd"
OUT_REF = REPO / "quartus" / "residual" / "tb" / "head_ref.txt"

W = np.load(NPZ)
P = {k: W[k].astype(np.int64) for k in W.files}


def conv_q57(x, w, b, stride, pad, relu):
    c, h, wd = x.shape
    o, _, k, _ = w.shape
    xp = np.pad(x, ((0, 0), (pad, pad), (pad, pad)))
    ho = (h + 2 * pad - k) // stride + 1
    wo = (wd + 2 * pad - k) // stride + 1
    acc = np.zeros((o, ho, wo), dtype=np.int64)
    for oy in range(ho):
        for ox in range(wo):
            patch = xp[:, oy * stride:oy * stride + k, ox * stride:ox * stride + k]
            acc[:, oy, ox] = np.tensordot(w, patch, axes=([1, 2, 3], [0, 1, 2]))
    acc += (b << 7)[:, None, None]
    out = (acc + 64) >> 7
    if relu:
        out = np.maximum(out, 0)
    return np.clip(out, -2048, 2047)


def simpan8(x):
    """Feature map disimpan 8 bit (Q3.5) di register, bukan blok memori M4K:
    q = clamp((x + 2) >> 2, -128, 127), lalu dibaca kembali sebagai Q5.7 (q << 2)."""
    return np.clip((x + 2) >> 2, -128, 127) << 2


def forward_sum9(img01):
    """img01: 10x10 nilai 0/1 -> input Q5.7 (0 atau 128). Hasil: sum9 (16 nilai, Q7.7).
    Semua nilai yang disimpan di feature map (lalu dibaca lagi) melewati simpan8().
    Keluaran layer3 langsung dijumlahkan GAP dalam 12 bit, tidak disimpan."""
    h = (np.asarray(img01, dtype=np.int64) * 128)[None]
    h = simpan8(conv_q57(h, P["conv1.weight"], P["conv1.bias"], 1, 1, True))
    for st, s in [("layer1", 1), ("layer2", 2), ("layer3", 2)]:
        o1 = simpan8(conv_q57(h, P[f"{st}.conv1.weight"], P[f"{st}.conv1.bias"], s, 1, True))
        o2 = conv_q57(o1, P[f"{st}.conv2.weight"], P[f"{st}.conv2.bias"], 1, 1, False)
        sc = simpan8(conv_q57(h, P[f"{st}.shortcut.weight"], P[f"{st}.shortcut.bias"], 2, 0, False)) if s == 2 else h
        h = np.clip(np.maximum(o2 + sc, 0), -2048, 2047)
        if st != "layer3":
            h = simpan8(h)
    return h.sum(axis=(1, 2))


# ---- model bit-exact cordic_hyp (branch main, src/cordic_hyp.vhd) + exp_cordic.vhd ----
CW, CFRAC, CSTAGES = 20, 17, 16
LN2_Q17 = round(math.log(2) * (1 << CFRAC))          # 90852


def _shift_of(k):
    s, rep = 1, False
    for _ in range(k):
        if s in (4, 13, 40) and not rep:
            rep = True
        else:
            rep, s = False, s + 1
    return s


def _wrap(v, n=CW):
    v &= (1 << n) - 1
    return v - (1 << n) if v >> (n - 1) else v


_GAIN = 1.0
for _k in range(CSTAGES):
    _GAIN *= math.sqrt(1.0 - 2.0 ** (-2 * _shift_of(_k)))
_X0 = round((1.0 / _GAIN) * (1 << CFRAC))
_AT = [round(0.5 * math.log((1 + 2.0 ** -_shift_of(k)) / (1 - 2.0 ** -_shift_of(k))) * (1 << CFRAC))
       for k in range(CSTAGES)]


def cordic_hyp(z):
    """cosh(z), sinh(z) dalam Q3.17, sama persis dengan pipeline cordic_hyp.vhd."""
    x, y = _X0, 0
    for k in range(CSTAGES):
        sh = _shift_of(k)
        if z >= 0:
            x, y, z = _wrap(x + (y >> sh)), _wrap(y + (x >> sh)), _wrap(z - _AT[k])
        else:
            x, y, z = _wrap(x - (y >> sh)), _wrap(y - (x >> sh)), _wrap(z + _AT[k])
    return x, y


def cordic_exp(k):
    """E = 32768 * e^(-k/32), sama persis dengan exp_cordic.vhd."""
    if k == 0:
        return 32768
    rem, q = k << 12, 0                                 # k/32 dalam Q?.17
    while rem >= LN2_Q17:                               # reduksi range: kurangi ln2 berulang
        rem, q = rem - LN2_Q17, q + 1
    c, sh = cordic_hyp(-rem)
    e = c + sh                                          # e^-r, Q3.17
    n = q + 2                                           # Q3.17 -> Q1.15 (>>2) lalu /2^q
    return ((e >> (n - 1)) + 1) >> 1                    # pembulatan: round(e / 2^n)


EXP_CORDIC = [cordic_exp(k) for k in range(256)]


def head_ref(sum9):
    logits = sum9 @ P["fc.weight"].T + (P["fc.bias"] << 7)
    zmax = int(logits.max())
    idx = int(np.argmax(logits))  # indeks pertama jika seri (sama dengan perbandingan '<' ketat)
    s = 0
    for z in logits:
        k = min((zmax - int(z) + 256) >> 9, 255)
        s += EXP_CORDIC[k]
    pct = min((100 * 32768 + (s >> 1)) // s, 99)
    f = np.exp((logits - zmax) / 16384.0)
    return [int(v) for v in logits], idx, int(pct), s, float(100 * f.max() / f.sum())


def slv(v, n):
    return f'"{(v & ((1 << n) - 1)):0{n}b}"'


def main():
    samples = json.load(open(SAMPLES))["samples"]
    rows, refs, correct = [], [], 0
    for sm in samples:
        bits = sm["bitstring_100"]
        img = [[int(c) for c in bits[r * 10:(r + 1) * 10]] for r in range(10)]
        label = int(sm["digit"])
        s9 = forward_sum9(img)
        assert s9.max() < 8192 and s9.min() >= 0
        logits, idx, pct, ssum, pf = head_ref(s9)
        correct += idx == label
        rows.append((s9, label))
        refs.append((label, idx, pct, ssum, pf, logits))

    fw = P["fc.weight"]  # (10,16)
    fb = P["fc.bias"]
    L = []
    L.append("-- DIBUAT OTOMATIS oleh training/tiny_resnet8/gen_head_vhdl.py. Jangan diedit manual.")
    L.append("library ieee;\nuse ieee.std_logic_1164.all;\nuse ieee.numeric_std.all;\n")
    L.append("package head_const_pkg is")
    L.append("    -- FC: alamat = kelas*16 + input (8 bit, kelas 0..9, input 0..15), Q5.7 signed 12 bit, sudah /9")
    L.append("    type fc_w_rom_t is array (0 to 255) of std_logic_vector(11 downto 0);")
    L.append("    type fc_b_rom_t is array (0 to 15) of std_logic_vector(11 downto 0);")
    L.append("    type gap_rom_t is array (0 to 31, 0 to 15) of std_logic_vector(13 downto 0);")
    L.append("    type label_rom_t is array (0 to 31) of std_logic_vector(3 downto 0);")
    L.append("    type img_rom_t is array (0 to 31) of std_logic_vector(99 downto 0);")
    L.append("    constant N_SAMPLES : integer := %d;" % len(rows))
    ent = []
    for j in range(10):
        for i in range(16):
            ent.append(f"        {j * 16 + i} => {slv(int(fw[j, i]), 12)}")
    L.append("    constant FC_W_ROM : fc_w_rom_t := (\n" + ",\n".join(ent) + ",\n        others => (others => '0'));")
    ent = [f"        {j} => {slv(int(fb[j]), 12)}" for j in range(10)]
    L.append("    constant FC_B_ROM : fc_b_rom_t := (\n" + ",\n".join(ent) + ",\n        others => (others => '0'));")
    L.append("    -- 30 sampel biner (training/samples), sum9 hasil GAP dari inferensi integer bagian 1-8")
    ent = []
    for n, (s9, _) in enumerate(rows):
        ent.append(f"        {n} => (" + ", ".join(slv(int(v), 14) for v in s9) + ")")
    L.append("    constant GAP_ROM : gap_rom_t := (\n" + ",\n".join(ent) + ",\n        others => (others => (others => '0')));")
    ent = [f"        {n} => {slv(lab, 4)}" for n, (_, lab) in enumerate(rows)]
    L.append("    constant LABEL_ROM : label_rom_t := (\n" + ",\n".join(ent) + ",\n        others => \"1111\");")
    L.append("    -- gambar 10x10 biner tiap sampel: bit 99 = baris 0 kolom 0 (kiri atas), bit 0 = baris 9 kolom 9.")
    L.append("    -- baris r = bit (99-10r) downto (90-10r); di dalam baris, kolom 0 = SW9 ... kolom 9 = SW0")
    ent = [f'        {n} => "{sm["bitstring_100"]}"' for n, sm in enumerate(samples)]
    L.append("    constant IMG_ROM : img_rom_t := (\n" + ",\n".join(ent) + ",\n        others => (others => '1'));")
    L.append("end package head_const_pkg;")
    OUT_PKG.write_text("\n".join(L) + "\n")

    OUT_REF.parent.mkdir(parents=True, exist_ok=True)
    with open(OUT_REF.parent / "exp_ref.txt", "w") as f:
        f.write("# k E_cordic E_ideal   (E = 32768*e^(-k/32))\n")
        for k, e in enumerate(EXP_CORDIC):
            f.write(f"{k} {e} {round(32768 * math.exp(-k / 32))}\n")
    with open(OUT_REF, "w") as f:
        f.write("# sample label idx pct S logit0..logit9   (pct_float hanya info)\n")
        for n, (lab, idx, pct, ssum, pf, lg) in enumerate(refs):
            f.write(f"{n} {lab} {idx} {pct} {ssum} " + " ".join(map(str, lg)) + "\n")
    for n, (lab, idx, pct, ssum, pf, lg) in enumerate(refs):
        print(f"sampel {n:2d}: label {lab} prediksi {idx} {'OK ' if lab == idx else 'SALAH'} pct_hw {pct:2d}  pct_float {pf:6.2f}")
    print(f"benar {correct}/{len(rows)} | tulis {OUT_PKG.relative_to(REPO)} dan {OUT_REF.relative_to(REPO)}")


if __name__ == "__main__":
    main()
