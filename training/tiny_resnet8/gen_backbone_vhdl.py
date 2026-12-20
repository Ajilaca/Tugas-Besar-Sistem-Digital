#!/usr/bin/env python3
"""Generator konstanta VHDL + referensi bit-exact untuk bagian 1-8 (conv1, 3 residual block, GAP).

Hanya dipakai di PC (tidak masuk FPGA). Menghasilkan:
  quartus/residual/backbone_const_pkg.vhd : tabel konstanta bobot+bias konvolusi (Q5.7, jadi logika) dan tabel 9 pass
  quartus/residual/tb/backbone_ref.txt    : gambar uji + sum9 (GAP) + prediksi/persen yang diharapkan

Hardware (resnet_backbone.vhd) terdiri dari 3 stage. Tiap stage = satu residual_stage_fsm + satu
residual_stage_datapath (pengali, akumulator, tabel bobot sendiri) yang menjalankan 3 pass berurutan:
  stage 1 (10x10)
    pass 0 : conv1            1->4  , 10x10, 3x3, s1, ReLU                (bagian 1)
    pass 1 : layer1.conv1     4->4  , 10x10, 3x3, s1, ReLU                (bagian 2)
    pass 2 : layer1.conv2     4->4  , 10x10, 3x3, s1, + x (identitas), ReLU (bagian 2-3)
  stage 2 (5x5)
    pass 3 : layer2.shortcut  4->8  , 10->5, 1x1, s2                      (bagian 4)
    pass 4 : layer2.conv1     4->8  , 10->5, 3x3, s2, ReLU
    pass 5 : layer2.conv2     8->8  ,  5x5 , 3x3, s1, + shortcut, ReLU    (bagian 4-5)
  stage 3 (3x3)
    pass 6 : layer3.shortcut  8->16 ,  5->3, 1x1, s2                      (bagian 6)
    pass 7 : layer3.conv1     8->16 ,  5->3, 3x3, s2, ReLU
    pass 8 : layer3.conv2    16->16 ,  3x3 , 3x3, s1, + shortcut, ReLU, GAP (bagian 6-8)
Stage berjalan bergantian (stage 2 mulai saat stage 1 selesai) karena feature map disimpan di satu
fmap_reg bersama.

Input setiap perkalian selalu >= 0 (keluaran ReLU atau gambar 0/1), jadi pengali cukup
bobot 12 bit x isi feature map 7 bit tanpa tanda (Q3.5, gambar 1 = 32). Karena nilai Q5.7 = isi << 2,
akumulator memakai skala /4:  acc' = sum(w * q) + (b << 5),  keluaran = (acc' + 16) >> 5
(sama persis dengan (acc + 64) >> 7 pada skala penuh).
BatchNorm sudah dilipat ke bobot/bias saat training (FoldedTinyResNet8), jadi tidak ada blok BN di hardware.

Tanpa blok memori M4K: bobot jadi konstanta di logika, feature map disimpan di register
(fmap_reg.vhd, 800 x 8 bit, Q3.5 = Q5.7 >> 2 dengan pembulatan, lihat simpan8 di gen_head_vhdl.py).
Dua daerah A = 0 dan B = 400. Pass residual menulis hasilnya di atas daerah shortcut (in-place):
piksel p membaca shortcut[p] lalu menimpanya, dan tidak ada pass lain yang membacanya lagi.
Urutan data (dan tabel bobot) sama dengan numpy: [channel][baris][kolom].
Pemakaian: python3 gen_backbone_vhdl.py
"""
import json
import random

import numpy as np

from gen_head_vhdl import P, REPO, SAMPLES, forward_sum9, head_ref, slv

OUT_PKG = REPO / "quartus" / "residual" / "backbone_const_pkg.vhd"
OUT_REF = REPO / "quartus" / "residual" / "tb" / "backbone_ref.txt"

FMAP_N = 800                      # jumlah register feature map (fmap_reg.vhd)
A, B = 0, 400
# (nama, src_img, in, out, res, cin, h, hout, cout, stride, k, pad, relu, res_en, gap_en, kunci bobot)
PASSES = [
    ("conv1",           1, A,       A,       A, 1, 10, 10, 4, 1, 3, 1, 1, 0, 0, "conv1"),            # gambar -> A
    ("layer1.conv1",    0, A,       B,       A, 4, 10, 10, 4, 1, 3, 1, 1, 0, 0, "layer1.conv1"),     # A -> B
    ("layer1.conv2",    0, B,       A,       A, 4, 10, 10, 4, 1, 3, 1, 0, 1, 0, "layer1.conv2"),     # B + A -> A
    ("layer2.shortcut", 0, A,       B,       A, 4, 10, 5, 8, 2, 1, 0, 0, 0, 0, "layer2.shortcut"),   # A -> B[0..199]
    ("layer2.conv1",    0, A,       B + 200, A, 4, 10, 5, 8, 2, 3, 1, 1, 0, 0, "layer2.conv1"),      # A -> B[200..399]
    ("layer2.conv2",    0, B + 200, B,       B, 8, 5, 5, 8, 1, 3, 1, 0, 1, 0, "layer2.conv2"),       # + B[0..] -> B[0..]
    ("layer3.shortcut", 0, B,       A,       A, 8, 5, 3, 16, 2, 1, 0, 0, 0, 0, "layer3.shortcut"),   # B -> A[0..143]
    ("layer3.conv1",    0, B,       A + 200, A, 8, 5, 3, 16, 2, 3, 1, 1, 0, 0, "layer3.conv1"),      # B -> A[200..343]
    ("layer3.conv2",    0, A + 200, A,       A, 16, 3, 3, 16, 1, 3, 1, 0, 1, 1, "layer3.conv2"),     # + A[0..] -> A, GAP
]


