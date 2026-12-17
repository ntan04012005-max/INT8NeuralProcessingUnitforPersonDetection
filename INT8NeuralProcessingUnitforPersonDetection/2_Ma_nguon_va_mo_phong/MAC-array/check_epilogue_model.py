# -*- coding: utf-8 -*-
"""
Kiem chung thuat toan cua epilogue.sv voi golden model, va sinh tep vector
cho tb_epilogue.sv.

1. rtl_lane() mo phong DUNG tung phep toan bit cua epilogue.sv (cung thu tu,
   cung do rong: cong 32 bit, nhan 64 bit, nudge, chia lam tron ve 0, RDBPOT,
   cong out_zp, kep). Viet bang so nguyen Python, doc lap voi numpy cua golden.
2. So rtl_lane() voi golden_model.requantize() tren:
     - cac ca bien bat buoc (Muc 5.5.1 tai lieu): M0 = 0, n = 0, n = 31,
       bias ~ +-2^30, acc + bias cham bien INT32, gia tri roi DUNG NUA o buoc 2
       va o buoc 3, acc am, kep dung bien act_min / act_max
     - >= 1.000.000 bo ngau nhien
   Lech mot bo la dung lai, khong ghi tep.
3. Kiem tra cac ca bien THUC SU duoc cham toi (khong "PASS cho co").
4. Voi --export: ghi tep epilogue_vectors.txt, xu ly TUNG KHUC, khong nap
   ca trieu bo vao RAM.

Dinh dang tep (thap phan co dau, rieng mask la hex):
    P <out_zp> <act_min> <act_max> <bias_0> <m0_0> <n_0> ... <bias_15> <m0_15> <n_15>
    B <mask> <acc_0> .. <acc_15> <exp_0> .. <exp_15>
    END
Moi khoi P (tham so 16 lan + cau hinh lop) theo sau la cac dong B dung chung tham so.

Chay (trong thu muc MAC-array):
    python check_epilogue_model.py            # chi kiem chung
    python check_epilogue_model.py --export   # kiem chung + ghi epilogue_vectors.txt
"""
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.normpath(os.path.join(HERE, "..", "golden_model")))
import golden_model as gm  # noqa: E402

LANES = 16
INT32_MIN, INT32_MAX = -(1 << 31), (1 << 31) - 1
N_RANDOM_BLOCKS = 3907          # x 16 dong B x 16 lan = 1.000.192 bo ngau nhien
BEATS_PER_BLOCK = 16
OUT_FILE = os.path.join(HERE, "epilogue_vectors.txt")


def wrap(x, bits):
    """Giu bits bit thap, doc lai nhu so co dau (giong thanh ghi phan cung)."""
    x &= (1 << bits) - 1
    return x - (1 << bits) if x >> (bits - 1) else x


# ----------------------------------------------------------------------------
# Mo hinh bit-level cua epilogue.sv
# ----------------------------------------------------------------------------
cover = dict(m0_zero=0, n0=0, n31=0, tie2=0, tie3_pos=0, tie3_neg=0,
             clamp_lo=0, clamp_hi=0, in_range=0, edge_int32=0)


def rtl_lane(acc, bias, m0, n, out_zp, act_min, act_max):
    v = wrap(acc + bias, 32)                       # S1: cong 32 bit
    p = wrap(v * m0, 64)                           # S2: m0 duong, nhan 64 bit
    nudge = (1 << 30) if p >= 0 else 1 - (1 << 30)
    q = wrap(p + nudge, 64)
    hi = (q >> 31) if q >= 0 else -((-q) >> 31)    # chia 2^31 lam tron ve 0
    mask = (1 << n) - 1
    rem = hi & mask
    thr = (mask >> 1) + (1 if hi < 0 else 0)
    r = (hi >> n) + (1 if rem > thr else 0)        # >> cua Python = dich so hoc
    y = r + out_zp

    # dem do phu ca bien
    if m0 == 0: cover["m0_zero"] += 1
    if n == 0: cover["n0"] += 1
    if n == 31: cover["n31"] += 1
    if (p & ((1 << 31) - 1)) == (1 << 30): cover["tie2"] += 1          # p / 2^31 co phan le dung 0,5
    if n > 0 and rem == (1 << (n - 1)):
        cover["tie3_neg" if hi < 0 else "tie3_pos"] += 1                # hi / 2^n roi dung nua
    if acc + bias in (INT32_MIN, INT32_MAX): cover["edge_int32"] += 1
    if y < act_min:
        cover["clamp_lo"] += 1
        return act_min
    if y > act_max:
        cover["clamp_hi"] += 1
        return act_max
    cover["in_range"] += 1
    return y


