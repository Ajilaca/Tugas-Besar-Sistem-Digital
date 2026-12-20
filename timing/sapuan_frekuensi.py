#!/usr/bin/env python3
"""Sapuan frekuensi clock: bandingkan kapan timing GAGAL pada CORDIC dan sistem ResNet utuh.

Dua desain dikompilasi dengan metode yang sama (Quartus II 13.0sp1, Cyclone II EP2C20F484C7):
  - cordic_uart_top : CORDIC + UART   (quartus/cordic_uart_top.qsf)
  - input_board     : ResNet utuh     (quartus/residual/input_board.qsf: bagian 1-11 + input + tampilan)
Perlakuan sama dengan revisi cu_<MHz> lama: assignment pin dibuang (pin ditempatkan otomatis),
constraint hanya create_clock, hasil diukur dari slow model (85 C). LULUS bila setup dan hold slack >= 0.

Pemakaian (dari folder timing):
  python3 sapuan_frekuensi.py                  sapuan standar (±5 menit), menulis hasil/ dan README.md
  python3 sapuan_frekuensi.py input_board 55   satu titik saja (tidak menulis laporan)
  python3 sapuan_frekuensi.py --laporan       bangun ulang README.md dari hasil/sapuan.csv (tanpa kompilasi)
Tiap titik punya folder proyek proyek/<desain>_<MHz>/ berisi <desain>_<MHz>.qpf/.qsf/.sdc (disimpan, bisa dibuka
di Quartus). Tiga laporan Quartus per titik (sta.summary, sta.rpt, fit.summary) disalin ke laporan/<desain>_<MHz>/.
Hasil build lainnya (db, out, dll.) dihapus setelah angkanya diambil. Hasil akhir: hasil/sapuan.csv dan README.md.
"""
import csv
import os
import re
import shutil
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parent
PROYEK = HERE / "proyek"
LAPORAN = HERE / "laporan"
HASIL = HERE / "hasil"
QUARTUS = "/data/altera_lite/launch_quartus13.sh"
PARALEL = 4

DESAIN = {
    "cordic_uart_top": dict(qsf=REPO / "quartus" / "cordic_uart_top.qsf", clk="clk",
                            judul="CORDIC + UART"),
    "input_board": dict(qsf=REPO / "quartus" / "residual" / "input_board.qsf", clk="CLOCK_50",
                        judul="ResNet utuh (bagian 1-11)"),
}
# titik awal sapuan (MHz); celah antara LULUS terakhir dan GAGAL pertama diisi per 1 MHz
TITIK = {
    "cordic_uart_top": [50, 100, 150, 180, 190, 196, 197, 200],
    "input_board": [50, 52, 54, 56, 58, 60, 65, 70, 80, 100],
}


def tulis_proyek(nama, mhz, d):
    """Proyek per titik: salinan qsf tanpa pin, path sumber relatif terhadap folder proyek."""
    rev = f"{nama}_{mhz}"
    w = PROYEK / rev
    w.mkdir(parents=True, exist_ok=True)
    qdir = d["qsf"].parent
    baris = []
    for ln in d["qsf"].read_text().splitlines():
        s = ln.strip()
        if s.startswith("set_location_assignment") or "SDC_FILE" in s or "PROJECT_OUTPUT_DIRECTORY" in s:
            continue
        m = re.match(r"(set_global_assignment -name VHDL_FILE )(\S+)", s)
        if m:
            ln = m.group(1) + os.path.relpath((qdir / m.group(2)).resolve(), w).replace(os.sep, "/")
        baris.append(ln)
    baris += [f"set_global_assignment -name SDC_FILE {rev}.sdc",
              "set_global_assignment -name PROJECT_OUTPUT_DIRECTORY out"]
    (w / f"{rev}.qsf").write_text("\n".join(baris) + "\n")
    periode = round(1000.0 / mhz, 3)
    (w / f"{rev}.sdc").write_text(f"create_clock -name clk -period {periode:.3f} [get_ports {d['clk']}]\n")
    (w / f"{rev}.qpf").write_text(f'PROJECT_REVISION = "{rev}"\n')
    return w, periode, rev


def ambil(ringkas, tipe):
    m = re.search(re.escape(tipe) + r"\s*\nSlack : (-?[\d.]+)", ringkas)
    return float(m.group(1)) if m else None