def q8(v):
    """nilai Q5.7 -> isi register feature map 8 bit (Q3.5), sama dengan fm_wdata di residual_stage_datapath.vhd"""
    return max(-128, min(127, (v + 2) >> 2))

# ---- tabel konstanta per stage: bobot 3 pass stage itu (urutan pass), lalu bias 3 pass itu ----
N_STAGE = 3
ROMS = [[] for _ in range(N_STAGE)]
W_BASE, B_BASE = [0] * len(PASSES), [0] * len(PASSES)
for st in range(N_STAGE):
    for pi in range(3 * st, 3 * st + 3):
        W_BASE[pi] = len(ROMS[st])
        ROMS[st] += [int(v) for v in P[PASSES[pi][15] + ".weight"].reshape(-1)]
    for pi in range(3 * st, 3 * st + 3):
        B_BASE[pi] = len(ROMS[st])
        ROMS[st] += [int(v) for v in P[PASSES[pi][15] + ".bias"]]
    assert len(ROMS[st]) <= 4096


def lebar_acc(st):
    """Lebar akumulator acc' stage st yang pasti cukup untuk gambar apa pun (q <= 127, gambar q = 32)."""
    m = 0
    for pi in range(3 * st, 3 * st + 3):
        w = P[PASSES[pi][15] + ".weight"].astype(np.int64).reshape(P[PASSES[pi][15] + ".weight"].shape[0], -1)
        b = P[PASSES[pi][15] + ".bias"].astype(np.int64) * 32
        q = 32 if PASSES[pi][1] else 127
        m = max(m, int((np.clip(w, 0, None).sum(1) * q + b).max()), int(-(np.clip(w, None, 0).sum(1) * q + b).min()))
    return (m + 16).bit_length() + 1                   # +16 pembulatan, +1 bit tanda


ACC_W = [lebar_acc(st) for st in range(N_STAGE)]


def sat12(v):
    return max(-2048, min(2047, v))


