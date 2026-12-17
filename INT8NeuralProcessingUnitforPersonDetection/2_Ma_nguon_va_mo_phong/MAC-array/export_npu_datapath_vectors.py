# -*- coding: utf-8 -*-
"""
Sinh vector cho tb_npu_datapath.sv: dong lenh ma B se gui qua IF-1 ... IF-4, va
ket qua INT8 mong doi o IF-5 cho tung beat k_last.

Hai nhom ca thu:
  1. TOAN BO MANG VWW THAT (vww_96_int8.tflite, 29 lop tinh toan: conv1, 13 cap
     depthwise/pointwise, FC), chay tren mot anh vao ngau nhien. Ngo vao moi lop
     la ngo ra cua lop truoc. KET QUA MONG DOI LAY TU TFLITE THAT (LiteRT, bo
     kernel tham chieu BUILTIN_REF), khong phai tu golden model -> tham chieu
     doc lap. Golden model (mac_schedule + requantize) phai khop tensor TFLite
     tung bit, lech la dung, khong ghi tep.
  2. Ca tong hop nho, phu cac goc VWW khong co: in_zp != -128 (duong tat zp
     khong duoc kich), M0 = 0, n = 0, n = 31, relu6, out_zp bat ky, K = 256 du
     16 K-tile, so kenh le. Tham chieu: conv2d_int8_fast + requantize.
Dong beat che do B duoc dung lai thanh dang IF-3 moi (OI-4: ncol + cot moi) va
kiem bang mo hinh win_shift nhu export_win_shift_vectors.py.

Moi o khong dung (hang/cot tat, trong so dem, tham so lan ngoai pham vi, cot
moi j >= ncol) deu chua RAC ngau nhien.

Dinh dang tep (byte va so 32 bit: hex bu hai; con lai thap phan):
    C <ca> <ten>
    D                                    cho o_mac_idle = 1 (B chi nap khi idle)
    G <mode_b> <in_zp> <out_zp> <act_min> <act_max>          IF-1 (i_cfg_load)
    P <lan> <bias> <m0> <n>                                    IF-4
    W <hang> <kslot> <w_0> .. <w_15>                           IF-2
    B <row_en> <col_en> <kslot> <k_first> <k_last> <ncol> <du lieu>      IF-3
        che do A: 16 byte act_row, che do B: 144 byte act_col [j][kr][c]
    O <mask> <y_0> .. <y_15>             ket qua mong doi cua beat k_last ngay tren
    E <beats> <act_zg> <act_ng> <byp_zg> <byp_ng>
        tong bo dem cua ca (IF-6), act/byp ung voi ZERO_GATE = 1 / 0 (byp khi BYPASS = 1)
    END

Chay (trong thu muc MAC-array):  python export_npu_datapath_vectors.py
"""
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
GM_DIR = os.path.normpath(os.path.join(HERE, "..", "golden_model"))
sys.path.insert(0, GM_DIR)
import golden_model as gm          # noqa: E402
import run_tflite_model as rtm     # noqa: E402  (doc tep .tflite -> lop, trong so)

MODEL = os.path.normpath(os.path.join(HERE, "..", "model", "vww_96_int8.tflite"))
OUT_FILE = os.path.join(HERE, "npu_datapath_vectors.txt")
ROWS = COLS = 16
CFG = gm.ArrayConfig()


