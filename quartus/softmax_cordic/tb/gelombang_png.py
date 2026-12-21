#!/usr/bin/env python3
"""Pembaca VCD ModelSim dan penggambar PNG dengan tampilan jendela Wave ModelSim.

Hanya memakai pustaka standar Python, jadi jalan di Linux/Windows/macOS, dengan atau tanpa layar.
Warna diambil dari nilai bawaan ModelSim 10.1d (tcl/vsim/pref.tcl, PrefWave dan LogicStyleTable).
Dipakai oleh uji_sampel.py.
"""
import base64
import re
import struct
import zlib
from bisect import bisect_right

# ---------------------------------------------------------------- warna bawaan ModelSim 10.1d
PANEL = (127, 127, 127)        # PrefWave(background)      grey50
PANEL2 = (118, 118, 118)       # baris selang-seling       (background2, sedikit lebih gelap)
HITAM = (0, 0, 0)              # PrefWave(waveBackground)  Black
PUTIH = (255, 255, 255)        # PrefWave(textColor)       White
HIJAU = (0, 255, 0)            # LOGIC_0 / LOGIC_1         green
BUS = (179, 255, 179)          # PrefWave(vectorColor)     #b3ffb3
MERAH = (255, 0, 0)            # LOGIC_U / LOGIC_X         red
BIRU = (0, 0, 255)             # LOGIC_Z                   blue
GRID = (127, 127, 127)         # PrefWave(gridColor)       grey50
EMAS = (255, 215, 0)           # PrefWave(cursorColor)     gold
JUDUL = (212, 208, 200)        # bingkai jendela