# ----------------------------------------------------------------------------
# Sinh du lieu
# ----------------------------------------------------------------------------
def act_range(rng):
    k = rng.integers(4)
    if k == 0:
        return -128, 127                           # khong kich hoat
    zp = int(rng.integers(-128, 128))
    if k == 1:
        return max(-128, zp), 127                   # kieu ReLU
    lo, hi = sorted(int(x) for x in rng.integers(-128, 128, 2))
    return lo, hi                                   # bat ky (co the lo == hi)


def realistic_acc(rng, bias, m0, n):
    """acc sao cho ket qua truoc khi kep thuong roi vao dai INT8 -> phu duong lam tron."""
    if m0 == 0:
        return int(rng.integers(-(1 << 30), 1 << 30))
    mult = m0 / float(1 << (31 + n))
    t = int(rng.integers(-200, 201))
    v = int(round(t / mult)) + int(rng.integers(-3, 4))
    v = max(INT32_MIN, min(INT32_MAX, v))
    return max(INT32_MIN, min(INT32_MAX, v - bias))


def random_block(rng):
    out_zp = int(rng.integers(-128, 128))
    act_min, act_max = act_range(rng)
    bias, m0, n = [], [], []
    for _ in range(LANES):
        u = rng.random()
        if u < 0.08:
            m = 0                                               # M0 = 0 co that o VWW
        elif u < 0.70:
            m = int(rng.integers(1 << 30, 1 << 31))             # dai M0 that cua TFLite
        else:
            m = int(rng.integers(0, 1 << 31))
        nn = int(rng.integers(0, 32))
        b = int(rng.integers(-(1 << 24), 1 << 24)) if rng.random() < 0.7 \
            else int(rng.integers(-(1 << 30), (1 << 30) + 1))
        bias.append(b); m0.append(m); n.append(nn)
    accs = np.empty((BEATS_PER_BLOCK, LANES), dtype=np.int64)
    for i in range(BEATS_PER_BLOCK):
        for c in range(LANES):
            if rng.random() < 0.6:
                accs[i, c] = realistic_acc(rng, bias[c], m0[c], n[c])
            else:
                lo = max(INT32_MIN, INT32_MIN - bias[c])
                hi = min(INT32_MAX, INT32_MAX - bias[c])
                accs[i, c] = int(rng.integers(lo, hi + 1))
    return out_zp, act_min, act_max, bias, m0, n, accs


def edge_blocks():
    """Cac ca bien bat buoc, moi phan tu: (out_zp, act_min, act_max, bias, m0, n, accs)."""
    blocks = []
    full = (-128, 127)

    # 1. M0 = 0: ket qua phai bang out_zp sau khi kep
    for zp, lo, hi in ((5, -128, 127), (-128, -128, 127), (100, -10, 20), (-50, 0, 127)):
        accs = np.array([[INT32_MIN, -7, 0, 9, 1 << 20, -(1 << 20), INT32_MAX, 1,
                          -1, 123, -123, 1 << 29, -(1 << 29), 2, -2, 77]] * 2, dtype=np.int64)
        accs[1] = accs[1][::-1]
        blocks.append((zp, lo, hi, [0] * LANES, [0] * LANES, [7] * LANES, accs))

    # 2. n = 0 va n = 31, M0 lon nho
    for nn in (0, 31):
        m0s = [(1 << 31) - 1, 1 << 30, 1, 3, 1234567891, 2000000000, 1 << 31 >> 1, 7] * 2
        accs = np.array([[INT32_MIN + (1 << 30), -(1 << 30), -1000, -1, 0, 1, 1000, (1 << 30) - 1,
                          -5, 5, -(1 << 25), 1 << 25, -77, 77, -3, 3]], dtype=np.int64)
        blocks.append((0, *full, [0] * LANES, m0s, [nn] * LANES, accs))

    # 3. bias ~ +-2^30 va acc + bias cham dung bien INT32
    b = [1 << 30, -(1 << 30)] * 8
    accs = np.array([[INT32_MAX - (1 << 30), INT32_MIN + (1 << 30)] * 8,
                     [(1 << 30) - 1, -(1 << 30)] * 8], dtype=np.int64)
    blocks.append((0, *full, b, [(1 << 31) - 1] * LANES, [31] * LANES, accs))
    blocks.append((0, *full, b, [1 << 30] * LANES, [20] * LANES, accs))

    # 4. roi dung nua o buoc 2: M0 = 2^30 (= 0,5) va v le -> p / 2^31 co phan le 0,5
    v_odd = [1, -1, 3, -3, 255, -255, 12345, -12345, 99, -99, 7, -7, 1001, -1001, 13, -13]
    accs = np.array([v_odd, [x * 3 for x in v_odd]], dtype=np.int64)
    blocks.append((0, *full, [0] * LANES, [1 << 30] * LANES, [0] * LANES, accs))
    blocks.append((0, *full, [0] * LANES, [1 << 30] * LANES, [1] * LANES, accs))

    # 5. roi dung nua o buoc 3: M0 = 2^31 - 1 cho hi = v, chon v = (2k+1) * 2^(n-1)
    for nn in (1, 2, 3, 5, 8, 12, 16, 20, 24, 28, 30):
        h = 1 << (nn - 1)
        ks = [1, 3, 5, 7, 9, 11, 13, 15]
        row = [k * h for k in ks] + [-k * h for k in ks]
        row = [x for x in row if abs(x) <= (1 << 30)]
        row = (row * LANES)[:LANES]
        blocks.append((0, *full, [0] * LANES, [(1 << 31) - 1] * LANES, [nn] * LANES,
                       np.array([row], dtype=np.int64)))

    # 6. kep dung bien: act_min == act_max, kieu ReLU6, out_zp o hai dau
    m0s = [1 << 30] * LANES
    accs = np.array([list(range(-8, 8)), list(range(-400, 400, 50))], dtype=np.int64)
    for zp, lo, hi in ((0, 0, 0), (-128, -128, -122), (127, 100, 127), (-128, -128, 127)):
        blocks.append((zp, lo, hi, [0] * LANES, m0s, [0] * LANES, accs))
    return blocks