def jalankan(nama, mhz):
    d = DESAIN[nama]
    w, periode, rev = tulis_proyek(nama, mhz, d)
    r = subprocess.run([QUARTUS, "quartus_sh", "--flow", "compile", rev], cwd=w,
                       capture_output=True, text=True)
    out = w / "out"
    if not (out / f"{rev}.sta.summary").exists():
        raise RuntimeError(f"compile {nama} {mhz} MHz gagal:\n" + r.stdout[-1500:])
    ring = (out / f"{rev}.sta.summary").read_text()
    sta = (out / f"{rev}.sta.rpt").read_text()
    fit = (out / f"{rev}.fit.summary").read_text()
    fmax = re.search(r";\s*([\d.]+) MHz\s*;\s*([\d.]+) MHz\s*;\s*clk", sta)
    le = re.search(r"Total logic elements : ([\d,]+)", fit)
    dari = ke = ""
    i = sta.find("; Slow Model Setup: 'clk'")
    if i >= 0:
        for ln in sta[i:].splitlines()[4:]:
            if ln.startswith(";") and re.match(r";\s*-?[\d.]+\s*;", ln):
                kol = [c.strip() for c in ln.strip(";").split(";")]
                dari, ke = kol[1], kol[2]
                break
    hasil = dict(desain=nama, mhz=mhz, periode_ns=periode,
                 setup_slow=ambil(ring, "Type  : Slow Model Setup 'clk'"),
                 setup_fast=ambil(ring, "Type  : Fast Model Setup 'clk'"),
                 hold_slow=ambil(ring, "Type  : Slow Model Hold 'clk'"),
                 fmax_mhz=float(fmax.group(1)) if fmax else None,
                 le=int(le.group(1).replace(",", "")) if le else None,
                 dari=dari, ke=ke)
    hasil["status"] = "LULUS" if hasil["setup_slow"] >= 0 and hasil["hold_slow"] >= 0 else "GAGAL"
    simpan = LAPORAN / rev                        # simpan tiga laporan Quartus agar bisa dibaca nanti
    simpan.mkdir(parents=True, exist_ok=True)
    for ext in ("sta.summary", "sta.rpt", "fit.summary"):
        shutil.copy2(out / f"{rev}.{ext}", simpan / f"{rev}.{ext}")
    for item in w.iterdir():                      # simpan hanya file proyek, buang hasil build
        if item.suffix not in (".qpf", ".qsf", ".sdc"):
            shutil.rmtree(item) if item.is_dir() else item.unlink()
    print(f"  {nama:16s} {mhz:4d} MHz  setup {hasil['setup_slow']:+7.3f}  hold {hasil['hold_slow']:+6.3f}"
          f"  fmax {hasil['fmax_mhz']}  {hasil['status']}", flush=True)
    return hasil


def sapu(daftar):
    with ThreadPoolExecutor(PARALEL) as ex:
        return list(ex.map(lambda a: jalankan(*a), daftar))


def isi_celah(hasil, nama):
    """Setelah sapuan kasar: uji per 1 MHz antara LULUS tertinggi dan GAGAL terendah di atasnya."""
    h = sorted((x for x in hasil if x["desain"] == nama), key=lambda x: x["mhz"])
    lulus = [x["mhz"] for x in h if x["status"] == "LULUS"]
    if not lulus:
        return []
    lo = max(lulus)
    gagal = [x["mhz"] for x in h if x["status"] == "GAGAL" and x["mhz"] > lo]
    if not gagal:
        return []
    ada = {x["mhz"] for x in h}
    return [(nama, m) for m in range(lo + 1, min(gagal)) if m not in ada]


