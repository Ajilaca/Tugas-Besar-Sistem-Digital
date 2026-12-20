#!/usr/bin/env python3
"""Test vector dinamis: masukkan gambar 10x10, jalankan seluruh sistem board di ModelSim,
tampilkan hasilnya seperti di board DE1, dan simpan waveform sebagai PNG.

  python3 uji_sampel.py                        tempel sampel langsung di terminal
  python3 uji_sampel.py sampel.txt             dari file (boleh beberapa file, boleh beberapa sampel per file)
  python3 uji_sampel.py ../../../training/samples/values/digit_0_sample_1.txt
  python3 uji_sampel.py vektor/contoh_11.txt   11 test vector contoh

Satu sampel = 10 baris, tiap baris 10 angka 0/1 (spasi boleh ada atau tidak). Baris pertama = baris
paling atas, angka pertama = SW9 (piksel paling kiri). Opsional sebelum tiap sampel: "nama: ..." dan
"harapan: 7". Baris yang diawali # diabaikan.

Hasil di hasil/<nama>/: *_waveform.png, *_mac_zoom.png, gelombang.vcd + gelombang.waveql (VS Code
VCDrom / WaveTrace), gelombang.wlf (ModelSim: vsim -view), transcript.txt.
"""
import argparse
import os
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path

import gelombang_png as gp

TB = Path(__file__).resolve().parent
T = "/tb_vektor_uji"
B = T + "/dut/backbone_u"
F1, D1 = B + "/g_stage(1)/fsm_u", B + "/g_stage(1)/dp_u"


# ------------------------------------------------------------------ membaca sampel
def baca_sampel(teks, asal, nama_awal, harapan_awal=-1):
    """Daftar (nama, harapan, 100 bit) dari teks."""
    hasil, baris, nama, harap = [], [], None, harapan_awal
    for no, ln in enumerate(teks.splitlines(), 1):
        ln = ln.strip()
        m = re.match(r"(nama|harapan)\s*[:=]?\s*(\S.*)$", ln, re.I)
        if m and not baris:
            if m.group(1).lower() == "nama":
                nama = m.group(2)
            elif re.fullmatch(r"-1|\d", m.group(2)):
                harap = int(m.group(2))
            else:
                sys.exit(f"{asal} baris {no}: harapan harus 0..9, bukan '{m.group(2)}'")
            continue
        if ln.startswith("#"):
            continue
        if not ln:
            if baris:
                sys.exit(f"{asal} baris {no}: sampel baru berisi {len(baris)} baris, harus 10")
            continue
        b = re.sub(r"[\s,]", "", ln)
        if not re.fullmatch(r"[01]{10}", b):
            sys.exit(f"{asal} baris {no}: harus 10 angka 0/1, ditemukan '{ln}'")
        baris.append(b)
        if len(baris) == 10:
            hasil.append((nama, harap, "".join(baris)))
            baris, nama, harap = [], None, harapan_awal
    if baris:
        sys.exit(f"{asal}: sampel terakhir hanya {len(baris)} baris, harus 10")
    if not hasil:
        sys.exit(f"{asal}: tidak ada sampel")
    return [(n or (nama_awal if len(hasil) == 1 else f"{nama_awal}_{i}"), h, b)
            for i, (n, h, b) in enumerate(hasil)]


def tempel():
    if not sys.stdin.isatty():
        return baca_sampel(sys.stdin.read(), "stdin", "sampel")
    print("Tempel sampel 10x10 (10 baris, tiap baris 10 angka 0/1), lalu Enter:")
    baris = []
    while sum(bool(b.strip()) for b in baris) < 10:
        try:
            baris.append(input())
        except EOFError:
            break
    isi = "\n".join(b for b in baris if b.strip())
    sampel = baca_sampel(isi, "tempelan", "sampel")       # periksa dulu sebelum bertanya
    try:
        h = input("Angka yang dimaksud (0-9, langsung Enter bila tidak dinilai): ").strip()
    except EOFError:
        h = ""
    return [(n, int(h) if re.fullmatch(r"\d", h) else -1, b) for n, _, b in sampel]


# ------------------------------------------------------------------ ModelSim
def cari_vsim(pilihan):
    for p in (pilihan, os.environ.get("VSIM"), shutil.which("vsim"),
              "/data/altera_lite/modelsim_13.0sp1/modelsim_ase/bin/vsim",
              "C:/altera/13.0sp1/modelsim_ase/win32aloem/vsim.exe"):
        if p and Path(p).exists():
            return str(p)
    sys.exit("vsim (ModelSim) tidak ditemukan. Tambahkan ke PATH atau pakai --vsim <path>.")