# ---------------------------------------------------------------- font
# Bitmap DejaVu Sans Mono 12 px (ASCII 32..126, 7x15 piksel, 8 bit alpha), zlib + base64.
# Font DejaVu berlisensi bebas (turunan Bitstream Vera), boleh disebarkan.
LEBAR_F, TINGGI_F = 7, 15
FONT_B64 = """
eNrNmXlcU8cWgE8SAgQwiCBICdhSQBCVHdGKWMW6VOturdJW+nAtra8P0SBIEbWKbRXQKiouRfRpwaUKYm0RxQUUBRFUNiFA2FdNCIkg983MDd
YFMBf11zd/zJdZ7p3M3DNnzjkD8A8nuVsXaB1O0DyMoHxg9w+omtQoSB/zIt5m6l8AiR8AeG/VKWVPp0gCKNZbtwJgYBZctIN2UrcZDk77MB6A
LeKFf8FwiM19UWaT+vj+LIALoT87HwTIHUkqv8i6Mp6DaHrycKYB6XnYH2JHbbXJ9YLRKYqqMFbn40/RbXIqEo9HSBpldQPDzTIDwNipqHLCx8
d9QW1BwgotcE9cODinZkYfFhyYYXoH9To47Z27CIPu1s1jsmTJCupdgHXHNHEpbAOpHFmhi3LelbIT6D8LY7RvBIL44NdgWLjs0udFLho+1Ezw
L334u/Amo6WrFnSBN/v988gsfhbiXKOejDC6iDR9nUgQePTZkrJN2RN+EirfwnvFOIkfErinEbDKhhIeWk2w5gjBN2fpAelSLGljlZPN5UE/lz
hW5YnF4+yYXbxhXH/oH11x0hbAYG/lCdunlcoubziJBC8iiGyghC7b3mrqS/liOLbZYgRve4OvrqYoi39ACVtQ854Bk9SvyZQsQgzOeTVE+pYT
cWMXEQ079wbplzEb52ML2RjnluJ8aI2mqqMYnZfnuADExRusLVXjKZxAXTp6MIUez17k0q5T6HjlO2WJp3DEbRAXpx9YxgWjPxW5rkymE05RUe
THDmbwxaK4lMFAc7Ill+xA44SDzg8irIxBQBljTKvAervfA7xcvMvf45PrzE68XQ8dYZNeODkzGGjsNUmqHcBRJ+2gEnotKbxFtULvofedomrt
cJ2WT4UeaayYaP+Tuba3fCDn27yWrKnMZMHpSRD+7qnZGIvDTiHo3+Nj7F0MCM63ORhLyRyI8sNtf0PFlI6ejkWYQpeUaJSmkO1oEPWASxRpG5
mZettQyx/N9CLzuewA0cNzg5gMpLGjoWoSkomrlv1DgSsZgusGSdc+KlkILm3RfE+5lS1lCZD2lXY72rTp3nA2mj+u1QJMk+UPFjAYx54syETy
s1EDY/su8t8biI0zN5/0SgrEuUmbGVHsyaSu4EtmX8ghTZY/A+BumNbMVgNWuwNAizOc3sSbVqwJ7xVTkvGgWezDc2+0dmhH0pG2VE+2RHNUy2
j4+E5ryQomA43Kas10BI0qXx3/Ys4wGQtYUhe7Foz5mtXLtf0f+4DHHdmh63NxZ+1mK/jWZkAMmpNtdsvx/m9Xn/Ve1zEc6E0dE2br9wBnSkL1
NpvJJYmzkHBPLkmYiWWcMzWxaqsN6bJhzxs9D/4+Wl8uvWZasduRaKGAgox/aRPL5UCFH5aY/RV+RsL8mz7asGKPY+/ebRLXXIwU58oZOstbiB
IY8UgN5VYFC4jBMxNXvUOpPff9dJ4B06S3u7ZxO5ebsdlY//h3Psfw29N+d+efefRrwW0j4U6tEeIsk4AdvOHi3ybyEyQxBXMvE1XPOh03GGt5
bmC+Ik+95yHGUQEY27Kukf0+XYF2h1Wr5nW08f0uwKY4gJQgGP+Iq/sYfyPPT6vRvk2IiMFnkvcD1WeiSVHthQsRrDnu8kEIAKUzccmz1Ry1UU
/W4Da2bdFs0hYZjUvmuatR25OKXzSYLNqqsuZdmrCo1E172RgoJj6PHvU+hjWl90wJSml/aLnIre9iD2CtET/cpan6MM5UR/V+AwSO1al0BIA+
cjcMyFlGkCakS8sxdOQjUE/LE+ks9FzNAQMmE8rDKz8P8mgV8AJw25Ae2lYyGCgWP7ABYsPp0vPAbRbdtIUzlGutXfXVIWzYd9nScKW1SRtRMZ
PqSdNCdBg1U8JJtej3UaGgzRIDYpLf000Vgs7epoZjJky+Ecqu+HYDnHx76sJgRrn4ZVh62mnbSVU8fU7ldJuiomm7sCfsJfh1C0z/xvDdsvmg
s7OmbrcaMFs6jQvRCJwT8RyEfX+qo8otxTq47a50BIax8L4G7qmWvYk84KpwIksXkc1gpL9W9hJ46Rh4giGUB+gqEkKKw8GrOCFkXzac3JoQEh
XrnuWDMOvOZgwtmRsG6v4imJhboejfLbVvE3EwpKemEUxOJGAXm2JA8DoCE1EKBpxuJfiYkZFvflmehxzra3v6+TbxBdQ7AOK542SoIWXt1AaE
s2HKkik2/svnQnqU3vJmXbC4qsj3ZKaCOiojuUixsGxF/kS/RMXSpVW4reoX9W5UEFMb6JUz2kyX1hB3pnw2pKEZNaAZXWnrGEficDe3khfZxr
N7GseaolozJyBo8v4j7YsAWpQLgsayBj5qox4Mwm39krdggI3MGAMSNxF4NjFxWi5Lbk0AtUo/7SExYNFO/hWvLnQA8VBPSHI+wz84kyVOpHfK
Iv19Q3meElf4LEtWsITBOOeIPpN2F/FUASqbpEgF5Hr1BHOC+UaULkD+J5C/us9kuRnYX2vJn80k/HgKn+YpHk1ozc6tUnvoDFzpUDi+CkaJ0Y
ZMgu+RkhNIuJew2XXHU8rHMb3Ui/jJMZSQyYwasAvPUqTPQTBuO+RnSk0fXhgcMbU8dM7ZeSeDgxP8IpxunbDKifDl12ay/kibAFXnYUOHOVz+
AaY95qg+kOsjdHjFRMOeX8G1Vh/0613SvFH10ppUbLcNpkJwpwu76pDYexVobImFvtWTQLdu5E68EituMdB1KXgx/tSqmAQmkqGw8DZr727kOW
eubzQky7P6laeTqkmKpS4J/+JXzMf4hYQb3Zpx2EbtznJcEBKz1LyROMd/rMG5PpHWPJWGmEgHJCbSEdheQ8WwxrBq+jimY0idESVlfKkz2sSh
Y0/KSFRnXEoZpeqMWfVwJ0HRsefw10LnW16dFjyOQLnnfavz/mCXKQDNpAXw/56ozjuN5z2ijJF0kCnV9B/4T39R7bmj8Q/u7GramKq2gS/zFB
TlZNzizoVGZ3OpjU4Q2kLBDU1rRSrJm7LXCwiuLfNCuNTfs9UMREjDXVgMImRzHQkC0QxUWgSiiwZjWwQgCqkrm/8aU1qS1xSlDnMqP9D90gHO
/ofU5UwnOPsdLfLiEfwFDkjW85sjuCrfuglegONt6Ua5gF3grxtBCQZL1cCQEowpRW1POkvsQj/+NkoATtnSIHnvQ+xGcY2FaIVSonSH15qaK7
SQwl3sQbU/6aDWmdcT9xgube5ntnE0DDhWXxao4oy+bqBGoW0vI/vcWI7zIiyeqFJASqqgl8nutjRULmDdD9BFy2PTQi9dGVk6GxkXjCjUtlZ3
a4cA7LIlQQojEhtqY4PvBP6m0wBm5x+df2k5i9y6QkBJI9J6RUn6Ux+pQ9EUAMlA0lZv3TVUc1g8uzDFKc9n27qHlEHcOyjqpap5neH2IJUREk
niFRfxyVXddu7luE10SNdwLXdBcCxDCio6vv4TXClNxjdi0Rv7VswhXSbXDSAP7D+j0i0QRYwZmK0ypl0hsGmifeQfpVTf3gqd182Kw/E1Dl43
B7TO+f4nr8Mgspx3yOsgFL07+780jj6PXov325G6LtL7FyR3PJBvEan7eSPfkNJH7smUIY+xxeVDSvenQno4fwHyjywvSnI8e79hxWG1ok8RUv
t/JDMGMdLeqd4gRtr7NyGIkW5K/QrEFw08ZSYgXldfhhwAMa31n4cKadB1aWS1PVwP0w2l7A0pPeA9sR+iQA2N9ka41G4PNzfxQzrsweZGyybU
kxxZXeGVp1RYSQcSLtHtwViFimb2cHQ5v46uez9VmoHOmkNRWo7rAA5sJ+rZcGdWyjjaiEM+YPhYrfk1SCsmt+R+xCzo/Mw+H0WMC51udMCa3Q
TeN7BPAX2SW3sXvn2qW7uT5FwP4LZZw8lIHWG7NTgWPgzovXiT+/0jQnalPWg8tIDt62FKJqq9BwcCkOVfOawB3/vuuJiF+3pQa15DunG4jtV8
/HMc+S73j1CXOcyPc7/qkbFyqx+vecOE3y99ALcK1BIbNGHHaQjM6PVA+uUjwajKFT4q0D4VjKNKmWkc4iYtwhb41chK5EOvTYLgJJZrrQmoZX
zT24GG1yBjLiISCicCu2oErIuFccVoblLt6I3Y8vduwjdz/67PwX0HtJNrMm0pjiGzAojCrctXVebjsdQR1//b89ivcC3Bl1H9itzxy84Qr2x1
AksZ5lP2fHX6tJTETrMWE1e0nP4zlfiOg+XyGDt8CdSPuIo9uZ2++2qk7z+UPbMWExfns7L6V356wZtHF+l0LTlUWQ4ddOBfTh9nMjM6prSEmN
6z2pox7gWTCw6Z1TM97chzp+vXv77Fb3lNst/SItDrA70VZUqfT6X0Pz+oV/s=
"""
_GLYPH = zlib.decompress(base64.b64decode("".join(FONT_B64.split())))


