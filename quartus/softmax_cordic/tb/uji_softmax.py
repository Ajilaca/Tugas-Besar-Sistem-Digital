#!/usr/bin/env python3
"""Test vector dinamis softmax CORDIC: masukkan 10 bilangan, jalankan top-level board di ModelSim,
bandingkan HEX dengan model Python bit-exact dan softmax eksak, simpan waveform sebagai PNG.

  python3 uji_softmax.py                         ketik/tempel 10 bilangan di terminal
  python3 uji_softmax.py 5 0 0 0 0 0 0 0 0 0     langsung dari argumen
  python3 uji_softmax.py vektor/contoh.txt       dari file (boleh banyak baris = banyak vektor)
  python3 uji_softmax.py --acak 20               20 vektor acak
  python3 uji_softmax.py --acak 5 --seed 3       acak yang bisa diulang

Satu vektor = 10 bilangan bertanda -512..511 (spasi atau koma), urutan sama dengan urutan tekan KEY1;
bilangan pertama adalah x0 yang peluangnya ditampilkan. Opsional sebelum tiap vektor: "nama: ...".
Baris yang diawali # diabaikan.

Hasil di hasil/<nama>/: <vektor>_waveform.png (seluruh proses), <vektor>_exp_zoom.png (CORDIC
hiperbolik untuk x0), <vektor>_bagi_zoom.png (CORDIC linear E0/S), gelombang.vcd, gelombang.wlf,
transcript.txt.
"""
import argparse
import math
import os
import random
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path

TB = Path(__file__).resolve().parent
import gelombang_png as gp                      # noqa: E402
from gen_vektor import softmax_hw              # noqa: E402

T = "/tb_uji_softmax"
D = T + "/dut"
DP = D + "/u_dp"
ST = D + "/u_fsm/st"


# ------------------------------------------------------------------ membaca vektor
def baca_vektor(teks, asal, nama_awal):
    hasil, nama = [], None
    for no, ln in enumerate(teks.splitlines(), 1):
        ln = ln.strip()
        if not ln or ln.startswith("#"):
            continue
        m = re.match(r"nama\s*[:=]\s*(\S.*)$", ln, re.I)
        if m:
            nama = m.group(1)
            continue
        try:
            x = [int(v) for v in re.split(r"[\s,;]+", ln) if v]
        except ValueError:
            sys.exit(f"{asal} baris {no}: harus bilangan bulat, ditemukan '{ln}'")
        if len(x) != 10:
            sys.exit(f"{asal} baris {no}: harus 10 bilangan, ditemukan {len(x)}")
        if any(not -512 <= v <= 511 for v in x):
            sys.exit(f"{asal} baris {no}: nilai harus -512..511 (SW 10 bit bertanda)")
        hasil.append((nama, x))
        nama = None
    if not hasil:
        sys.exit(f"{asal}: tidak ada vektor")
    return [(n or (nama_awal if len(hasil) == 1 else f"{nama_awal}_{i}"), x) for i, (n, x) in enumerate(hasil)]


def ketik():
    if not sys.stdin.isatty():
        return baca_vektor(sys.stdin.read(), "stdin", "vektor")
    print("Masukkan 10 bilangan -512..511 (pisahkan spasi), lalu Enter:")
    try:
        return baca_vektor(input(), "ketikan", "vektor")
    except EOFError:
        sys.exit("tidak ada input")


def acak(n, seed):
    rnd = random.Random(seed)
    out = []
    for k in range(n):
        r = rnd.choice([3, 8, 20, 600])
        out.append((f"acak_{k}", [rnd.randint(max(-512, -r), min(511, r)) for _ in range(10)]))
    return out


def eksak(x):
    m = max(x)
    return math.exp(x[0] - m) / sum(math.exp(v - m) for v in x) * 10000


# ------------------------------------------------------------------ ModelSim
def cari_vsim(pilihan):
    for p in (pilihan, os.environ.get("VSIM"), shutil.which("vsim"),
              "/data/altera_lite/modelsim_13.0sp1/modelsim_ase/bin/vsim",
              "C:/altera/13.0sp1/modelsim_ase/win32aloem/vsim.exe"):
        if p and Path(p).exists():
            return str(p)
    sys.exit("vsim (ModelSim) tidak ditemukan. Tambahkan ke PATH atau pakai --vsim <path>.")


def simulasi(vsim, out):
    rel = out.relative_to(TB).as_posix()
    p = subprocess.Popen([vsim, "-c", "-l", f"{rel}/transcript.txt", "-do", f"set OUT {rel}; do uji_softmax.do"],
                         cwd=TB, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                         text=True, errors="replace")
    for ln in p.stdout:
        s = re.sub(r"^# ?", "", ln.rstrip())
        if s.startswith(("=== Sampel", "    HEX")) or re.search(r"\*\* (Error|Fatal|Failure)|Unable to", s):
            print(s.replace("** Note: ", ""), flush=True)
    if p.wait() or not (out / "hasil.txt").exists():
        sys.exit(f"Simulasi gagal. Lihat {out / 'transcript.txt'}")


