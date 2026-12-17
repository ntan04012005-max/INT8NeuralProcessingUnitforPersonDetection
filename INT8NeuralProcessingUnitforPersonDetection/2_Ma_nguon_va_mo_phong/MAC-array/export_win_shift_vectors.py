# -*- coding: utf-8 -*-
"""
Sinh vector cho tb_win_shift.sv tu golden model, va kiem chung thuat toan dich
cua so cua win_shift.sv TRUOC khi ghi tep.

Voi moi lop depthwise:
  - golden_model.mac_schedule() cho ra act_pe mong doi cua tung beat (che do B)
  - script dung lai dong beat ma B se gui qua IF-3 moi: so cot moi (ncol) va
    cac cot moi cua cua so (da chen padding = in_zp), dung nhu quyet dinh OI-4:
        dau dong ra (ox = 0)  -> ncol = 3, gui ca 3 cot
        cac diem anh sau      -> ncol = stride, gui stride cot ben phai
  - mo hinh Python cua win_shift dung lai act_pe tu cac cot moi; phai khop golden
    o 9 hang dau va moi cot dang bat. Lech la dung, khong ghi tep.
Chen them, voi xac suat nho, cac beat che do A (mode_b = 0) mang du lieu rac:
cua so phai GIU NGUYEN qua cac beat nay.

Dinh dang tep (byte hex bu hai):
    C <ten>
    S <ncol> <col_en> <144 byte act_col> <144 byte act_pe mong doi>
        act_col: [cot moi j][hang kernel kr][kenh c], cot j >= ncol la rac
        act_pe : [tap t = kr*3 + kc][kenh c]
    A <ncol> <144 byte rac>          beat che do A: cua so khong duoc doi
    END

Chay (trong thu muc MAC-array):  python export_win_shift_vectors.py
"""
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.normpath(os.path.join(HERE, "..", "golden_model")))
import golden_model as gm  # noqa: E402

COLS = 16
OUT_FILE = os.path.join(HERE, "win_shift_vectors.txt")
NOISE_PCT = 3


def hx(v):
    return format(int(v) & 0xFF, "02x")


def cases(rng):
    C = gm.ConvParams
    out = []

    def dw(name, h, w, c, stride, in_zp):
        x = rng.integers(-128, 128, size=(h, w, c)).astype(np.int8)
        k = rng.integers(-128, 128, size=(c, 3, 3, 1)).astype(np.int8)
        pad = gm.same_padding(h, w, 3, 3, (stride, stride))
        out.append((name, x, k, C((stride, stride), pad, c, in_zp)))

    # tong hop: so kenh le, tile cot cuoi chi bat mot phan, stride 2 padding lech
    dw("syn_dw_9x9x37_s2", 9, 9, 37, 2, -128)
    dw("syn_dw_6x6x10_s1", 6, 6, 10, 1, -128)
    dw("syn_dw_7x5x20_s1", 7, 5, 20, 1, 3)
    dw("syn_dw_8x8x16_s2", 8, 8, 16, 2, 0)
    dw("syn_dw_1x1x16_s1", 1, 1, 16, 1, -128)
    # dung kich thuoc cac lop depthwise cua VWW (du lieu ngau nhien)
    for h, c, s in ((48, 8, 1), (48, 16, 2), (24, 32, 1), (24, 32, 2), (12, 64, 1),
                    (12, 64, 2), (6, 128, 1), (6, 128, 2), (3, 256, 1)):
        dw(f"vww_dw_{h}x{h}x{c}_s{s}", h, h, c, s, -128)
    return out


def main():
    rng = np.random.default_rng(2026)
    n_beats = n_noise = n_bytes = 0
    ncol_seen = {1: 0, 2: 0, 3: 0}
    tmp = OUT_FILE + ".tmp"
    ok = False
    f = open(tmp, "w")
    try:
        for name, x, k, p in cases(rng):
            sched = gm.mac_schedule(x, k, p)               # golden: act_pe mong doi cua tung beat
            xp, _, _ = gm._prepare(x, k, p)                # anh da chen padding = in_zp
            sy, sx = p.stride
            cin = x.shape[2]
            f.write(f"C {name}\n")
            win = None                                     # mo hinh thanh ghi cua so: (3 cot, 3 hang, 16 kenh)
            for b in sched.beats:
                lo = b.col_tile * COLS
                vc = min(COLS, cin - lo)
                window = xp[b.oy * sy:b.oy * sy + 3, b.ox * sx:b.ox * sx + 3, lo:lo + vc]   # (3, 3, vc)

                # B gui: ncol va cac cot moi (kenh ngoai pham vi = rac)
                ncol = 3 if b.ox == 0 else sx
                start = 3 - ncol
                act_col = rng.integers(-128, 128, size=(3, 3, COLS))
                for j in range(ncol):
                    act_col[j, :, :vc] = window[:, start + j, :]

                # mo hinh win_shift
                if ncol == 3:
                    win = [act_col[0], act_col[1], act_col[2]]
                elif ncol == 2:
                    win = [win[2], act_col[0], act_col[1]]
                else:
                    win = [win[1], win[2], act_col[0]]
                act_pe = np.array([win[t % 3][t // 3] for t in range(9)])      # (9, 16)

                # doi chieu golden: 9 hang dau, cac cot dang bat
                if not np.array_equal(act_pe[:, :vc], b.act[:9, :vc].astype(np.int64)):
                    raise SystemExit(f"LECH o {name}: tile {b.col_tile} diem anh ({b.oy},{b.ox}) ncol={ncol}")

                col_en = (1 << vc) - 1
                f.write(f"S {ncol} {col_en:x} " + " ".join(hx(v) for v in act_col.reshape(-1)) + " "
                        + " ".join(hx(v) for v in act_pe.reshape(-1)) + "\n")
                n_beats += 1
                ncol_seen[ncol] += 1

                if rng.integers(100) < NOISE_PCT:          # beat che do A chen giua
                    junk = rng.integers(-128, 128, size=3 * 3 * COLS)
                    f.write(f"A {int(rng.integers(1, 4))} " + " ".join(hx(v) for v in junk) + "\n")
                    n_noise += 1
            print(f"  {name:<24} {len(sched.beats):6d} beat  khop golden")
        f.write("END\n")
        if min(ncol_seen.values()) == 0:
            raise SystemExit(f"CHUA PHU DU ncol: {ncol_seen}")
        ok = True
    finally:
        f.close()
        if ok:
            os.replace(tmp, OUT_FILE)
        else:
            os.remove(tmp)                                 # tep do chinh script tao ra

    print(f"\nTONG: {n_beats:,} beat che do B khop golden, {n_noise} beat che do A chen giua")
    print(f"ncol = 1: {ncol_seen[1]:,}   ncol = 2: {ncol_seen[2]:,}   ncol = 3: {ncol_seen[3]:,}")
    print(f"Da ghi {OUT_FILE} ({os.path.getsize(OUT_FILE) / 1e6:.1f} MB)")


if __name__ == "__main__":
    main()
