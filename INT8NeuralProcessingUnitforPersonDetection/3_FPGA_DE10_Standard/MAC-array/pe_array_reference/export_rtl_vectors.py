# -*- coding: utf-8 -*-
"""
Export the golden beat stream of the Fig.1 MAC core (golden_model.mac_schedule)
as a text vector file for an RTL testbench of mac_core.sv (not written yet).
Output goes to ./vectors next to this script.

Usage:
    python export_rtl_vectors.py                          # synthetic cases -> mac_core_vectors.txt
    python export_rtl_vectors.py vww_96_int8.tflite       # + real VWW layers -> vww_layers.txt  (needs tflite)

Every schedule is first checked against conv2d_int8_fast (an independent
numpy implementation); nothing is written if they disagree. Disabled
activation slots and padded weight slots are filled with random junk, so the
RTL must really use row_en / col_en instead of relying on zero data.

File format (one command per line, data in hex two's complement, the rest decimal):
    C <case> <name>                                   start of a test case
    W <row> <kslot> <w_0> .. <w_{COLS-1}>             write one PE row of one K-slot
    D                                                 drain: wait until all beats are out
    B <mode_b> <row_en> <col_en> <kidx> <k_first> <k_last>
      <acts> <psum_0> .. <psum_{COLS-1}> <active_zero_gate> <active_no_gate>
         row_en / col_en: hex bit masks (bit i = row / column i)
         acts: mode A = ROWS bytes (act_row), mode B = ROWS*COLS bytes (act_pe, row-major)
         psum: expected psum row after this beat (int32)
         active_*: expected active_cnt with ZERO_GATE = 1 / 0
    END
"""
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.normpath(os.path.join(HERE, "..", "..", "golden_model")))

import golden_model as gm   # noqa: E402  (thuc_hien/golden_model)

OUT_DIR = os.path.join(HERE, "vectors")
CFG = gm.ArrayConfig()        # 16 x 16, KT_DEPTH = 16, ZERO_GATE = 1 -- must match tb_mac_core.sv


def hx(v, bits):
    return format(int(v) & ((1 << bits) - 1), "x")


def mask(bits):
    return format(sum(1 << i for i, b in enumerate(bits) if b), "x")


def emit_case(f, idx, name, x, w, p, seed):
    sched = gm.mac_schedule(x, w, p, CFG, garbage=np.random.default_rng(seed))
    ref = gm.conv2d_int8_fast(x, w, p)
    if not np.array_equal(sched.acc, ref):
        raise SystemExit(f"golden self-check failed for case {name}: beat model != conv2d_int8_fast")
    rows, cols = CFG.rows, CFG.cols
    ab = sched.stats
    f.write(f"C {idx} {name}\n")
    beats_by_tile = {}
    for b in sched.beats:
        beats_by_tile.setdefault(b.col_tile, []).append(b)
    mode_b = 1 if sched.mode == "B" else 0
    for ct in range(sched.c_tiles):
        f.write("D\n")                                   # never overwrite weights still in flight
        for kt in range(sched.k_tiles):
            for r in range(rows):
                f.write(f"W {r} {kt} " + " ".join(hx(v, 8) for v in sched.weights[ct, kt, r]) + "\n")
        for b in beats_by_tile[ct]:
            acts = b.act.reshape(-1)
            f.write(f"B {mode_b} {mask(b.row_en)} {mask(b.col_en)} {b.k_tile} {int(b.k_first)} {int(b.k_last)} "
                    + " ".join(hx(v, 8) for v in acts) + " "
                    + " ".join(hx(v, 32) for v in b.psum) + f" {b.active} {b.active_nogate}\n")
    f.write("D\n")
    util = ab["useful_mac"] / ab["pe_slots"]
    print(f"  {idx:2d} {name:28s} mode {sched.mode}  K={sched.k_len:4d} ({sched.k_tiles:2d} K-tiles)  "
          f"cols={sched.n_col:4d} ({sched.c_tiles:2d} tiles)  beats={ab['beats']:6d}  util={100*util:5.1f}%  "
          f"raw-0 gated={100*ab['zero_gated']/max(ab['useful_mac'],1):5.1f}%  "
          f"code==in_zp={100*ab['zp_code']/max(ab['useful_mac'],1):5.1f}%")
    return ab["beats"]


