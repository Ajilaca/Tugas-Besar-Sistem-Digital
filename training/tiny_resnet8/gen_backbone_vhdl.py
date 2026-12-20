#!/usr/bin/env python3
"""Generator konstanta VHDL + referensi bit-exact untuk bagian 1-8 (conv1, 3 residual block, GAP).

Hanya dipakai di PC (tidak masuk FPGA). Menghasilkan:
  quartus/residual/backbone_const_pkg.vhd : ROM bobot+bias konvolusi (Q5.7) dan tabel 9 pass
  quartus/residual/tb/backbone_ref.txt    : gambar uji + sum9 (GAP) + prediksi/persen yang diharapkan

Hardware (resnet_backbone.vhd) menjalankan 9 pass konvolusi berurutan memakai satu pengali:
  pass 0 : conv1            1->4  , 10x10, 3x3, s1, ReLU                (bagian 1, Stage 1)
  pass 1 : layer1.conv1     4->4  , 10x10, 3x3, s1, ReLU                (bagian 2, Stage 2)
  pass 2 : layer1.conv2     4->4  , 10x10, 3x3, s1, + x (identitas), ReLU (bagian 2-3)
  pass 3 : layer2.shortcut  4->8  , 10->5, 1x1, s2                      (bagian 4, Stage 3)
  pass 4 : layer2.conv1     4->8  , 10->5, 3x3, s2, ReLU
  pass 5 : layer2.conv2     8->8  ,  5x5 , 3x3, s1, + shortcut, ReLU    (bagian 4-5)
  pass 6 : layer3.shortcut  8->16 ,  5->3, 1x1, s2                      (bagian 6, Stage 4)
  pass 7 : layer3.conv1     8->16 ,  5->3, 3x3, s2, ReLU
  pass 8 : layer3.conv2    16->16 ,  3x3 , 3x3, s1, + shortcut, ReLU, GAP (bagian 6-8)
BatchNorm sudah dilipat ke bobot/bias saat training (FoldedTinyResNet8), jadi tidak ada blok BN di hardware.

Feature map disimpan di RAM 2048 x 12 bit, tiga daerah: R0 = 0, R1 = 400, R2 = 800.
Urutan data di RAM (dan di ROM bobot) sama dengan numpy: [channel][baris][kolom].
Pemakaian: python3 gen_backbone_vhdl.py
"""
import json
import random

import numpy as np

from gen_head_vhdl import P, REPO, SAMPLES, forward_sum9, head_ref, slv

OUT_PKG = REPO / "quartus" / "residual" / "backbone_const_pkg.vhd"
OUT_REF = REPO / "quartus" / "residual" / "tb" / "backbone_ref.txt"

R0, R1, R2 = 0, 400, 800
# (nama, src_img, in, out, res, cin, h, hout, cout, stride, k, pad, relu, res_en, gap_en, kunci bobot)
PASSES = [
    ("conv1",           1, R0, R0, R0, 1, 10, 10, 4, 1, 3, 1, 1, 0, 0, "conv1"),
    ("layer1.conv1",    0, R0, R1, R0, 4, 10, 10, 4, 1, 3, 1, 1, 0, 0, "layer1.conv1"),
    ("layer1.conv2",    0, R1, R2, R0, 4, 10, 10, 4, 1, 3, 1, 0, 1, 0, "layer1.conv2"),
    ("layer2.shortcut", 0, R2, R0, R0, 4, 10, 5, 8, 2, 1, 0, 0, 0, 0, "layer2.shortcut"),
    ("layer2.conv1",    0, R2, R1, R0, 4, 10, 5, 8, 2, 3, 1, 1, 0, 0, "layer2.conv1"),
    ("layer2.conv2",    0, R1, R2, R0, 8, 5, 5, 8, 1, 3, 1, 0, 1, 0, "layer2.conv2"),
    ("layer3.shortcut", 0, R2, R0, R0, 8, 5, 3, 16, 2, 1, 0, 0, 0, 0, "layer3.shortcut"),
    ("layer3.conv1",    0, R2, R1, R0, 8, 5, 3, 16, 2, 3, 1, 1, 0, 0, "layer3.conv1"),
    ("layer3.conv2",    0, R1, R2, R0, 16, 3, 3, 16, 1, 3, 1, 0, 1, 1, "layer3.conv2"),
]

# ---- susun ROM: semua bobot konvolusi (urutan pass), lalu semua bias ----
ROM, W_BASE, B_BASE = [], [], []
for p in PASSES:
    W_BASE.append(len(ROM))
    ROM += [int(v) for v in P[p[15] + ".weight"].reshape(-1)]
for p in PASSES:
    B_BASE.append(len(ROM))
    ROM += [int(v) for v in P[p[15] + ".bias"]]
assert len(ROM) <= 8192


def sat12(v):
    return max(-2048, min(2047, v))