class Kanvas:
    def __init__(self, w, h, warna=HITAM):
        self.w, self.h = w, h
        self.px = bytearray(bytes(warna) * (w * h))

    def kotak(self, x0, y0, x1, y1, warna):
        x0, x1 = max(0, x0), min(self.w, x1)
        if x1 <= x0:
            return
        baris = bytes(warna) * (x1 - x0)
        for y in range(max(0, y0), min(self.h, y1)):
            i = (y * self.w + x0) * 3
            self.px[i:i + len(baris)] = baris

    def titik(self, x, y, warna):
        if 0 <= x < self.w and 0 <= y < self.h:
            i = (y * self.w + x) * 3
            self.px[i:i + 3] = bytes(warna)

    def hline(self, x0, x1, y, warna):
        self.kotak(x0, y, x1 + 1, y + 1, warna)

    def vline(self, x, y0, y1, warna, langkah=1):
        for y in range(min(y0, y1), max(y0, y1) + 1, langkah):
            self.titik(x, y, warna)

    def garis(self, x0, y0, x1, y1, warna):
        n = max(abs(x1 - x0), abs(y1 - y0), 1)
        for k in range(n + 1):
            self.titik(round(x0 + (x1 - x0) * k / n), round(y0 + (y1 - y0) * k / n), warna)

    def teks(self, x, y, s, warna):
        for ch in s:
            kode = ord(ch) if 32 <= ord(ch) <= 126 else 63
            g = (kode - 32) * LEBAR_F * TINGGI_F
            for dy in range(TINGGI_F):
                for dx in range(LEBAR_F):
                    a = _GLYPH[g + dy * LEBAR_F + dx]
                    if a and 0 <= x + dx < self.w and 0 <= y + dy < self.h:
                        i = ((y + dy) * self.w + x + dx) * 3
                        for k in range(3):
                            self.px[i + k] = (self.px[i + k] * (255 - a) + warna[k] * a) // 255
            x += LEBAR_F

    def simpan(self, path):
        def chunk(tipe, isi):
            return struct.pack(">I", len(isi)) + tipe + isi + struct.pack(">I", zlib.crc32(tipe + isi))
        n = self.w * 3
        mentah = b"".join(b"\0" + bytes(self.px[y * n:(y + 1) * n]) for y in range(self.h))
        with open(path, "wb") as f:
            f.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", self.w, self.h, 8, 2, 0, 0, 0))
                    + chunk(b"IDAT", zlib.compress(mentah, 9)) + chunk(b"IEND", b""))


