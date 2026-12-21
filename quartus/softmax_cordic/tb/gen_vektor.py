"""Membuat tb/vektor.txt (10 input + P harapan) dari model fixed-point yang identik dengan hardware."""
import math, random, sys
F = 16; W = 21
SH_H = [1, 2, 3, 4, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 13, 14]
ANG_H = [round(math.atanh(2 ** -s) * (1 << F)) for s in SH_H]
ANG_L = [160000 >> i for i in range(16)]
INVK, LN2 = 79135, 45426

def wrap(v):
    v &= (1 << W) - 1
    return v - (1 << W) if v >> (W - 1) else v

def exp_neg(d):
    R = d << F; q = 0
    while R - LN2 >= 0: R -= LN2; q += 1
    X, Y, Z = INVK, 0, wrap(-R)
    for i in range(16):
        s = SH_H[i]
        if Z >= 0: X, Y, Z = wrap(X + (Y >> s)), wrap(Y + (X >> s)), wrap(Z - ANG_H[i])
        else:      X, Y, Z = wrap(X - (Y >> s)), wrap(Y - (X >> s)), wrap(Z + ANG_H[i])
    return wrap(X + Y) >> q

def softmax_hw(x):
    m = max(x); S = 0; E0 = 0
    for j, v in enumerate(x):
        E = exp_neg(min(m - v, 16)); S = wrap(S + E)
        if j == 0: E0 = E
    X, Y, Z = S, E0, 0
    for i in range(16):
        if Y >= 0: Y, Z = wrap(Y - (X >> i)), wrap(Z + ANG_L[i])
        else:      Y, Z = wrap(Y + (X >> i)), wrap(Z - ANG_L[i])
    return max(0, min(Z >> 4, 9999))

def main():
    n = int(sys.argv[1]) if len(sys.argv) > 1 else 60
    random.seed(7)
    vs = [[0] * 10, [5] + [0] * 9, [-512] + [511] * 9, [511] + [-512] * 9,
          list(range(1, 11)), [3, 1, 2, -1, 0, 0, 2, 3, -5, 1], [-7] * 10, [0] * 9 + [16]]
    while len(vs) < n:
        r = random.choice([3, 8, 20, 600])
        vs.append([random.randint(max(-512, -r), min(511, r)) for _ in range(10)])
    worst = 0
    with open(__file__.rsplit('/', 1)[0] + '/vektor.txt', 'w') as f:
        for x in vs:
            p = softmax_hw(x)
            ref = min(math.exp(x[0] - max(x)) / sum(math.exp(v - max(x)) for v in x) * 10000, 9999)
            worst = max(worst, abs(p - ref))
            f.write(' '.join(map(str, x)) + ' %d\n' % p)
    print('%d vektor, galat model terhadap softmax eksak maks %.2f satuan (0,01 %%)' % (len(vs), worst))

if __name__ == '__main__':
    main()