def hw_model(img01):
    """Meniru resnet_backbone.vhd langkah demi langkah (alamat, padding, pembulatan, GAP).
    Mengembalikan (sum9, jumlah clock perkiraan, |acc| maksimum)."""
    img = [int(c) for row in img01 for c in row]
    ram = [0] * 2048
    gap = [0] * 16
    clk, accmax = 0, 0
    for pi, (_, src_img, ib, ob, rb, cin, h, hout, cout, s, k, pad, relu, res_en, gap_en, _) in enumerate(PASSES):
        clk += 1                                        # PASS_INIT
        w_row, b_ptr, out_ptr = W_BASE[pi], B_BASE[pi], 0
        for o in range(cout):
            gacc = 0
            for oy in range(hout):
                for ox in range(hout):
                    clk += 2                            # PIX_INIT + BIAS_W
                    acc = ROM[b_ptr] << 7
                    w_ptr = w_row
                    for c in range(cin):
                        for ky in range(k):
                            for kx in range(k):
                                iy, ix = oy * s - pad + ky, ox * s - pad + kx
                                assert -1 <= iy <= h and -1 <= ix <= h
                                if iy < 0 or iy == h or ix < 0 or ix == h:
                                    clk += 1            # FETCH saja (padding)
                                else:
                                    addr = (ib + c * h * h + iy * h + ix) & 2047
                                    a = (128 if img[addr] else 0) if src_img else ram[addr]
                                    assert a >= 0
                                    if a == 0:
                                        clk += 2        # FETCH + MUL (dilewati)
                                    else:
                                        acc += a * ROM[w_ptr]
                                        clk += 17       # FETCH + MUL + 15 tunggu mul_seq
                                    accmax = max(accmax, abs(acc))
                                w_ptr += 1
                    v = (acc + 64) >> 7
                    if relu:
                        v = max(v, 0)
                    v = sat12(v)
                    clk += 1                            # ROUND
                    if res_en:
                        v = sat12(max(v + ram[rb + out_ptr], 0))
                        clk += 2                        # RES1 + RES2
                    ram[ob + out_ptr] = v
                    clk += 1                            # WRITE
                    if gap_en:
                        gacc += v
                    out_ptr += 1
            if gap_en:
                gap[o] = min(gacc, 8191)
            w_row = w_ptr
            b_ptr += 1
    return np.array(gap), clk, accmax