# ---------------------------------------------------------------- VCD
def baca_vcd(path):
    """{path sinyal: [(waktu_ns, 'bit msb..lsb'), ...]}. Bit yang ditulis terpisah oleh ModelSim digabung lagi."""
    scope, pemilik, bit, nilai, jejak = [], {}, {}, {}, {}
    t = 0
    with open(path) as f:
        for ln in f:
            if ln.startswith("$scope"):
                scope.append(ln.split()[2].strip("\\"))
            elif ln.startswith("$upscope"):
                scope.pop()
            elif ln.startswith("$var"):
                p = ln.split()
                nama = "/" + "/".join(scope + [p[4].strip("\\")])
                pemilik[p[3]] = (nama, len(bit.setdefault(nama, [])))
                bit[nama].append(p[3])
            elif ln.startswith("$timescale"):
                isi = ln.replace("$timescale", "").replace("$end", "").strip() or next(f).strip()
                assert isi.replace(" ", "") == "1ns", f"timescale {isi} tidak didukung"
            elif ln.startswith("$enddefinitions"):
                break
        nilai = {n: ["x"] * len(b) for n, b in bit.items()}
        jejak = {n: [] for n in bit}
        berubah = set()

        def tutup():
            for n in berubah:
                v = "".join(nilai[n])
                if not jejak[n] or jejak[n][-1][1] != v:
                    jejak[n].append((t, v))
            berubah.clear()

        for ln in f:
            c = ln[0]
            if c == "#":
                tutup()
                t = int(ln[1:])
            elif c in "01xXzZuU":
                n, i = pemilik[ln[1:].strip()]
                nilai[n][i] = c.lower()
                berubah.add(n)
            elif c in "bB":
                v, kode = ln[1:].split()
                n, _ = pemilik[kode]
                nilai[n] = list(v.lower().rjust(len(nilai[n]), "0"))
                berubah.add(n)
        tutup()
    return jejak


def ambil_bit(jejak, i):
    """Satu bit dari vektor; i dihitung dari kiri (MSB = 0)."""
    hasil = []
    for t, v in jejak:
        if not hasil or hasil[-1][1] != v[i]:
            hasil.append((t, v[i]))
    return hasil


def format_nilai(v, radix):
    if radix == "teks":
        return v
    if set(v) - {"0", "1"}:
        return v.upper() if set(v) != {"x"} else "X"
    if radix == "unsigned":
        return str(int(v, 2))
    if radix == "decimal":
        n = int(v, 2)
        return str(n - (1 << len(v)) if v[0] == "1" else n)
    if radix == "hex":
        return f"{int(v, 2):0{(len(v) + 3) // 4}X}"
    return v


