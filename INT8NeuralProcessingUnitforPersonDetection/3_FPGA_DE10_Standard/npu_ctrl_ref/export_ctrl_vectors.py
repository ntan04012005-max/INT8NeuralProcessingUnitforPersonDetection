# -*- coding: utf-8 -*-
"""
Sinh vector kiem thu cho cac khoi phia B (ban tham chieu npu_ctrl_ref/):

  ag_vectors.txt   -- addr_gen: anh vao (nap san Activation SRAM) + dong beat mong
                      doi cua MOT tile cot. Che do A lay tu golden_model.mac_schedule()
                      (act_row cua tung beat); che do B dung lai dang IF-3 moi
                      (ncol + cot moi, OI-4) tu anh da chen padding, kiem lai bang
                      mo hinh win_shift voi act_pe cua mac_schedule.
  pool_vectors.txt -- pool_unit: anh vao + ket qua golden_model.avg_pool2d_int8()
  wb_vectors.txt   -- writeback: dong ket qua IF-5 + noi dung SRAM mong doi

Dinh dang chung (hex, byte bu hai):
  C <ten>
  D <desc 140 bit, 35 chu so hex>  <ct>
  M <tu> <32 hex: 16 byte, byte 0 truoc>          nap Activation SRAM
  A <row_en> <col_en> <kslot> <k_first> <k_last> <16 byte act_row>     beat che do A
  B <col_en> <ncol> <144 byte act_col [j][kr][c]>                       beat che do B
  R <mask> <16 byte>                                                     ket qua IF-5 dua vao
  X <tu> <mat na 16 bit> <16 byte>                kiem Activation SRAM sau khi chay
  E                                               het ca
  END
Chay (trong npu_ctrl_ref/):  python export_ctrl_vectors.py
"""
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.normpath(os.path.join(HERE, "..", "golden_model")))
import golden_model as gm  # noqa: E402

COLS = 16
FIELDS = [("kind", 2), ("r", 2), ("s", 2), ("stride", 2), ("pad_t", 2), ("pad_b", 2), ("pad_l", 2),
          ("pad_r", 2), ("h_in", 8), ("w_in", 8), ("c_in", 9), ("c_out", 9), ("in_zp", 8), ("out_zp", 8),
          ("act_min", 8), ("act_max", 8), ("act_in_base", 16), ("act_out_base", 16), ("w_base", 14),
          ("p_base", 12)]                                     # tu bit 0 len, dung thu tu desc_t


def pack_desc(**f):
    v, pos = 0, 0
    for name, w in FIELDS:
        x = int(f.get(name, 0)) & ((1 << w) - 1)
        v |= x << pos
        pos += w
    assert pos == 140
    return v


def hx(v):
    return format(int(v) & 0xFF, "02x")


def mem_lines(f, base, data):
    """data: mang byte (int8) dat tu dia chi byte base (chia het cho 16)."""
    b = np.asarray(data, dtype=np.int64).reshape(-1)
    n = (len(b) + 15) // 16
    pad = np.zeros(n * 16, dtype=np.int64)
    pad[:len(b)] = b
    for i in range(n):
        f.write(f"M {base // 16 + i:x} " + " ".join(hx(x) for x in pad[i * 16:(i + 1) * 16]) + "\n")


def img(rng, h, w, c, zp):
    x = rng.integers(-128, 128, size=(h, w, c)).astype(np.int8)
    x[rng.random(x.shape) < 0.3] = zp
    return x


