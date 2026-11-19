#!/usr/bin/env python3
"""Kirim sudut ke FPGA lewat USB-TTL, terima cosh/sinh/exp. Butuh: pip install pyserial

Mode interaktif (ketik sendiri):
    python3 host_cordic.py /dev/ttyUSB0
Sekali kirim (satu atau beberapa nilai):
    python3 host_cordic.py /dev/ttyUSB0 0.5 -0.9 1.0

Sudut dalam radian. FPGA membatasi (clamp) ke +-1.1 rad.
"""
import math, struct, sys, serial


def query(s, z):
    s.reset_input_buffer()
    s.write(struct.pack(">h", max(-32768, min(32767, round(z * 2**14)))))
    r = s.read(4)
    if len(r) != 4:
        print(f"  timeout (hanya terima {len(r)} byte), cek kabel TX/RX dan power")
        return
    c, sh = (v / 2**14 for v in struct.unpack(">hh", r))
    zc = max(-1.1, min(1.1, z))
    note = "  (di-clamp ke +-1.1)" if abs(z) > 1.1 else ""
    print(f"  z={z:+.4f}{note}")
    print(f"  cosh = {c:+.5f}   (ref {math.cosh(zc):+.5f})")
    print(f"  sinh = {sh:+.5f}   (ref {math.sinh(zc):+.5f})")
    print(f"  exp  = {c + sh:+.5f}   (ref {math.exp(zc):+.5f})")


def main():
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    port, args = sys.argv[1], sys.argv[2:]
    with serial.Serial(port, 115200, timeout=1) as s:
        if args:
            for a in args:
                query(s, float(a))
            return
        print("Ketik sudut (radian), 'q' untuk keluar.")
        while True:
            try:
                line = input("z> ").strip()
            except (EOFError, KeyboardInterrupt):
                print()
                break
            if line.lower() in ("q", "quit", "exit"):
                break
            if not line:
                continue
            try:
                z = float(line.replace(",", "."))
            except ValueError:
                print("  masukkan angka, misal 0.5")
                continue
            query(s, z)


if __name__ == "__main__":
    main()