def nilai_pada(jejak, t):
    i = bisect_right([x[0] for x in jejak], t) - 1
    return jejak[i][1] if i >= 0 else None


# ---------------------------------------------------------------- gambar
def _langkah_grid(rentang, lebar):
    kasar = rentang * 130 / lebar
    p = 10 ** (len(str(int(max(kasar, 1)))) - 1)
    for m in (1, 2, 5, 10):
        if m * p >= kasar:
            return m * p
    return 10 * p


def gambar_wave(path, baris, t0, t1, cursor, now, judul, lebar=1700):
    """baris: ('divider', teks) atau (nama, jejak, radix) dengan radix logic/binary/unsigned/decimal/hex/teks."""
    tinggi_b, atas = TINGGI_F + 7, 22
    sinyal = [b for b in baris if b[0] != "divider"]
    w_nama = max(len(b[0]) for b in sinyal) * LEBAR_F + 22
    teks_nilai = {}
    for b in sinyal:
        v = nilai_pada(b[1], cursor)
        teks_nilai[id(b)] = "No Data" if v is None else format_nilai(v, "binary" if b[2] == "logic" else b[2])
    w_nilai = max([len(x) for x in teks_nilai.values()] + [12]) * LEBAR_F + 14
    xw = w_nama + w_nilai                        # awal panel gelombang
    lw = lebar - xw
    y_bawah = atas + 20 + tinggi_b * len(baris)  # awal baris Now / Cursor
    k = Kanvas(lebar, y_bawah + 2 * tinggi_b + 4)

    def px(t):
        return xw + int((t - t0) * (lw - 1) / (t1 - t0))

    # bingkai dan kepala kolom
    k.kotak(0, 0, lebar, atas, JUDUL)
    k.teks(8, 4, "Wave - Default    " + judul, (0, 0, 0))
    k.kotak(0, atas, xw, atas + 20, PANEL2)
    k.teks(w_nama + 6, atas + 2, "Msgs", PUTIH)

    # grid
    langkah = _langkah_grid(t1 - t0, lw)
    tik = range((int(t0) // langkah + 1) * langkah, int(t1) + 1, langkah)
    for t in tik:
        k.vline(px(t), atas, y_bawah, GRID, 4)

    for n, b in enumerate(baris):
        y = atas + 20 + n * tinggi_b
        k.kotak(0, y, xw, y + tinggi_b, PANEL2 if n % 2 else PANEL)
        if b[0] == "divider":
            k.teks(w_nama // 2 - len(b[1]) * LEBAR_F // 2, y + 2, b[1], PUTIH)
            continue
        nama, jejak, radix = b
        k.teks(12, y + 2, nama, PUTIH)
        k.teks(w_nama + 6, y + 2, teks_nilai[id(b)], PUTIH)
        yt, yb = y + 3, y + tinggi_b - 3
        ym = (yt + yb) // 2
        # potongan nilai yang terlihat di jendela
        ruas = []
        for i, (t, v) in enumerate(jejak):
            akhir = jejak[i + 1][0] if i + 1 < len(jejak) else now
            if akhir > t0 and t < t1:
                ruas.append((px(max(t, t0)), px(min(akhir, t1)), v, t > t0, akhir < t1))
        if radix == "logic":
            y_lalu = None
            for xa, xb, v, _, _ in ruas:
                yv = {"1": yt, "0": yb}.get(v, ym)
                w = HIJAU if v in "01" else BIRU if v == "z" else MERAH
                if y_lalu is not None and y_lalu != yv:
                    k.vline(xa, y_lalu, yv, w)
                k.hline(xa, xb, yv, w)
                y_lalu = yv
        else:
            for xa, xb, v, kiri, kanan in ruas:
                w = BUS if radix == "teks" or not set(v) - {"0", "1"} else MERAH
                if xb - xa < 5:                  # terlalu rapat: garis tegak saja
                    k.vline(xa, yt, yb, w)
                    k.hline(xa, xb, yt, w)
                    k.hline(xa, xb, yb, w)
                    continue
                a, z = xa + (2 if kiri else 0), xb - (2 if kanan else 0)
                k.hline(a, z, yt, w)
                k.hline(a, z, yb, w)
                if kiri:
                    k.garis(a, yt, xa, ym, w)
                    k.garis(a, yb, xa, ym, w)
                if kanan:
                    k.garis(z, yt, xb, ym, w)
                    k.garis(z, yb, xb, ym, w)
                s = format_nilai(v, radix)
                muat = (z - a - 4) // LEBAR_F
                if len(s) > muat:
                    s = s[:muat - 1] + "." if muat >= 4 and radix in ("teks", "binary") else ""
                if s:
                    k.teks(a + 4, y + 2, s, PUTIH)

    # Now, Cursor 1, dan skala waktu
    k.kotak(0, y_bawah, xw, k.h, PANEL2)
    k.hline(0, lebar, y_bawah, PUTIH)
    k.teks(12, y_bawah + 4, "Now", PUTIH)
    k.teks(w_nama + 6, y_bawah + 4, f"{now} ns", PUTIH)
    k.teks(12, y_bawah + 4 + tinggi_b, "Cursor 1", PUTIH)
    k.teks(w_nama + 6, y_bawah + 4 + tinggi_b, f"{cursor} ns", PUTIH)
    for t in range(tik.start - langkah, tik.stop, max(langkah // 10, 1)):
        if t0 <= t <= t1:
            k.vline(px(t), y_bawah + 1, y_bawah + (6 if t % langkah else 9), HIJAU)
    for t in tik:
        s = f"{t} ns"
        x = px(t) - len(s) * LEBAR_F // 2
        if xw <= x and x + len(s) * LEBAR_F <= lebar:
            k.teks(x, y_bawah + 8, s, HIJAU)
    if t0 <= cursor <= t1:
        xc = px(cursor)
        k.vline(xc, atas, y_bawah + tinggi_b + 4, EMAS)
        s = f"{cursor} ns"
        x = min(max(xc - len(s) * LEBAR_F // 2 - 3, xw), lebar - len(s) * LEBAR_F - 6)
        k.kotak(x, y_bawah + tinggi_b + 3, x + len(s) * LEBAR_F + 6, k.h, EMAS)
        k.teks(x + 3, y_bawah + tinggi_b + 5, s, (0, 0, 0))
    k.vline(w_nama, atas, k.h, HITAM)
    k.vline(xw - 1, atas, k.h, PUTIH)
    k.simpan(path)


# ---------------------------------------------------------------- keluaran untuk VCDrom / WaveTrace
def tulis_vcd(path, baris, now):
    """VCD ringkas berisi sinyal pada `baris` (bus utuh, nama pendek, state sebagai teks ASCII) + .waveql."""
    sinyal, dipakai, waveql = [], set(), ["tb"]
    for b in baris:
        if b[0] == "divider":
            waveql += ["", "# " + b[1]]
            continue
        nama = re.sub(r"\W+", "_", b[0].rsplit("/", 1)[1]).strip("_")
        assert nama not in dipakai, nama
        dipakai.add(nama)
        jejak, n = b[1], max((len(v) for _, v in b[1]), default=1)
        if b[2] == "teks":
            jejak = [(t, "".join(f"{ord(c):08b}" for c in v.ljust(n))) for t, v in jejak]
            n *= 8
        sinyal.append((nama, n, jejak))
        fmt = {"logic": "", "binary": " %b", "unsigned": " %d", "decimal": " %sd", "hex": " %h", "teks": " %c"}
        waveql.append(nama + fmt[b[2]])
    kejadian = {}
    with open(path, "w") as f:
        f.write("$timescale 1ns $end\n$scope module tb $end\n")
        for i, (nama, n, jejak) in enumerate(sinyal):
            kode = chr(33 + i)
            f.write(f"$var wire {n} {kode} {nama}{f' [{n - 1}:0]' if n > 1 else ''} $end\n")
            if not jejak or jejak[0][0] > 0:
                kejadian.setdefault(0, []).append(f"b{'x' * n} {kode}" if n > 1 else f"x{kode}")
            for t, v in jejak:
                kejadian.setdefault(t, []).append(f"b{v} {kode}" if n > 1 else v + kode)
        f.write("$upscope $end\n$enddefinitions $end\n")
        for t in sorted(kejadian):
            f.write(f"#{t}\n" + "\n".join(kejadian[t]) + "\n")
        f.write(f"#{now}\n")
    with open(str(path).rsplit(".", 1)[0] + ".waveql", "w") as f:
        f.write("\n".join(waveql) + "\n")