# ------------------------------------------------------------------ waveform
def susun_baris(out):
    j = gp.baca_vcd(out / "gelombang_mentah.vcd")
    state = []
    for ln in (out / "state.txt").read_text().splitlines():
        t, s = ln.split()
        s = s.replace("s_", "").replace("S_", "").upper()
        if not state or state[-1][1] != s:
            state.append((int(t), s))

    def b(nama, i, label):
        return (label, gp.ambil_bit(j[nama], i), "logic")

    ringkas = [
        ("divider", "Input (SW + KEY1)"),
        b(T + "/KEY", 3, T + "/KEY(0)"), b(T + "/KEY", 2, T + "/KEY(1)"),
        (T + "/SW", j[T + "/SW"], "decimal"),
        (D + "/key1_p", j[D + "/key1_p"], "logic"),
        (D + "/u_in/cnt", j[D + "/u_in/cnt"], "unsigned"),
        (D + "/u_in/xmax", j[D + "/u_in/xmax"], "decimal"),
        ("divider", "FSM"),
        (ST, state, "teks"),
        (D + "/busy", j[D + "/busy"], "logic"),
        (D + "/done", j[D + "/done"], "logic"),
        (DP + "/j", j[DP + "/j"], "unsigned"),
        (DP + "/s", j[DP + "/s"], "decimal"),
        (DP + "/e0", j[DP + "/e0"], "decimal"),
        ("divider", "Output"),
        (DP + "/p", j[DP + "/p"], "unsigned"),
        *[(f"{T}/HEX{i}", j[f"{T}/HEX{i}"], "binary") for i in (3, 2, 1, 0)],
    ]
    detail = [
        ("divider", "CORDIC iteratif (1 tahap)"),
        (T + "/CLOCK_50", j[T + "/CLOCK_50"], "logic"),
        (ST, state, "teks"),
        (DP + "/j", j[DP + "/j"], "unsigned"),
        (DP + "/d", j[DP + "/d"], "decimal"),
        (DP + "/r", j[DP + "/r"], "unsigned"),
        (DP + "/q", j[DP + "/q"], "unsigned"),
        (DP + "/m", j[DP + "/m"], "logic"),
        (DP + "/i", j[DP + "/i"], "unsigned"),
        (DP + "/x", j[DP + "/x"], "decimal"),
        (DP + "/y", j[DP + "/y"], "decimal"),
        (DP + "/z", j[DP + "/z"], "decimal"),
        (DP + "/e", j[DP + "/e"], "decimal"),
        (DP + "/s", j[DP + "/s"], "decimal"),
        (DP + "/e0", j[DP + "/e0"], "decimal"),
        (DP + "/p", j[DP + "/p"], "unsigned"),
    ]
    return ringkas, detail, state


def buat_gambar(out, vektor, hasil):
    ringkas, detail, state = susun_baris(out)
    now = max(h["t_selesai"] for h in hasil) + 1000
    ada = {b[0] for b in ringkas}
    gp.tulis_vcd(out / "gelombang.vcd", ringkas + [b for b in detail if b[0] == "divider" or b[0] not in ada], now)
    berkas = []
    for h in hasil:
        nama, x = vektor[h["no"]]
        judul = f"{nama}: x = {' '.join(map(str, x))}  ->  HEX {h['hex']:04d} (p[0] = {h['hex'] / 100:.2f} %)"
        p = out / f"{nama}_waveform.png"
        gp.gambar_wave(p, ringkas, h["t_mulai"] - 200, h["t_selesai"] + 600, h["t_selesai"], now, judul)
        berkas.append(p)
        dalam = [(t, s) for t, s in state if h["t_mulai"] <= t <= h["t_selesai"]]
        hset = next((t for t, s in dalam if s == "HSET"), None)
        acc = next((t for t, s in dalam if s == "ACC"), None)
        if hset is not None and acc is not None:
            p = out / f"{nama}_exp_zoom.png"
            gp.gambar_wave(p, detail, hset - 140, acc + 60, acc, now, judul + "  [e^(x0 - xmax), j = 0]")
            berkas.append(p)
        dset = next((t for t, s in dalam if s == "DSET"), None)
        if dset is not None:
            p = out / f"{nama}_bagi_zoom.png"
            gp.gambar_wave(p, detail, dset - 60, h["t_selesai"] + 60, h["t_selesai"], now,
                           judul + "  [E0 / S, CORDIC linear]")
            berkas.append(p)
    return berkas


