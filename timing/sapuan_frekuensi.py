#!/usr/bin/env python3
"""Sapuan frekuensi clock softmax_cordic (Quartus II 13.0sp1, Cyclone II EP2C20F484C7).

Tiap titik: salinan qsf tanpa pin (pin ditempatkan otomatis), constraint hanya create_clock,
hasil diukur dari slow model 85 C. LULUS bila setup dan hold slack >= 0.
Titik dikompilasi paralel. Setelah sapuan kasar, celah antara LULUS tertinggi dan GAGAL terendah
di atasnya diisi per 1 MHz.

Pemakaian (dari folder timing):
  python3 sapuan_frekuensi.py            sapuan lengkap, menulis hasil/ dan README.md
  python3 sapuan_frekuensi.py 75         satu titik saja (tanpa laporan)
  python3 sapuan_frekuensi.py --laporan  bangun ulang README.md dari hasil/sapuan.csv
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
SRC = HERE.parent / "quartus" / "softmax_cordic"
PROYEK, LAPORAN, HASIL = HERE / "proyek", HERE / "laporan", HERE / "hasil"
QUARTUS = "/data/altera_lite/launch_quartus13.sh"
PARALEL = 8
DESAIN = "softmax_cordic"
CLK = "CLOCK_50"
TITIK = [50, 55, 60, 65, 70, 75, 80, 90, 100, 120]


def tulis_proyek(mhz):
    rev = f"{DESAIN}_{mhz}"
    w = PROYEK / rev
    w.mkdir(parents=True, exist_ok=True)
    baris = []
    for ln in (SRC / f"{DESAIN}.qsf").read_text().splitlines():
        s = ln.strip()
        if s.startswith("set_location_assignment") or "SDC_FILE" in s or "PROJECT_OUTPUT_DIRECTORY" in s:
            continue
        m = re.match(r"(set_global_assignment -name VHDL_FILE )(\S+)", s)
        if m:
            ln = m.group(1) + os.path.relpath((SRC / m.group(2)).resolve(), w).replace(os.sep, "/")
        baris.append(ln)
    baris += [f"set_global_assignment -name SDC_FILE {rev}.sdc",
              "set_global_assignment -name PROJECT_OUTPUT_DIRECTORY out"]
    (w / f"{rev}.qsf").write_text("\n".join(baris) + "\n")
    periode = round(1000.0 / mhz, 3)
    (w / f"{rev}.sdc").write_text(f"create_clock -name clk -period {periode:.3f} [get_ports {CLK}]\n")
    (w / f"{rev}.qpf").write_text(f'PROJECT_REVISION = "{rev}"\n')
    return w, periode, rev


def ambil(ringkas, tipe):
    m = re.search(re.escape(tipe) + r"\s*\nSlack : (-?[\d.]+)", ringkas)
    return float(m.group(1)) if m else None


def jalankan(mhz):
    w, periode, rev = tulis_proyek(mhz)
    r = subprocess.run([QUARTUS, "quartus_sh", "--flow", "compile", rev], cwd=w,
                       capture_output=True, text=True)
    out = w / "out"
    if not (out / f"{rev}.sta.summary").exists():
        raise RuntimeError(f"compile {mhz} MHz gagal:\n" + r.stdout[-1500:])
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
    h = dict(mhz=mhz, periode_ns=periode,
             setup_slow=ambil(ring, "Type  : Slow Model Setup 'clk'"),
             setup_fast=ambil(ring, "Type  : Fast Model Setup 'clk'"),
             hold_slow=ambil(ring, "Type  : Slow Model Hold 'clk'"),
             fmax_mhz=float(fmax.group(1)) if fmax else None,
             le=int(le.group(1).replace(",", "")) if le else None, dari=dari, ke=ke)
    h["status"] = "LULUS" if h["setup_slow"] >= 0 and h["hold_slow"] >= 0 else "GAGAL"
    simpan = LAPORAN / rev
    simpan.mkdir(parents=True, exist_ok=True)
    for ext in ("sta.summary", "sta.rpt", "fit.summary"):
        shutil.copy2(out / f"{rev}.{ext}", simpan / f"{rev}.{ext}")
    for item in w.iterdir():
        if item.suffix not in (".qpf", ".qsf", ".sdc"):
            shutil.rmtree(item) if item.is_dir() else item.unlink()
    print(f"  {mhz:4d} MHz  setup {h['setup_slow']:+7.3f}  hold {h['hold_slow']:+6.3f}  "
          f"fmax {h['fmax_mhz']}  {h['status']}", flush=True)
    return h


def sapu(daftar):
    with ThreadPoolExecutor(PARALEL) as ex:
        return list(ex.map(jalankan, daftar))


def isi_celah(hasil):
    h = sorted(hasil, key=lambda x: x["mhz"])
    lulus = [x["mhz"] for x in h if x["status"] == "LULUS"]
    if not lulus:
        return []
    lo = max(lulus)
    gagal = [x["mhz"] for x in h if x["status"] == "GAGAL" and x["mhz"] > lo]
    if not gagal:
        return []
    ada = {x["mhz"] for x in h}
    return [m for m in range(lo + 1, min(gagal)) if m not in ada]


def laporan(hasil):
    HASIL.mkdir(exist_ok=True)
    hasil = sorted(hasil, key=lambda x: x["mhz"])
    kol = ["mhz", "periode_ns", "setup_slow", "setup_fast", "hold_slow", "fmax_mhz", "le", "status", "dari", "ke"]
    with open(HASIL / "sapuan.csv", "w", newline="") as f:
        wr = csv.DictWriter(f, fieldnames=kol)
        wr.writeheader()
        for x in hasil:
            wr.writerow({k: x[k] for k in kol})
    p = {x["mhz"]: x for x in hasil}
    lulus = [m for m, x in p.items() if x["status"] == "LULUS"]
    mx = max(lulus) if lulus else None
    g = [m for m, x in p.items() if x["status"] == "GAGAL" and (mx is None or m > mx)]
    g1 = min(g) if g else None
    esc = lambda s: s.replace("|", "\\|")
    L = ["# Sapuan frekuensi clock: softmax CORDIC\n",
         "Dibuat otomatis oleh `sapuan_frekuensi.py` (jangan edit manual). Data mentah: `hasil/sapuan.csv`.\n",
         "## Ringkasan\n", "| | Nilai |", "|---|---|",
         f"| Frekuensi tertinggi yang LULUS (hasil sapuan) | **{mx} MHz** |",
         f"| Frekuensi GAGAL pertama | **{g1} MHz** |",
         f"| Fmax laporan Quartus pada 50 MHz | {p[50]['fmax_mhz']} MHz |" if 50 in p else "",
         f"| Logic element (50 MHz) | {p[50]['le']:,} |" if 50 in p else "",
         f"| Jalur kritis di titik GAGAL pertama | `{esc(p[g1]['dari'])}` → `{esc(p[g1]['ke'])}` |" if g1 else "",
         "\nClock board DE1 tetap 50 MHz, sehingga desain lulus dengan margin.\n",
         "## Tabel per frekuensi\n",
         "Setup/hold = slack slow model 85 C (ns). Negatif = gagal.\n",
         "| MHz | Periode (ns) | Setup | Hold | Fmax | Status |", "|---:|---:|---:|---:|---:|:--:|"]
    for m in sorted(p):
        x = p[m]
        L.append(f"| {m} | {1000 / m:.3f} | {x['setup_slow']:+.3f} | {x['hold_slow']:+.3f} | {x['fmax_mhz']} | {x['status']} |")
    L += ["\n## Jalur kritis tiap titik\n", "| MHz | Dari | Ke |", "|---:|---|---|"]
    for m in sorted(p):
        L.append(f"| {m} | `{esc(p[m]['dari'])}` | `{esc(p[m]['ke'])}` |")
    L += ["\n## Cara membaca dan batasan\n",
          "- Pin tidak di-assign (ditempatkan otomatis), constraint hanya `create_clock`, I/O tidak dikonstrain. "
          "Yang diukur hanya jalur register ke register.",
          "- LULUS = setup dan hold slack slow model >= 0. Fitter memakai constraint sebagai target, jadi makin ketat "
          "targetnya makin keras ia berusaha; batas LULUS bisa lebih tinggi daripada Fmax yang dilaporkan di 50 MHz.",
          "- File proyek tiap titik ada di `proyek/softmax_cordic_<MHz>/`. Buka `.qpf` di Quartus atau jalankan "
          "`quartus_sh --flow compile softmax_cordic_<MHz>` dari folder itu.",
          "- Laporan asli Quartus tiap titik ada di `laporan/softmax_cordic_<MHz>/` (`.sta.summary`, `.sta.rpt`, `.fit.summary`).",
          "- Ini batas analisis timing, bukan jaminan board bekerja pada frekuensi itu (clock DE1 50 MHz; lebih tinggi butuh PLL)."]
    (HERE / "README.md").write_text("\n".join(l for l in L if l != "") .replace("\n#", "\n\n#").replace("\n|", "\n|") + "\n")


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
    elif len(sys.argv) == 2:
        jalankan(int(sys.argv[1]))
    else:
        print(f"Sapuan kasar ({PARALEL} paralel):")
        hasil = sapu(TITIK)
        celah = isi_celah(hasil)
        if celah:
            print("Mengisi celah per 1 MHz:")
            hasil += sapu(celah)
        laporan(hasil)
        print("Selesai: hasil/sapuan.csv dan README.md")


if __name__ == "__main__":
    main()