def laporan(hasil):
    HASIL.mkdir(exist_ok=True)
    hasil = sorted(hasil, key=lambda x: (x["desain"], x["mhz"]))
    kol = ["desain", "mhz", "periode_ns", "setup_slow", "setup_fast", "hold_slow", "fmax_mhz", "le", "status", "dari", "ke"]
    with open(HASIL / "sapuan.csv", "w", newline="") as f:
        wr = csv.DictWriter(f, fieldnames=kol)
        wr.writeheader()
        for x in hasil:
            wr.writerow({k: x[k] for k in kol})

    def per(nama):
        return {x["mhz"]: x for x in hasil if x["desain"] == nama}

    c, r = per("cordic_uart_top"), per("input_board")
    for x in hasil:
        x["dari"], x["ke"] = x["dari"].replace("|", "\\|"), x["ke"].replace("|", "\\|")

    def maks(p):
        l = [m for m, x in p.items() if x["status"] == "LULUS"]
        return max(l) if l else None

    def gagal1(p, lo):
        g = [m for m, x in p.items() if x["status"] == "GAGAL" and (lo is None or m > lo)]
        return min(g) if g else None

    cm, rm = maks(c), maks(r)
    cg, rg = gagal1(c, cm), gagal1(r, rm)

    def sel(p, m, kunci):
        if m in p:
            v = p[m][kunci]
            return f"{v:+.3f}" if isinstance(v, float) else str(v)
        return "-"

    def st(p, m):
        return p[m]["status"] if m in p else "-"

    sem = sorted(set(c) | set(r))
    L = []
    L.append("# Sapuan frekuensi clock: CORDIC vs ResNet utuh\n")
    L.append("Dibuat otomatis oleh `sapuan_frekuensi.py` (jangan edit manual). Data mentah: `hasil/sapuan.csv`.\n")
    L.append("## Ringkasan\n")
    L.append("| | CORDIC + UART | ResNet utuh (bagian 1-11) |")
    L.append("|---|---|---|")
    L.append(f"| Frekuensi tertinggi yang LULUS (hasil sapuan) | **{cm} MHz** | **{rm} MHz** |")
    L.append(f"| Frekuensi GAGAL pertama | **{cg} MHz** | **{rg} MHz** |")
    L.append(f"| Fmax laporan Quartus pada 50 MHz | {c[50]['fmax_mhz']} MHz | {r[50]['fmax_mhz']} MHz |")
    L.append(f"| Logic element | {c[50]['le']:,} | {r[50]['le']:,} |")
    if rg and cg:
        L.append(f"| Jalur kritis di titik GAGAL pertama | `{c[cg]['dari']}` → `{c[cg]['ke']}` | `{r[rg]['dari']}` → `{r[rg]['ke']}` |")
    L.append(f"| Jalur kritis di 50 MHz | `{c[50]['dari']}` → `{c[50]['ke']}` | `{r[50]['dari']}` → `{r[50]['ke']}` |")
    if cm and rm:
        L.append(f"\nCORDIC bisa dijalankan sekitar **{cm / rm:.1f}×** lebih cepat daripada sistem ResNet utuh. "
                 f"Pada clock board 50 MHz keduanya lulus.\n")
    L.append("## Tabel per frekuensi\n")
    L.append("Setup/hold = slack slow model 85 C (ns). Negatif = gagal. Tanda `-` = tidak diuji di frekuensi itu.\n")
    L.append("| MHz | Periode (ns) | CORDIC setup | CORDIC hold | CORDIC | ResNet setup | ResNet hold | ResNet |")
    L.append("|---:|---:|---:|---:|:--:|---:|---:|:--:|")
    for m in sem:
        L.append(f"| {m} | {1000 / m:.3f} | {sel(c, m, 'setup_slow')} | {sel(c, m, 'hold_slow')} | {st(c, m)} | "
                 f"{sel(r, m, 'setup_slow')} | {sel(r, m, 'hold_slow')} | {st(r, m)} |")
    L.append("\n## Jalur kritis tiap titik (sistem ResNet)\n")
    L.append("| MHz | Dari | Ke |")
    L.append("|---:|---|---|")
    for m in sorted(r):
        L.append(f"| {m} | `{r[m]['dari']}` | `{r[m]['ke']}` |")
    L.append("\n## Cara membaca dan batasan\n")
    L.append("- Metode sama dengan revisi `cu_<MHz>` lama di `quartus/`: pin tidak di-assign (ditempatkan otomatis), "
             "constraint hanya `create_clock`, I/O tidak dikonstrain. Yang diukur hanya jalur register ke register.")
    L.append("- LULUS = setup dan hold slack slow model >= 0. Fitter memakai constraint sebagai target, jadi makin "
             "ketat targetnya makin keras ia berusaha. Karena itu batas LULUS lebih tinggi daripada Fmax yang dilaporkan di 50 MHz.")
    L.append("- File proyek tiap titik ada di `proyek/<desain>_<MHz>/` (`.qpf`, `.qsf`, `.sdc`). Buka `.qpf`-nya di Quartus "
             "atau kompilasi dengan `quartus_sh --flow compile <desain>_<MHz>` dari folder itu. Hasil build tidak disimpan.")
    L.append("- Laporan asli Quartus tiap titik ada di `laporan/<desain>_<MHz>/`: `.sta.summary` (ringkasan slack), "
             "`.sta.rpt` (jalur terburuk, Fmax, dll.), `.fit.summary` (resource: LE, register, memori).")
    L.append("- Hasil Fitter bisa sedikit berbeda bila desain berubah. Jalankan ulang skrip setelah mengubah VHDL.")
    L.append("- Frekuensi lulus di sini adalah batas analisis timing, bukan jaminan board bekerja pada frekuensi itu "
             "(clock DE1 tetap 50 MHz; frekuensi lebih tinggi butuh PLL).")
    (HERE / "README.md").write_text("\n".join(L) + "\n")


def baca_csv():
    with open(HASIL / "sapuan.csv") as f:
        h = []
        for b in csv.DictReader(f):
            for k in ("periode_ns", "setup_slow", "setup_fast", "hold_slow", "fmax_mhz"):
                b[k] = float(b[k])
            b["mhz"], b["le"] = int(b["mhz"]), int(b["le"])
            h.append(b)
        return h


def main():
    if len(sys.argv) == 2 and sys.argv[1] == "--laporan":
        laporan(baca_csv())
        return
    if len(sys.argv) == 3:
        jalankan(sys.argv[1], int(sys.argv[2]))
        return
    print("Sapuan kasar:")
    hasil = sapu([(n, m) for n, ms in TITIK.items() for m in ms])
    celah = [x for n in DESAIN for x in isi_celah(hasil, n)]
    if celah:
        print("Mengisi celah per 1 MHz:")
        hasil += sapu(celah)
    laporan(hasil)
    print("Selesai: hasil/sapuan.csv dan README.md")


if __name__ == "__main__":
    main()