def simulasi(vsim, out):
    """Jalankan vektor_uji.do; hanya baris cetakan testbench dan error yang ditampilkan."""
    rel = out.relative_to(TB).as_posix()
    p = subprocess.Popen([vsim, "-c", "-l", f"{rel}/transcript.txt", "-do", f"set OUT {rel}; do vektor_uji.do"],
                         cwd=TB, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                         text=True, errors="replace")
    tampil = False
    for ln in p.stdout:
        s = re.sub(r"^# ?", "", ln.rstrip())
        tampil = tampil or s.startswith("=== Sampel")
        if tampil or re.search(r"\*\* (Error|Fatal|Failure)|Unable to|vlm", s):
            print(s, flush=True)
    if p.wait() or not (out / "hasil.txt").exists():
        sys.exit(f"Simulasi gagal. Lihat {out / 'transcript.txt'}")


# ------------------------------------------------------------------ model Python bit-exact
def model(bits):
    sys.path.insert(0, str(TB.parents[2] / "training" / "tiny_resnet8"))
    from gen_head_vhdl import forward_sum9, head_ref
    _, pred, pct, _, _ = head_ref(forward_sum9([[int(bits[10 * r + c]) for c in range(10)] for r in range(10)]))
    return pred, pct


# ------------------------------------------------------------------ waveform
def susun_baris(out):
    r, d = gp.baca_vcd(out / "ringkas.vcd"), gp.baca_vcd(out / "detail.vcd")
    state = [(int(t), s) for t, s in (ln.split() for ln in (out / "state.txt").read_text().splitlines())]

    def bit(j, nama, i, idx):
        return (f"{nama}({idx})", gp.ambil_bit(j[nama], i), "logic")

    ringkas = [
        ("divider", "Input"),
        bit(r, T + "/KEY", 1, 2), bit(r, T + "/KEY", 2, 1),
        (T + "/SW", r[T + "/SW"], "binary"),
        (T + "/dut/row_cnt", r[T + "/dut/row_cnt"], "unsigned"),
        bit(r, T + "/LEDG", 7, 0),
        ("divider", "Proses backbone"),
        bit(r, T + "/LEDG", 4, 3),
        *[bit(r, B + "/st_busy", s - 1, s) for s in (1, 2, 3)],
        (T + "/dut/pass_no", r[T + "/dut/pass_no"], "unsigned"),
        (T + "/dut/hd_busy", r[T + "/dut/hd_busy"], "logic"),
        ("divider", "Hasil"),
        bit(r, T + "/LEDG", 5, 2),
        *[(f"{T}/HEX{i}", r[f"{T}/HEX{i}"], "binary") for i in (3, 2, 1)],
        (T + "/tampil_persen", r[T + "/tampil_persen"], "unsigned"),
        (T + "/tampil_digit", r[T + "/tampil_digit"], "unsigned"),
    ]
    detail = [
        ("divider", "Detail MAC stage 1 (layer1.conv2)"),
        (T + "/CLOCK_50", d[T + "/CLOCK_50"], "logic"),
        (F1 + "/state", state, "teks"),
        (F1 + "/w_ptr", d[F1 + "/w_ptr"], "unsigned"),
        (D1 + "/q7", d[D1 + "/q7"], "unsigned"),
        (D1 + "/w_q", d[D1 + "/w_q"], "decimal"),
        bit(d, B + "/st_mst", 0, 1), bit(d, B + "/st_mdn", 0, 1),
        (D1 + "/mul_prod", d[D1 + "/mul_prod"], "decimal"),
        bit(d, B + "/st_acc", 0, 1),
        (D1 + "/acc_q", d[D1 + "/acc_q"], "decimal"),
        ("divider", "ReLU, residual, tulis feature map"),
        bit(d, B + "/st_vld", 0, 1), bit(d, B + "/st_rld", 0, 1),
        (D1 + "/v_reg", d[D1 + "/v_reg"], "decimal"),
        (B + "/fm_we", d[B + "/fm_we"], "logic"),
        (B + "/waddr", d[B + "/waddr"], "unsigned"),
        (B + "/fm_wdata", d[B + "/fm_wdata"], "decimal"),
    ]
    return ringkas, detail