def rnd(rng, shape):
    return rng.integers(-128, 128, size=shape).astype(np.int8)


def synthetic_cases(rng):
    C = gm.ConvParams
    cases = []
    x = rnd(rng, (8, 8, 3))
    cases.append(("conv1_like_K27_M8_s2_zp-128", x, rnd(rng, (8, 3, 3, 3)),
                  C((2, 2), (0, 1, 0, 1), 1, -128)))
    cases.append(("dw_C10_zp-128", rnd(rng, (6, 6, 10)), rnd(rng, (10, 3, 3, 1)), C((1, 1), (1, 1), 10, -128)))
    cases.append(("pw_K40_M20", rnd(rng, (3, 3, 40)), rnd(rng, (20, 1, 1, 40)), C()))
    cases.append(("dw_C37_s2", rnd(rng, (9, 9, 37)), rnd(rng, (37, 3, 3, 1)), C((2, 2), (1, 1, 1, 1), 37, 5)))
    cases.append(("pw_K256_KTmax", rnd(rng, (2, 2, 256)), rnd(rng, (16, 1, 1, 256)), C()))
    cases.append(("dw5x5_25taps_2Ktiles", rnd(rng, (6, 6, 5)), rnd(rng, (5, 5, 5, 1)), C((1, 1), (2, 2), 5, 0)))
    xz = rnd(rng, (5, 5, 6))
    xz[rng.random(xz.shape) < 0.5] = 0
    cases.append(("conv_50pct_zero_act", xz, rnd(rng, (12, 3, 3, 6)), C((1, 1), (1, 1), 1, 0)))
    cases.append(("fc_256_to_2", rnd(rng, (1, 1, 256)), rnd(rng, (2, 1, 1, 256)), C()))
    # worst case for the column adder and the psum row: every product (-128)*(-128)
    cases.append(("extreme_all_minus128", np.full((1, 1, 256), -128, np.int8),
                  np.full((16, 1, 1, 256), -128, np.int8), C()))
    return cases


def vww_cases(tflite_path):
    import run_tflite_model as rt
    layers = rt.load_layers(tflite_path)
    rng = np.random.default_rng(0)
    x = rng.integers(-128, 128, size=(96, 96, 3)).astype(np.int8)
    wanted = {0: "vww_op00_conv1_3x3s2", 1: "vww_op01_dw1", 2: "vww_op02_pw1",
              26: "vww_op26_pw13_K256", 29: "vww_op29_fc"}
    cases = []
    for k, L in enumerate(layers):
        if k > max(wanted):
            break
        if k in wanted:
            if L["kind"] == "fc":
                xi, w, p = x.reshape(1, 1, -1), L["w"].reshape(L["w"].shape[0], 1, 1, -1), gm.ConvParams(in_zp=L["in_zp"])
            else:
                pad = gm.same_padding(x.shape[0], x.shape[1], L["w"].shape[1], L["w"].shape[2], L["stride"]) \
                    if L["padding"] == 0 else (0, 0)
                groups = x.shape[2] if L["kind"] == "depthwise" else 1
                xi, w, p = x, L["w"], gm.ConvParams(L["stride"], pad, groups, L["in_zp"])
            cases.append((wanted[k], xi, w, p))
        x = rt.run_golden(L, x)         # real activations for the next layer
    return cases


def write(path, cases, seed0):
    os.makedirs(OUT_DIR, exist_ok=True)
    total = 0
    with open(path, "w") as f:
        for i, (name, x, w, p) in enumerate(cases):
            total += emit_case(f, i, name, x, w, p, seed0 + i)
        f.write("END\n")
    print(f"  -> {path}  ({total} beats, {os.path.getsize(path) / 1e6:.2f} MB)\n")


def main(argv):
    print(f"MAC core {CFG.rows}x{CFG.cols}, KT_DEPTH={CFG.kt_depth}, column adder {CFG.col_w} bit, "
          f"psum {CFG.psum_bits} bit\n")
    print("synthetic cases:")
    write(os.path.join(OUT_DIR, "mac_core_vectors.txt"), synthetic_cases(np.random.default_rng(2026)), 100)
    if len(argv) > 1:
        print("real VWW layers (random input image, real weights, real activations between layers):")
        write(os.path.join(OUT_DIR, "vww_layers.txt"), vww_cases(argv[1]), 200)


if __name__ == "__main__":
    main(sys.argv)