def test_images():
    """30 sampel asli + gambar tambahan (sampel dengan 3 piksel dibalik, kosong, penuh, papan catur, acak)."""
    samples = json.load(open(SAMPLES))["samples"]
    out = []
    for n, sm in enumerate(samples):
        out.append((f"sampel{n:02d}_digit{sm['digit']}", sm["bitstring_100"]))
    rnd = random.Random(2002)
    for n in range(0, 30, 3):
        b = list(samples[n]["bitstring_100"])
        for p in rnd.sample(range(100), 3):
            b[p] = "1" if b[p] == "0" else "0"
        out.append((f"sampel{n:02d}_ubah3", "".join(b)))
    out.append(("kosong", "0" * 100))
    out.append(("penuh", "1" * 100))
    out.append(("catur", "".join("1" if (i // 10 + i % 10) % 2 else "0" for i in range(100))))
    for n in range(3):
        out.append((f"acak{n}", "".join("1" if rnd.random() < 0.3 else "0" for _ in range(100))))
    return out


def main():
    lines = []
    worst_clk, worst_acc = 0, 0
    for name, bits in test_images():
        img = [[int(c) for c in bits[r * 10:(r + 1) * 10]] for r in range(10)]
        ref = forward_sum9(img)
        hw, clk, accmax = hw_model(img)
        assert (np.minimum(ref, 8191) == hw).all(), name
        assert ref.max() < 8192, name            # bila lewat, hardware jenuh di 8191 (MNIST maks 3672)
        worst_clk, worst_acc = max(worst_clk, clk), max(worst_acc, accmax)
        _, idx, pct, _, _ = head_ref(hw)
        lines.append(f"{name} {bits} " + " ".join(str(int(v)) for v in hw) + f" {idx} {pct}")
        print(f"{name:20s} prediksi {idx} {pct:2d}%  ~{clk:7d} clock  |acc|maks {accmax}")
    assert worst_acc < (1 << 25)
    print(f"model hardware == forward_sum9 untuk {len(lines)} gambar | clock terburuk {worst_clk} "
          f"(~{worst_clk / 50e3:.1f} ms @50 MHz) | |acc| maks {worst_acc} (< 2^25)")

    L = ["-- DIBUAT OTOMATIS oleh training/tiny_resnet8/gen_backbone_vhdl.py. Jangan diedit manual.",
         "-- Bagian 1-8: bobot + bias konvolusi Tiny ResNet-8 (BN sudah dilipat), Q5.7 signed 12 bit,",
         "-- dan tabel 9 pass yang dijalankan resnet_backbone.vhd.",
         "library ieee;\nuse ieee.std_logic_1164.all;\n",
         "package backbone_const_pkg is",
         "    type w_rom_t is array (0 to 8191) of std_logic_vector(11 downto 0);",
         "",
         "    -- satu baris tabel = satu lapisan konvolusi",
         "    type pass_t is record",
         "        src_img  : std_logic;                      -- 1: input dari gambar switch (0 / 128)",
         "        relu     : std_logic;                      -- ReLU setelah konvolusi",
         "        res_en   : std_logic;                      -- tambah residual dari RAM lalu ReLU",
         "        gap_en   : std_logic;                      -- jumlahkan keluaran per channel (GAP, bagian 8)",
         "        in_base  : std_logic_vector(10 downto 0);  -- alamat RAM input",
         "        out_base : std_logic_vector(10 downto 0);  -- alamat RAM output",
         "        res_base : std_logic_vector(10 downto 0);  -- alamat RAM residual (shortcut)",
         "        cin_m1   : std_logic_vector(3 downto 0);   -- jumlah channel input - 1",
         "        cout_m1  : std_logic_vector(3 downto 0);   -- jumlah channel output - 1",
         "        hout_m1  : std_logic_vector(3 downto 0);   -- ukuran output - 1",
         "        k_m1     : std_logic_vector(1 downto 0);   -- ukuran kernel - 1 (2 = 3x3, 0 = 1x1)",
         "        h_in     : std_logic_vector(4 downto 0);   -- ukuran input (batas padding)",
         "        hh       : std_logic_vector(10 downto 0);  -- H*H (loncatan alamat per channel)",
         "        row_init : std_logic_vector(11 downto 0);  -- alamat piksel kiri atas = -(pad*H + pad)",
         "        row_step : std_logic_vector(11 downto 0);  -- stride*H (loncatan alamat per baris output)",
         "        stride   : std_logic_vector(4 downto 0);",
         "        pad_neg  : std_logic_vector(4 downto 0);   -- -pad",
         "        koff_row : std_logic_vector(7 downto 0);   -- H - K + 1 (pindah baris kernel)",
         "        w_base   : std_logic_vector(12 downto 0);  -- alamat ROM bobot pertama",
         "        b_base   : std_logic_vector(12 downto 0);  -- alamat ROM bias pertama",
         "    end record;",
         "    type pass_tab_t is array (0 to 15) of pass_t;",
         f"    constant N_PASS : integer := {len(PASSES)};",
         ""]
    ent = []
    for pi, (name, si, ib, ob, rb, cin, h, hout, cout, s, k, pad, relu, res_en, gap_en, _) in enumerate(PASSES):
        ent.append(
            f"        -- pass {pi}: {name}  {cin}x{h}x{h} -> {cout}x{hout}x{hout}, {k}x{k}, stride {s}"
            + (", ReLU" if relu else "") + (", + residual, ReLU" if res_en else "") + (", GAP" if gap_en else "") + "\n"
            f"        {pi} => ('{si}', '{relu}', '{res_en}', '{gap_en}', {slv(ib, 11)}, {slv(ob, 11)}, {slv(rb, 11)},\n"
            f"              {slv(cin - 1, 4)}, {slv(cout - 1, 4)}, {slv(hout - 1, 4)}, {slv(k - 1, 2)}, {slv(h, 5)}, "
            f"{slv(h * h, 11)},\n"
            f"              {slv(-(pad * h + pad), 12)}, {slv(s * h, 12)}, {slv(s, 5)}, {slv(-pad, 5)}, "
            f"{slv(h - k + 1, 8)}, {slv(W_BASE[pi], 13)}, {slv(B_BASE[pi], 13)})")
    zero = "('0', '0', '0', '0', " + ", ".join(
        f"(others => '0')" for _ in range(16)) + ")"
    L.append("    constant PASS_TAB : pass_tab_t := (\n" + ",\n".join(ent) + f",\n        others => {zero});")
    L.append("")
    L.append("    -- ROM: bobot pass 0..8 berurutan ([cout][cin][ky][kx]), lalu bias pass 0..8")
    ent = []
    for pi, p in enumerate(PASSES):
        ent.append(f"        -- {p[0]}.weight mulai {W_BASE[pi]}")
        ws = ROM[W_BASE[pi]:W_BASE[pi] + P[p[15] + '.weight'].size]
        for j in range(0, len(ws), 6):
            ent.append("        " + " ".join(f"{W_BASE[pi] + j + t} => {slv(v, 12)}," for t, v in enumerate(ws[j:j + 6])))
    for pi, p in enumerate(PASSES):
        ent.append(f"        -- {p[0]}.bias mulai {B_BASE[pi]}")
        bs = ROM[B_BASE[pi]:B_BASE[pi] + P[p[15] + '.bias'].size]
        for j in range(0, len(bs), 6):
            ent.append("        " + " ".join(f"{B_BASE[pi] + j + t} => {slv(v, 12)}," for t, v in enumerate(bs[j:j + 6])))
    L.append("    constant W_ROM : w_rom_t := (\n" + "\n".join(ent) + "\n        others => (others => '0'));")
    L.append("end package backbone_const_pkg;")
    OUT_PKG.write_text("\n".join(L) + "\n")

    with open(OUT_REF, "w") as f:
        f.write("# nama gambar100 (bit99 = kiri atas) sum9_0..sum9_15 prediksi persen\n")
        f.write("\n".join(lines) + "\n")
    print(f"tulis {OUT_PKG.relative_to(REPO)} ({len(ROM)} entri ROM) dan {OUT_REF.relative_to(REPO)}")


if __name__ == "__main__":
    main()