def hw_model(img01):
    """Meniru resnet_backbone.vhd langkah demi langkah (alamat, padding, pembulatan, GAP).
    Mengembalikan (sum9, jumlah clock perkiraan, |acc| maksimum)."""
    img = [int(c) for row in img01 for c in row]
    ram = [0] * FMAP_N                                  # isi register 8 bit (Q3.5)
    gap = [0] * 16
    clk, accmax = 0, 0
    for pi, (_, src_img, ib, ob, rb, cin, h, hout, cout, s, k, pad, relu, res_en, gap_en, _) in enumerate(PASSES):
        clk += 1                                        # PASS_INIT
        ROM = ROMS[pi // 3]
        w_row, b_ptr, out_ptr = W_BASE[pi], B_BASE[pi], 0
        for o in range(cout):
            gacc = 0
            for oy in range(hout):
                for ox in range(hout):
                    clk += 2                            # PIX_INIT + BIAS_W
                    acc = ROM[b_ptr] << 5               # acc' (skala /4)
                    w_ptr = w_row
                    for c in range(cin):
                        for ky in range(k):
                            for kx in range(k):
                                iy, ix = oy * s - pad + ky, ox * s - pad + kx
                                assert -1 <= iy <= h and -1 <= ix <= h
                                if iy < 0 or iy == h or ix < 0 or ix == h:
                                    clk += 1            # FETCH saja (padding)
                                else:
                                    addr = ib + c * h * h + iy * h + ix
                                    q = (32 if img[addr] else 0) if src_img else ram[addr]
                                    assert 0 <= q <= 127            # pengali 7 bit tanpa tanda
                                    if q == 0:
                                        clk += 2        # FETCH + MUL_START (dilewati)
                                    else:
                                        acc += q * ROM[w_ptr]
                                        clk += 10       # FETCH + MUL_START + 8 tunggu multiplier_12bit
                                    accmax = max(accmax, abs(acc))
                                    assert abs(acc) + 16 < (1 << (ACC_W[pi // 3] - 1))
                                w_ptr += 1
                    v = (acc + 16) >> 5
                    if relu:
                        v = max(v, 0)
                    v = sat12(v)
                    clk += 1                            # ROUND
                    if res_en:
                        v = sat12(max(v + (ram[rb + out_ptr] << 2), 0))
                        clk += 2                        # RES1 + RES2
                    assert ob + out_ptr < FMAP_N
                    ram[ob + out_ptr] = q8(v)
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
    print(f"model hardware == forward_sum9 untuk {len(lines)} gambar | clock terburuk {worst_clk} "
          f"(~{worst_clk / 50e3:.1f} ms @50 MHz) | |acc'| maks {worst_acc} | lebar akumulator stage {ACC_W}")

    L = ["-- DIBUAT OTOMATIS oleh training/tiny_resnet8/gen_backbone_vhdl.py. Jangan diedit manual.",
         "-- Bagian 1-8: bobot + bias konvolusi Tiny ResNet-8 (BN sudah dilipat), Q5.7 signed 12 bit,",
         "-- tabel 9 pass (3 per stage), dan lebar akumulator tiap stage. Tabel bobot jadi logika (bukan blok memori M4K).",
         "library ieee;\nuse ieee.std_logic_1164.all;\n",
         "package backbone_const_pkg is",
         "    type w_const_t is array (0 to 4095) of std_logic_vector(11 downto 0);",
         "    type int_stage_t is array (1 to 3) of integer;",
         "    -- lebar akumulator acc' per stage (cukup untuk gambar apa pun, dihitung dari bobot)",
         f"    constant ACC_W : int_stage_t := ({ACC_W[0]}, {ACC_W[1]}, {ACC_W[2]});",
         "",
         "    -- satu baris tabel = satu lapisan konvolusi",
         "    type pass_t is record",
         "        src_img  : std_logic;                      -- 1: input dari gambar switch (0 / 128)",
         "        relu     : std_logic;                      -- ReLU setelah konvolusi",
         "        res_en   : std_logic;                      -- tambah residual dari feature map lalu ReLU",
         "        gap_en   : std_logic;                      -- jumlahkan keluaran per channel (GAP, bagian 8)",
         "        in_base  : std_logic_vector(10 downto 0);  -- alamat feature map input",
         "        out_base : std_logic_vector(10 downto 0);  -- alamat feature map output",
         "        res_base : std_logic_vector(10 downto 0);  -- alamat feature map residual (shortcut)",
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
         "        w_base   : std_logic_vector(11 downto 0);  -- indeks bobot pertama di tabel stage-nya",
         "        b_base   : std_logic_vector(11 downto 0);  -- indeks bias pertama di tabel stage-nya",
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
            f"{slv(h - k + 1, 8)}, {slv(W_BASE[pi], 12)}, {slv(B_BASE[pi], 12)})")
    zero = "('0', '0', '0', '0', " + ", ".join(
        f"(others => '0')" for _ in range(16)) + ")"
    L.append("    constant PASS_TAB : pass_tab_t := (\n" + ",\n".join(ent) + f",\n        others => {zero});")
    L.append("")
    for st in range(N_STAGE):
        L.append(f"    -- tabel konstanta stage {st + 1}: bobot pass {3 * st}..{3 * st + 2} berurutan "
                 "([cout][cin][ky][kx]), lalu biasnya")
        ROM, ent = ROMS[st], []
        for pi in range(3 * st, 3 * st + 3):
            p = PASSES[pi]
            ent.append(f"        -- {p[0]}.weight mulai {W_BASE[pi]}")
            ws = ROM[W_BASE[pi]:W_BASE[pi] + P[p[15] + '.weight'].size]
            for j in range(0, len(ws), 6):
                ent.append("        " + " ".join(f"{W_BASE[pi] + j + t} => {slv(v, 12)}," for t, v in enumerate(ws[j:j + 6])))
        for pi in range(3 * st, 3 * st + 3):
            p = PASSES[pi]
            ent.append(f"        -- {p[0]}.bias mulai {B_BASE[pi]}")
            bs = ROM[B_BASE[pi]:B_BASE[pi] + P[p[15] + '.bias'].size]
            for j in range(0, len(bs), 6):
                ent.append("        " + " ".join(f"{B_BASE[pi] + j + t} => {slv(v, 12)}," for t, v in enumerate(bs[j:j + 6])))
        L.append(f"    constant W_CONST{st + 1} : w_const_t := (\n" + "\n".join(ent)
                 + "\n        others => (others => '0'));")
        L.append("")
    L.append("end package backbone_const_pkg;")
    OUT_PKG.write_text("\n".join(L) + "\n")

    with open(OUT_REF, "w") as f:
        f.write("# nama gambar100 (bit99 = kiri atas) sum9_0..sum9_15 prediksi persen\n")
        f.write("\n".join(lines) + "\n")
    print(f"tulis {OUT_PKG.relative_to(REPO)} ({'+'.join(str(len(r)) for r in ROMS)} konstanta) "
          f"dan {OUT_REF.relative_to(REPO)}")


if __name__ == "__main__":
    main()