# ----------------------------------------------------------------------------
# Chay
# ----------------------------------------------------------------------------
def check_block(out_zp, act_min, act_max, bias, m0, n, accs):
    shift = -np.array(n, dtype=np.int64)
    gold = gm.requantize(accs, np.array(bias, dtype=np.int64), np.array(m0, dtype=np.int64),
                         shift, out_zp, act_min, act_max).astype(np.int64)
    for i in range(accs.shape[0]):
        for c in range(LANES):
            got = rtl_lane(int(accs[i, c]), bias[c], m0[c], n[c], out_zp, act_min, act_max)
            if got != gold[i, c]:
                raise SystemExit(f"LECH: acc={accs[i, c]} bias={bias[c]} M0={m0[c]} n={n[c]} "
                                 f"out_zp={out_zp} kep=[{act_min},{act_max}]  "
                                 f"mo hinh RTL={got} golden={gold[i, c]}")
    return gold


def write_block(f, out_zp, act_min, act_max, bias, m0, n, accs, gold, rng):
    f.write(f"P {out_zp} {act_min} {act_max} "
            + " ".join(f"{bias[c]} {m0[c]} {n[c]}" for c in range(LANES)) + "\n")
    for i in range(accs.shape[0]):
        mask = 0xFFFF if rng.random() < 0.5 else int(rng.integers(1, 1 << 16))
        f.write(f"B {mask:x} " + " ".join(str(int(x)) for x in accs[i]) + " "
                + " ".join(str(int(x)) for x in gold[i]) + "\n")


def main(argv):
    export = "--export" in argv
    rng = np.random.default_rng(2026)
    tmp = OUT_FILE + ".tmp"                        # chi doi ten thanh tep that khi moi bo deu khop
    f = open(tmp, "w") if export else None
    total = 0
    ok = False
    try:
        for blk in edge_blocks():
            gold = check_block(*blk)
            total += blk[6].size
            if f: write_block(f, *blk, gold, rng)
        print(f"Ca bien: {total} bo, khop golden")

        for k in range(N_RANDOM_BLOCKS):           # tung khoi nho -> RAM gan nhu khong doi
            blk = random_block(rng)
            gold = check_block(*blk)
            total += blk[6].size
            if f: write_block(f, *blk, gold, rng)
            if (k + 1) % 500 == 0:
                print(f"  ... {total:,} bo da khop")
        if f: f.write("END\n")

        print(f"\nTONG: {total:,} bo, mo hinh RTL khop golden 100 %")
        print("Do phu ca bien:")
        for key, val in cover.items():
            print(f"  {key:<11} {val:>9,}")
        missing = [k for k, v in cover.items() if v == 0]
        if missing:
            raise SystemExit(f"CHUA CHAM CA BIEN: {missing}")
        ok = True
    finally:
        if f:
            f.close()
            if ok:
                os.replace(tmp, OUT_FILE)
                print(f"\nDa ghi {OUT_FILE} ({os.path.getsize(OUT_FILE) / 1e6:.1f} MB)")
            else:
                os.remove(tmp)                     # tep do chinh script tao ra, khong de lai rac


if __name__ == "__main__":
    main(sys.argv)