# ------------------------------------------------------------------ utama
def main():
    ap = argparse.ArgumentParser(description="Test vector dinamis softmax CORDIC (ModelSim + waveform PNG)")
    ap.add_argument("isi", nargs="*", help="file vektor, atau 10 bilangan langsung; kosong = ketik di terminal")
    ap.add_argument("--acak", type=int, metavar="N", help="buat N vektor acak")
    ap.add_argument("--seed", type=int, help="seed untuk --acak (bawaan: waktu sekarang)")
    ap.add_argument("--nama", help="nama folder hasil")
    ap.add_argument("--tanpa-gambar", action="store_true", help="lewati pembuatan PNG (lebih cepat)")
    ap.add_argument("--vsim", help="path program vsim bila tidak ada di PATH")
    a = ap.parse_args()

    if a.acak:
        seed = a.seed if a.seed is not None else int(time.time()) % 100000
        vektor = acak(a.acak, seed)
        bawaan = f"acak_{a.acak}_seed{seed}"
        print(f"Vektor acak, seed {seed} (pakai --seed {seed} untuk mengulang)")
    elif a.isi and all(re.fullmatch(r"-?\d+,?", v) for v in a.isi):
        vektor = baca_vektor(" ".join(a.isi), "argumen", "vektor")
        bawaan = "arg_" + "_".join(v.strip(",") for v in a.isi)
    elif a.isi:
        vektor = []
        for f in map(Path, a.isi):
            if not f.is_file():
                sys.exit(f"File tidak ada: {f}")
            vektor += baca_vektor(f.read_text(), f.name, f.stem)
        bawaan = Path(a.isi[0]).stem + ("_dkk" if len(a.isi) > 1 else "")
    else:
        vektor = ketik()
        bawaan = time.strftime("ketik_%Y%m%d_%H%M%S")
    if len(vektor) > 500:
        sys.exit("Maksimum 500 vektor sekali jalan")
    unik = {}
    for k, (n, x) in enumerate(vektor):
        n = re.sub(r"[^\w.-]+", "_", n)
        unik[n] = unik.get(n, 0) + 1
        vektor[k] = (n if unik[n] == 1 else f"{n}_{unik[n]}", x)

    vsim = cari_vsim(a.vsim)
    out = TB / "hasil" / re.sub(r"[^\w.-]+", "_", a.nama or bawaan)
    out.mkdir(parents=True, exist_ok=True)
    for f in ("hasil.txt", "gelombang_mentah.vcd", "state.txt"):
        (out / f).unlink(missing_ok=True)
    (out / "input.txt").write_text("".join(" ".join(map(str, x)) + "\n" for _, x in vektor))

    print(f"Menjalankan ModelSim untuk {len(vektor)} vektor...", flush=True)
    simulasi(vsim, out)
    hasil = []
    for ln in (out / "hasil.txt").read_text().splitlines():
        h = dict(zip(("no", "hex", "cnt", "t_mulai", "t_penuh", "t_selesai", "clock"), map(int, ln.split())))
        hasil.append(h)

    gagal = len(vektor) - len(hasil)
    galat_maks = 0.0
    print("\nPerbandingan (HEX = p[0] x 10000):")
    print(f"  {'vektor':<24} {'VHDL':>5} {'model':>5} {'eksak':>8}  {'galat':>6}  clock  status")
    for h in hasil:
        nama, x = vektor[h["no"]]
        m, e = softmax_hw(x), eksak(x)
        g = abs(h["hex"] - min(e, 9999))
        galat_maks = max(galat_maks, g)
        ok = h["hex"] == m and h["cnt"] == 10
        gagal += not ok
        print(f"  {nama:<24} {h['hex']:>5} {m:>5} {e:>8.2f}  {g / 100:>5.3f}%  {h['clock']:>5}  "
              f"{'COCOK' if ok else 'BEDA'}")
    print(f"\n{len(vektor) - gagal}/{len(vektor)} cocok dengan model bit-exact, "
          f"galat maks terhadap softmax eksak {galat_maks / 100:.3f} %, "
          f"latensi maks {max(h['clock'] for h in hasil)} clock")

    if hasil and not a.tanpa_gambar:
        berkas = buat_gambar(out, vektor, hasil)
        print("\nWaveform:")
        for p in berkas[:12] + [out / "gelombang.vcd", out / "gelombang.wlf"]:
            print(f"  {p}")
        if len(berkas) > 12:
            print(f"  ... dan {len(berkas) - 12} PNG lain di {out}")
    for f in ("gelombang_mentah.vcd", "state.txt"):
        (out / f).unlink(missing_ok=True)
    sys.exit(1 if gagal else 0)


if __name__ == "__main__":
    main()