def buat_gambar(out, sampel, hasil):
    ringkas, detail = susun_baris(out)
    now = max(h["t_hasil"] for h in hasil) + 1_000_000
    gp.tulis_vcd(out / "gelombang.vcd", ringkas + detail, now)
    we = next(j for n, j, *_ in (b for b in detail if b[0] != "divider") if n.endswith("/fm_we"))
    berkas = []
    for h in hasil:
        nama = sampel[h["no"]][0]
        judul = f"{nama}: prediksi {h['pred']}, keyakinan {h['pct']}%"
        p = out / f"{nama}_waveform.png"
        gp.gambar_wave(p, ringkas, h["t_mulai"] - 50_000, h["t_hasil"] + 950_000, h["t_hasil"], now, judul)
        berkas.append(p)
        tulis = [t for t, v in we if v == "1" and h["t_penuh"] < t < h["t_hasil"]]
        if tulis:                                         # sekitar 100 clock sampai piksel pertama ditulis
            p = out / f"{nama}_mac_zoom.png"
            gp.gambar_wave(p, detail, tulis[0] - 1700, tulis[0] + 300, tulis[0], now, judul + " (zoom 2 us)")
            berkas.append(p)
    return berkas


# ------------------------------------------------------------------ utama
def main():
    ap = argparse.ArgumentParser(description="Test vector dinamis Tiny ResNet-8 (ModelSim + waveform PNG)")
    ap.add_argument("file", nargs="*", help="file sampel; kosong = tempel di terminal")
    ap.add_argument("--nama", help="nama folder hasil (bawaan: nama file, atau tempel_<waktu>)")
    ap.add_argument("--vsim", help="path program vsim bila tidak ada di PATH")
    a = ap.parse_args()

    if a.file:
        sampel = []
        for f in map(Path, a.file):
            if not f.is_file():
                sys.exit(f"File tidak ada: {f}")
            m = re.search(r"digit_(\d)", f.stem)          # digit_<d>_sample_<k>.txt: harapan = d
            sampel += baca_sampel(f.read_text(), f.name, f.stem, int(m.group(1)) if m else -1)
        bawaan = Path(a.file[0]).stem + ("_dkk" if len(a.file) > 1 else "")
    else:
        sampel = tempel()
        bawaan = time.strftime("tempel_%Y%m%d_%H%M%S")
    if len(sampel) > 200:
        sys.exit("Maksimum 200 sampel sekali jalan")
    unik = {}
    for i, (n, h, b) in enumerate(sampel):
        n = re.sub(r"[^\w.-]+", "_", n)
        unik[n] = unik.get(n, 0) + 1
        sampel[i] = (n if unik[n] == 1 else f"{n}_{unik[n]}", h, b)

    vsim = cari_vsim(a.vsim)
    out = TB / "hasil" / re.sub(r"[^\w.-]+", "_", a.nama or bawaan)
    out.mkdir(parents=True, exist_ok=True)
    for f in ("hasil.txt", "ringkas.vcd", "detail.vcd", "state.txt"):
        (out / f).unlink(missing_ok=True)
    (out / "input.txt").write_text("".join(f"{h} {b}\n" for _, h, b in sampel))

    print(f"Menjalankan ModelSim untuk {len(sampel)} sampel (kira-kira 1 menit per sampel)...", flush=True)
    simulasi(vsim, out)
    hasil = []
    for ln in (out / "hasil.txt").read_text().splitlines():
        *angka, bits = ln.split()
        h = dict(zip(("no", "harap", "pred", "pct", "t_mulai", "t_penuh", "t_hasil"), map(int, angka)))
        assert bits == sampel[h["no"]][2]
        hasil.append(h)

    beda = len(sampel) - len(hasil)
    print("\nPerbandingan dengan model Python bit-exact:")
    for h in hasil:
        try:
            mp, mq = model(sampel[h["no"]][2])
        except ImportError as e:
            print(f"  dilewati ({e}; pasang numpy untuk mengaktifkan)")
            break
        ok = (mp, mq) == (h["pred"], h["pct"])
        beda += not ok
        print(f"  {sampel[h['no']][0]:<28} VHDL {h['pred']} {h['pct']:>2}%   Python {mp} {mq:>2}%   {'COCOK' if ok else 'BEDA'}")

    if hasil:
        berkas = buat_gambar(out, sampel, hasil)
        for f in ("ringkas.vcd", "detail.vcd", "state.txt"):   # sudah digabung ke gelombang.vcd
            (out / f).unlink()
        print("\nWaveform:")
        for p in berkas + [out / "gelombang.vcd", out / "gelombang.wlf"]:
            print(f"  {p}")
    sys.exit(1 if beda else 0)


if __name__ == "__main__":
    main()