def hx(v, bits=8):
    return format(int(v) & ((1 << bits) - 1), "0%dx" % (bits // 4))


def bits(mask):
    return format(sum(1 << i for i, b in enumerate(mask) if b), "x")


# ----------------------------------------------------------------------------
# mot lop -> dong lenh
# ----------------------------------------------------------------------------
def emit_layer(f, idx, name, x, w, p, bias_fused, m0, n, out_zp, act_min, act_max, y_ref, rng):
    """x (H,W,Cin) int8, w theo bo cuc golden, p ConvParams; y_ref (Ho,Wo,Cout) int8 tham chieu."""
    sched = gm.mac_schedule(x, w, p, CFG, garbage=rng)
    shift = -np.asarray(n, dtype=np.int64)
    y_gm = gm.requantize(sched.acc, bias_fused, m0, shift, out_zp, act_min, act_max)
    if not np.array_equal(y_gm, y_ref):
        raise SystemExit(f"LECH o {name}: golden (mac_schedule + requantize) != tham chieu "
                         f"({int((y_gm != y_ref).sum())} gia tri)")

    mode_b = sched.mode == "B"
    xp, _, _ = gm._prepare(x, w, p)
    sy, sx = p.stride
    cout = y_ref.shape[-1]
    zp_m128 = p.in_zp == -128

    f.write(f"C {idx} {name}\nD\n")
    f.write(f"G {int(mode_b)} {hx(p.in_zp)} {hx(out_zp)} {hx(act_min)} {hx(act_max)}\n")

    by_tile = {}
    for b in sched.beats:
        by_tile.setdefault(b.col_tile, []).append(b)

    cnt = dict(beats=0, act_zg=0, act_ng=0, byp_zg=0, byp_ng=0)
    win = None
    for ct in range(sched.c_tiles):
        lo = ct * COLS
        vc = min(COLS, cout - lo)
        f.write("D\n")
        # IF-4: 16 lan, lan ngoai pham vi mang rac
        for c in range(COLS):
            if c < vc:
                bb, mm, nn = int(bias_fused[lo + c]), int(m0[lo + c]), int(n[lo + c])
            else:
                bb = int(rng.integers(-(1 << 31), 1 << 31))
                mm = int(rng.integers(0, 1 << 31))
                nn = int(rng.integers(0, 32))
            f.write(f"P {c} {hx(bb, 32)} {hx(mm, 32)} {nn}\n")
        # IF-2
        for kt in range(sched.k_tiles):
            for r in range(ROWS):
                f.write(f"W {r} {kt} " + " ".join(hx(v) for v in sched.weights[ct, kt, r]) + "\n")
        # IF-3
        for b in by_tile[ct]:
            if mode_b:
                window = xp[b.oy * sy:b.oy * sy + 3, b.ox * sx:b.ox * sx + 3, lo:lo + vc]
                ncol = 3 if b.ox == 0 else sx
                act_col = rng.integers(-128, 128, size=(3, 3, COLS))
                for j in range(ncol):
                    act_col[j, :, :vc] = window[:, 3 - ncol + j, :]
                # mo hinh win_shift
                if ncol == 3:
                    win = [act_col[0], act_col[1], act_col[2]]
                elif ncol == 2:
                    win = [win[2], act_col[0], act_col[1]]
                else:
                    win = [win[1], win[2], act_col[0]]
                act_pe = np.array([win[t % 3][t // 3] for t in range(9)])
                if not np.array_equal(act_pe[:, :vc], b.act[:9, :vc].astype(np.int64)):
                    raise SystemExit(f"LECH o {name}: cua so win_shift != golden tai ({b.oy},{b.ox})")
                payload = act_col.reshape(-1)
                act_eff = b.act.astype(np.int64)
            else:
                ncol = 0
                payload = b.act
                act_eff = np.broadcast_to(b.act.astype(np.int64)[:, None], (ROWS, COLS))
            f.write(f"B {bits(b.row_en)} {bits(b.col_en)} {b.k_tile} {int(b.k_first)} {int(b.k_last)} "
                    f"{ncol} " + " ".join(hx(v) for v in payload) + "\n")
            if b.k_last:
                y = np.zeros(COLS, dtype=np.int64)
                y[:vc] = y_ref[b.oy, b.ox, lo:lo + vc]
                f.write(f"O {bits(b.col_en)} " + " ".join(hx(v) for v in y) + "\n")

            # bo dem mong doi (dinh nghia y het mac_unit.sv)
            en = b.row_en[:, None] & b.col_en[None, :]
            zero = act_eff == 0
            cheap = (zp_m128 & (act_eff == -128)) | (sched.weights[ct, b.k_tile].astype(np.int64) == 0)
            cnt["beats"] += 1
            cnt["act_zg"] += int((en & ~zero).sum())
            cnt["act_ng"] += int(en.sum())
            cnt["byp_zg"] += int((en & ~zero & cheap).sum())
            cnt["byp_ng"] += int((en & cheap).sum())
            if b.active != int((en & ~zero).sum()):
                raise SystemExit(f"LECH o {name}: dem active khac golden")
    f.write("D\n")
    f.write(f"E {cnt['beats']} {cnt['act_zg']} {cnt['act_ng']} {cnt['byp_zg']} {cnt['byp_ng']}\n")
    return sched, cnt


# ----------------------------------------------------------------------------
# nhom 1: mang VWW that, tham chieu TFLite
# ----------------------------------------------------------------------------
def vww_cases(rng):
    from ai_edge_litert import interpreter as tfl
    layers = rtm.load_layers(MODEL)
    it = tfl.Interpreter(model_path=MODEL, experimental_op_resolver_type=tfl.OpResolverType.BUILTIN_REF,
                         experimental_preserve_all_tensors=True)
    it.allocate_tensors()
    x = rng.integers(-128, 128, size=(96, 96, 3)).astype(np.int8)
    it.set_tensor(it.get_input_details()[0]["index"], x[None])
    it.invoke()
    ops = it._get_ops_details()

    out = []
    names = {"conv": "conv", "depthwise": "dw", "fc": "fc"}
    n_conv = n_dw = 0
    for k, L in enumerate(layers):
        if L["kind"] == "softmax":
            break
        y_tfl = it.get_tensor(ops[k]["outputs"][0])
        if L["kind"] in ("conv", "depthwise", "fc"):
            cout = L["w"].shape[0]
            m0, shift = gm.layer_requant_params(L["in_scale"], L["w_scale"], L["out_scale"], cout)
            act_min, act_max = gm.activation_range(L["act"], L["out_scale"], L["out_zp"])
            if L["kind"] == "fc":
                xin = x.reshape(1, 1, -1)
                w = L["w"].reshape(cout, 1, 1, -1)
                p = gm.ConvParams((1, 1), (0, 0), 1, L["in_zp"])
            else:
                xin, w = x, L["w"]
                pad = gm.same_padding(x.shape[0], x.shape[1], w.shape[1], w.shape[2], L["stride"]) \
                    if L["padding"] == 0 else (0, 0)
                p = gm.ConvParams(L["stride"], pad, x.shape[2] if L["kind"] == "depthwise" else 1, L["in_zp"])
            bias_fused = gm.fold_input_zero_point(L["bias"], w, L["in_zp"])
            if L["kind"] == "depthwise":
                n_dw += 1
                tag = f"dw{n_dw}"
            elif L["kind"] == "conv":
                tag = "conv1" if n_conv == 0 else f"pw{n_conv}"
                n_conv += 1
            else:
                tag = "fc"
            h, wd = xin.shape[:2]
            name = f"vww_{k:02d}_{tag}_{h}x{wd}x{xin.shape[2]}_to_{cout}"
            y_ref = y_tfl.reshape(1, 1, cout) if L["kind"] == "fc" else y_tfl[0]
            out.append((name, xin, w, p, bias_fused, m0, -shift, L["out_zp"], act_min, act_max, y_ref))
        # ngo vao lop sau = tensor TFLite (doc lap voi golden)
        x = y_tfl[0] if y_tfl.ndim == 4 else y_tfl.reshape(-1)
    return out


# ----------------------------------------------------------------------------
# nhom 2: ca tong hop
# ----------------------------------------------------------------------------
def synthetic_cases(rng):
    C = gm.ConvParams
    out = []

    def make(name, h, wd, cin, cout, r, stride, in_zp, depthwise=False, act="relu6", w_zero=0.5, x_zp=0.4):
        x = rng.integers(-128, 128, size=(h, wd, cin)).astype(np.int8)
        x[rng.random(x.shape) < x_zp] = in_zp                     # nhieu ma = in_zp (so 0 that)
        x[rng.random(x.shape) < 0.05] = 0                          # va mot it ma 0 (gating)
        if depthwise:
            w = rng.integers(-128, 128, size=(cin, r, r, 1)).astype(np.int8)
            groups = cin
        else:
            w = rng.integers(-128, 128, size=(cout, r, r, cin)).astype(np.int8)
            groups = 1
        w[rng.random(w.shape) < w_zero] = 0
        pad = gm.same_padding(h, wd, r, r, (stride, stride))
        p = C((stride, stride), pad, groups, in_zp)
        acc = gm.conv2d_int8_fast(x, w, p)                          # tham chieu doc lap voi mac_schedule
        co = acc.shape[-1]
        m0 = rng.integers(1 << 30, 1 << 31, size=co)
        n = rng.integers(0, 32, size=co)
        # goc: M0 = 0, n = 0, n = 31, M0 nho
        m0[0] = 0
        n[1 % co] = 0
        m0[1 % co] = rng.integers(1, 1 << 12)
        n[2 % co] = 31
        # bias sao cho (acc + bias) * M0 >> (31 + n) roi vao vung INT8 o phan lon kenh
        bias = rng.integers(-(1 << 20), 1 << 20, size=co)
        out_zp = int(rng.integers(-128, 128))
        if act == "relu6":
            act_min, act_max = max(-128, out_zp), min(127, out_zp + int(rng.integers(1, 120)))
        else:
            act_min, act_max = -128, 127
        y = gm.requantize(acc, bias, m0, -n, out_zp, act_min, act_max)
        out.append((name, x, w, p, bias, m0, n, out_zp, act_min, act_max, y))

    make("syn_conv_9x9x3_to20_s2_zp3", 9, 9, 3, 20, 3, 2, 3)                 # K = 27, 2 tile cot le
    make("syn_conv_4x4x28_to16_k3", 4, 4, 28, 16, 3, 1, -128)                # K = 252 (16 K-tile, tile cuoi 12 hang)
    make("syn_pw_5x5x256_to33_s1", 5, 5, 256, 33, 1, 1, -128, act="none")    # K = 256 du 16 K-tile, 3 tile cot
    make("syn_dw_7x7x37_s2_zp-128", 7, 7, 37, 37, 3, 2, -128, depthwise=True)
    make("syn_dw_6x5x20_s1_zp5", 6, 5, 20, 20, 3, 1, 5, depthwise=True, act="none")
    make("syn_pw_3x3x16_to16_zp0", 3, 3, 16, 16, 1, 1, 0, w_zero=0.9)
    return out


def main():
    rng = np.random.default_rng(2027)
    cases = synthetic_cases(rng) + vww_cases(rng)
    tmp = OUT_FILE + ".tmp"
    ok = False
    tot = dict(beats=0, act_zg=0, act_ng=0, byp_zg=0, byp_ng=0, outs=0)
    f = open(tmp, "w")
    try:
        print(f"{'#':>3} {'ca':<36} {'che do':>6} {'beat':>7} {'util':>6} {'bypass':>7}")
        for idx, (name, x, w, p, bias, m0, n, out_zp, amin, amax, y) in enumerate(cases):
            sched, cnt = emit_layer(f, idx, name, x, w, p, np.asarray(bias, dtype=np.int64),
                                    np.asarray(m0, dtype=np.int64), np.asarray(n, dtype=np.int64),
                                    out_zp, amin, amax, y, rng)
            for k in cnt:
                tot[k] += cnt[k]
            tot["outs"] += sum(1 for b in sched.beats if b.k_last)
            util = cnt["act_ng"] / (cnt["beats"] * ROWS * COLS)
            byp = cnt["byp_zg"] / max(cnt["act_zg"], 1)
            print(f"{idx:3d} {name:<36} {sched.mode:>6} {cnt['beats']:7d} {100*util:5.1f}% {100*byp:6.1f}%")
        f.write("END\n")
        ok = True
    finally:
        f.close()
        if ok:
            os.replace(tmp, OUT_FILE)
        else:
            os.remove(tmp)                                  # tep do chinh script tao ra

    print(f"\nTONG: {len(cases)} ca, {tot['beats']:,} beat, {tot['outs']:,} vector ket qua")
    print(f"utilization trung binh (PE bat / PE): {100*tot['act_ng']/(tot['beats']*ROWS*COLS):.1f}%")
    print(f"PE di duong tat / PE thuc su nhan: {100*tot['byp_zg']/tot['act_zg']:.1f}%")
    print(f"Moi lop VWW khop TFLite that tung bit. Da ghi {OUT_FILE} "
          f"({os.path.getsize(OUT_FILE) / 1e6:.1f} MB)")


if __name__ == "__main__":
    main()
