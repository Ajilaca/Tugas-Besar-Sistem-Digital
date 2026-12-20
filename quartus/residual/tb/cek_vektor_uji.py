#!/usr/bin/env python3
"""Cek hasil simulasi test vector terhadap model Python bit-exact.

Membaca tabel VEKTOR langsung dari tb_vektor_uji.vhd (jadi cukup edit satu tempat),
menghitung prediksi + keyakinan dengan model Python (Q5.7, CORDIC sama seperti hardware),
lalu membandingkan dengan hasil_vektor_uji.txt dari ModelSim.

  python3 cek_vektor_uji.py           bandingkan dengan hasil simulasi
  python3 cek_vektor_uji.py --model   hanya tampilkan perkiraan model (tanpa simulasi)
"""
import re
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parents[2] / "training" / "tiny_resnet8"))
from gen_head_vhdl import forward_sum9, head_ref  # noqa: E402


def baca_vektor(path):
    teks = Path(path).read_text()
    teks = re.sub(r"--[^\n]*", "", teks)                      # buang komentar VHDL
    tabel = teks[teks.index("constant VEKTOR"):]
    vek = []
    for m in re.finditer(r"(\d+)\s*=>\s*\(\s*harapan\s*=>\s*(-?\d+)\s*,\s*gambar\s*=>\s*\(([^)]*)\)", tabel):
        baris = re.findall(r'"([01]{10})"', m.group(3))
        if len(baris) != 10:
            sys.exit(f"vektor {m.group(1)}: harus 10 baris, ditemukan {len(baris)}")
        vek.append((int(m.group(1)), int(m.group(2)), "".join(baris)))
    return vek


def model(bits):
    img = [[int(bits[10 * r + c]) for c in range(10)] for r in range(10)]
    _, pred, pct, _, _ = head_ref(forward_sum9(img))
    return pred, pct


def main():
    vek = baca_vektor(HERE / "tb_vektor_uji.vhd")
    hasil = {}
    hp = HERE / "hasil_vektor_uji.txt"
    if "--model" not in sys.argv:
        if not hp.exists():
            sys.exit("hasil_vektor_uji.txt belum ada: jalankan dulu  vsim -c -do vektor_uji.do")
        for ln in hp.read_text().splitlines():
            v, h, p, q, bits = ln.split()
            hasil[int(v)] = (int(p), int(q), bits)

    print("vektor harapan | model Python   | FPGA (simulasi) | status")
    print("-------------- + -------------- + --------------- + ------")
    beda = 0
    for v, h, bits in vek:
        mp, mq = model(bits)
        hs = f"{h:>7}" if h >= 0 else "      -"
        kolom = f"{v:>6} {hs} | prediksi {mp} {mq:>2}% |"
        if v in hasil:
            fp, fq, fbits = hasil[v]
            if fbits != bits:
                kolom += "  (gambar di file hasil berbeda: simulasi ulang) |"
                beda += 1
            else:
                ok = (fp, fq) == (mp, mq)
                beda += not ok
                kolom += f" prediksi {fp} {fq:>2}%  | {'COCOK' if ok else 'BEDA'}"
        elif hasil:
            kolom += "       (tidak disimulasikan)"
        print(kolom)
    if hasil:
        print("\nSemua hasil FPGA sama dengan model Python." if beda == 0 else f"\n{beda} vektor berbeda!")


if __name__ == "__main__":
    main()