# ------------------------------------------------------------------ addr_gen
def ag_case(f, rng, name, h, w, c, kind, r, stride, cout, ct, base, in_zp=-128):
    x = img(rng, h, w, c, in_zp)
    pad = gm.same_padding(h, w, r, r, (stride, stride))
    if kind == 1:
        wt = rng.integers(-128, 128, size=(c, r, r, 1)).astype(np.int8)
        p = gm.ConvParams((stride, stride), pad, c, in_zp)
    else:
        wt = rng.integers(-128, 128, size=(cout, r, r, c)).astype(np.int8)
        p = gm.ConvParams((stride, stride), pad, 1, in_zp)
    sched = gm.mac_schedule(x, wt, p)
    desc = pack_desc(kind=kind, r=r, s=r, stride=stride, pad_t=pad[0], pad_b=pad[1], pad_l=pad[2],
                     pad_r=pad[3], h_in=h, w_in=w, c_in=c, c_out=(c if kind == 1 else cout), in_zp=in_zp,
                     act_in_base=base)
    f.write(f"C {name}\nD {desc:035x} {ct}\n")
    mem_lines(f, base, x)
    xp, _, _ = gm._prepare(x, wt, p)
    sy, sx = p.stride
    nb = 0
    win = None
    for b in sched.beats:
        if b.col_tile != ct:
            continue
        ce = sum(1 << i for i, e in enumerate(b.col_en) if e)
        if kind != 1:
            re = sum(1 << i for i, e in enumerate(b.row_en) if e)
            f.write(f"A {re:x} {ce:x} {b.k_tile} {int(b.k_first)} {int(b.k_last)} "
                    + " ".join(hx(v) for v in b.act) + "\n")
        else:
            lo = ct * COLS
            vc = min(COLS, c - lo)
            window = xp[b.oy * sy:b.oy * sy + 3, b.ox * sx:b.ox * sx + 3, lo:lo + vc]
            ncol = 3 if b.ox == 0 else sx
            col = np.zeros((3, 3, COLS), dtype=np.int64)
            for j in range(ncol):
                col[j, :, :vc] = window[:, 3 - ncol + j, :]
            # kiem lai bang mo hinh win_shift: phai ra dung act_pe cua golden
            win = [col[0], col[1], col[2]] if ncol == 3 else \
                  ([win[2], col[0], col[1]] if ncol == 2 else [win[1], win[2], col[0]])
            ape = np.array([win[t % 3][t // 3] for t in range(9)])
            assert np.array_equal(ape[:, :vc], b.act[:9, :vc].astype(np.int64)), name
            f.write(f"B {ce:x} {ncol} " + " ".join(hx(v) for v in col.reshape(-1)) + "\n")
        nb += 1
    f.write("E\n")
    return nb


# ------------------------------------------------------------------ pool
def pool_case(f, rng, name, h, w, c, k, stride, base, obase, amin=-128, amax=127):
    x = img(rng, h, w, c, -128)
    y = gm.avg_pool2d_int8(x, pool=(k, k), stride=(stride, stride), act_min=amin, act_max=amax)
    desc = pack_desc(kind=3, r=k, s=k, stride=stride, h_in=h, w_in=w, c_in=c, c_out=c,
                     act_min=amin, act_max=amax, act_in_base=base, act_out_base=obase)
    f.write(f"C {name}\nD {desc:035x} 0\n")
    mem_lines(f, base, x)
    yb = y.astype(np.int64).reshape(-1)
    for i in range(len(yb) // 16):
        f.write(f"X {obase // 16 + i:x} ffff " + " ".join(hx(v) for v in yb[i * 16:(i + 1) * 16]) + "\n")
    f.write("E\n")
    return y.size


# ------------------------------------------------------------------ writeback
def wb_case(f, rng, name, ho, wo, cout, base):
    # desc sao cho f_h_out = ho, f_w_out = wo: kernel 1x1, stride 1
    desc = pack_desc(kind=2, r=1, s=1, stride=1, h_in=ho, w_in=wo, c_in=16, c_out=cout, act_out_base=base)
    y = rng.integers(-128, 128, size=(ho, wo, cout))
    f.write(f"C {name}\nD {desc:035x} 0\n")
    n = 0
    for ct in range((cout + 15) // 16):
        vc = min(16, cout - ct * 16)
        for oy in range(ho):
            for ox in range(wo):
                d = rng.integers(-128, 128, size=16)          # lan tat = rac
                d[:vc] = y[oy, ox, ct * 16:ct * 16 + vc]
                f.write(f"R {(1 << vc) - 1:x} " + " ".join(hx(v) for v in d) + "\n")
                n += 1
    flat = y.reshape(-1)
    words = {}
    for i, v in enumerate(flat):
        a = base + i
        wd, bt = a // 16, a % 16
        m, b = words.setdefault(wd, [0, [0] * 16])
        words[wd][0] |= 1 << bt
        words[wd][1][bt] = v
    for wd in sorted(words):
        m, b = words[wd]
        f.write(f"X {wd:x} {m:04x} " + " ".join(hx(v) for v in b) + "\n")
    f.write("E\n")
    return n


def write(path, fn):
    tmp = path + ".tmp"
    with open(tmp, "w") as f:
        info = fn(f)
        f.write("END\n")
    os.replace(tmp, path)
    print(f"  {os.path.basename(path)}: {info}  ({os.path.getsize(path) / 1e6:.1f} MB)")


def main():
    rng = np.random.default_rng(31)

    def ag(f):
        cs = [  # ten, h, w, c, kind, r, stride, cout, ct, base
            ("vww_conv1_96x96x3_s2", 96, 96, 3, 0, 3, 2, 8, 0, 0),
            ("syn_conv_9x9x3_s2_ct1_zp3", 9, 9, 3, 0, 3, 2, 20, 1, 0x1230 & ~15),
            ("syn_conv_4x4x28_k252", 4, 4, 28, 0, 3, 1, 16, 0, 0x4000),
            ("vww_pw1_48x48x8", 48, 48, 8, 2, 1, 1, 16, 0, 0x8000),
            ("vww_pw5_12x12x64_ct2", 12, 12, 64, 2, 1, 1, 64, 2, 0x100),
            ("vww_pw13_3x3x256_ct15", 3, 3, 256, 2, 1, 1, 256, 15, 0xF000),
            ("vww_fc_1x1x256", 1, 1, 256, 2, 1, 1, 2, 0, 0x20),
            ("vww_dw1_48x48x8_s1", 48, 48, 8, 1, 3, 1, 8, 0, 0x2000),
            ("vww_dw2_48x48x16_s2", 48, 48, 16, 1, 3, 2, 16, 0, 0x3000),
            ("vww_dw3_24x24x32_s1_ct1", 24, 24, 32, 1, 3, 1, 32, 1, 0x40),
            ("vww_dw12_6x6x128_s2_ct7", 6, 6, 128, 1, 3, 2, 128, 7, 0x9000),
            ("vww_dw13_3x3x256_s1_ct15", 3, 3, 256, 1, 3, 1, 256, 15, 0x0),
        ]
        tot = 0
        for c in cs:
            n = ag_case(f, rng, *c[:9], base=c[9], in_zp=(3 if "zp3" in c[0] else -128))
            tot += n
        return f"{len(cs)} ca, {tot} beat"

    def pool(f):
        n = pool_case(f, rng, "vww_avgpool_3x3x256", 3, 3, 256, 3, 3, 0x1000, 0x2000)
        n += pool_case(f, rng, "syn_pool_4x4x32_k2s2_clamp", 4, 4, 32, 2, 2, 0x0, 0x400, -100, 90)
        n += pool_case(f, rng, "syn_pool_5x5x16_k3s1", 5, 5, 16, 3, 1, 0x800, 0x100)
        return f"3 ca, {n} gia tri"

    def wb(f):
        n = wb_case(f, rng, "conv1_like_48x48x8", 48, 48, 8, 0x8000)
        n += wb_case(f, rng, "odd_3x5x8", 3, 5, 8, 0x10)
        n += wb_case(f, rng, "fc_1x1x2", 1, 1, 2, 0x800)
        n += wb_case(f, rng, "two_tiles_6x6x32", 6, 6, 32, 0x100)
        n += wb_case(f, rng, "three_tiles_3x3x48", 3, 3, 48, 0x400)
        n += wb_case(f, rng, "sixteen_tiles_3x3x256", 3, 3, 256, 0x2000)   # 16 tile: bat loi tran 4 bit
        return f"6 ca, {n} vector"

    write(os.path.join(HERE, "ag_vectors.txt"), ag)
    write(os.path.join(HERE, "pool_vectors.txt"), pool)
    write(os.path.join(HERE, "wb_vectors.txt"), wb)


if __name__ == "__main__":
    main()
