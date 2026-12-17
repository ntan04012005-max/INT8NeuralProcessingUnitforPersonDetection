# -*- coding: utf-8 -*-
"""
Self-check suite for golden_model.py.   Run:  python test_golden_model.py

Every check compares against a reference that is INDEPENDENT of the code
under test (pure-Python-int transcription of gemmlowp, a naive direct
convolution loop, a float model) -- never against the model's own output.
"""
import math

import numpy as np

import golden_model as gm

RNG = np.random.default_rng(0)
FAILURES = []


def check(name, cond, detail=""):
    print(f"[{'PASS' if cond else 'FAIL'}] {name}" + (f"  -- {detail}" if (detail and not cond) else ""))
    if not cond:
        FAILURES.append(name)


def rand_int8(shape):
    return RNG.integers(-128, 128, size=shape).astype(np.int8)


# --------------------------------------------------------------------------
# Independent references (plain Python ints)
# --------------------------------------------------------------------------

def c_div(a, b):
    """C/C++ integer division: truncate toward zero."""
    q = abs(a) // abs(b)
    return q if (a >= 0) == (b > 0) else -q


def ref_srdhm(a, b):
    # gemmlowp fixedpoint.h, scalar int32 SaturatingRoundingDoublingHighMul
    if a == b == -(1 << 31):
        return (1 << 31) - 1
    ab = a * b
    nudge = (1 << 30) if ab >= 0 else (1 - (1 << 30))
    return c_div(ab + nudge, 1 << 31)


def ref_rdbpot(x, e):
    # gemmlowp fixedpoint.h RoundingDivideByPOT (two's complement bit ops)
    mask = (1 << e) - 1
    remainder = x & mask
    threshold = (mask >> 1) + (1 if x < 0 else 0)
    return (x >> e) + (1 if remainder > threshold else 0)


def ref_mbqm(x, m0, shift, rounding):
    if rounding == "double":
        return ref_rdbpot(ref_srdhm(x, m0), -shift)
    total = 31 - shift
    return (x * m0 + (1 << (total - 1))) >> total


def ref_conv_direct(x, w, stride, pad, groups, in_zp):
    h, wid, cin = x.shape
    cout, r, s, cin_g = w.shape
    cout_g = cout // groups
    pt, pb, pl, pr = (pad[0], pad[0], pad[1], pad[1]) if len(pad) == 2 else pad
    ho = (h + pt + pb - r) // stride[0] + 1
    wo = (wid + pl + pr - s) // stride[1] + 1
    out = [[[0] * cout for _ in range(wo)] for _ in range(ho)]
    for co in range(cout):
        g = co // cout_g
        for oy in range(ho):
            for ox in range(wo):
                tot = 0
                for rr in range(r):
                    for ss in range(s):
                        iy = oy * stride[0] + rr - pt
                        ix = ox * stride[1] + ss - pl
                        for ci in range(cin_g):
                            if 0 <= iy < h and 0 <= ix < wid:
                                a = int(x[iy, ix, g * cin_g + ci])
                            else:
                                a = in_zp
                            tot += a * int(w[co, rr, ss, ci])
                out[oy][ox][co] = tot
    return np.array(out, dtype=np.int64)


def ref_quantize_multiplier(m):
    # TFLite QuantizeMultiplier with std::round (ties away from zero)
    q, shift = math.frexp(m)
    q_fixed = int(math.floor(q * (1 << 31) + 0.5))
    if q_fixed == (1 << 31):
        q_fixed //= 2
        shift += 1
    if shift < -31:
        return 0, 0
    return q_fixed, shift


# --------------------------------------------------------------------------
# 1. Requantization: bit-exact vs gemmlowp transcription
# --------------------------------------------------------------------------

def requant_random(rounding, n=20000):
    xs = RNG.integers(gm.INT32_MIN, gm.INT32_MAX + 1, size=n, dtype=np.int64)
    xs[: n // 4] = RNG.integers(-5000, 5000, size=n // 4)   # small values hit exact ties more often
    m0s = RNG.integers(1 << 30, 1 << 31, size=n)
    m0s[: n // 8] = 1 << 30                                  # exact power-of-two multipliers -> exact ties
    shifts = RNG.integers(-31, 1, size=n)
    bad = 0
    for x, m0, sh in zip(xs.tolist(), m0s.tolist(), shifts.tolist()):
        got = int(gm.multiply_by_quantized_multiplier(np.array([x]), m0, sh, rounding)[0])
        if got != ref_mbqm(x, m0, sh, rounding):
            bad += 1
    return bad


for mode in ("double", "single"):
    b = requant_random(mode)
    check(f"requant '{mode}' bit-exact vs reference on 20000 random (x, M0, shift)", b == 0, f"{b} mismatches")


def hand(rounding, x, mult, expect):
    m0, sh = gm.quantize_multiplier(mult)
    got = int(gm.multiply_by_quantized_multiplier(np.array([x]), m0, sh, rounding)[0])
    check(f"requant '{rounding}' {x}*{mult} -> {expect}", got == expect, f"got {got}")


# double (TFLite default): SRDHM ties toward +inf, RDBPOT ties away from zero
hand("double", 3, 0.5, 2)
hand("double", -3, 0.5, -1)
hand("double", -1, 0.5, 0)
hand("double", -4, 0.5, -2)
hand("double", 2, 0.25, 1)
hand("double", -2, 0.25, -1)
hand("double", -6, 0.25, -2)   # -1.5: SRDHM exact -3, RDBPOT(-3,1) ties away from zero -> -2
# single rounding: ties toward +inf everywhere
hand("single", 3, 0.5, 2)
hand("single", -3, 0.5, -1)
hand("single", -2, 0.25, 0)
hand("single", -6, 0.25, -1)


def qm_matches():
    bad = 0
    for m in RNG.uniform(1e-9, 0.9999, size=5000).tolist() + [0.5, 0.25, 2 ** -31, 2 ** -32, 0.75]:
        if gm.quantize_multiplier(m) != ref_quantize_multiplier(m):
            bad += 1
    return bad


b = qm_matches()
check("quantize_multiplier matches TFLite algorithm on 5005 multipliers", b == 0, f"{b} mismatches")


def qm_accurate():
    # independent of the algorithm: M0 must be normalised and M0*2^(shift-31)
    # must be the nearest representable value (error <= half an LSB of M0)
    from fractions import Fraction
    for m in RNG.uniform(1e-6, 0.9999, size=3000).tolist():
        m0, sh = gm.quantize_multiplier(m)
        if not ((1 << 30) <= m0 < (1 << 31)):
            return False
        err = abs(Fraction(m0) * Fraction(2) ** (sh - 31) - Fraction(m))
        if err > Fraction(2) ** (sh - 32):
            return False
    return True


check("quantize_multiplier: M0 normalised, error <= 0.5 LSB (3000 values)", qm_accurate())


def rejects(fn):
    try:
        fn()
        return False
    except (ValueError, OverflowError):
        return True


check("shift > 0 (multiplier >= 1) is rejected (A5)",
      rejects(lambda: gm.multiply_by_quantized_multiplier(np.array([5]), *gm.quantize_multiplier(3.0))))
check("requant input outside INT32 is rejected (A4)",
      rejects(lambda: gm.multiply_by_quantized_multiplier(np.array([1 << 31]), 1 << 30, -1)))


# --------------------------------------------------------------------------
# 2. MAC: tiled and fast both bit-exact vs a naive direct loop
# --------------------------------------------------------------------------

def mac_case(label, h, wid, cin, cout, r, s, stride, pad, depthwise=False, in_zp=0, rows=16, cols=16):
    x = rand_int8((h, wid, cin))
    if depthwise:
        cout = cin
        w = rand_int8((cin, r, s, 1))
        groups = cin
    else:
        w = rand_int8((cout, r, s, cin))
        groups = 1
    p = gm.ConvParams(stride=stride, pad=pad, groups=groups, in_zp=in_zp)
    ref = ref_conv_direct(x, w, stride, pad, groups, in_zp)
    fast = gm.conv2d_int8_fast(x, w, p)
    tr = []
    tiled = gm.conv2d_int8_tiled(x, w, p, rows=rows, cols=cols, trace=tr)
    tag = f"{label} (Cin={cin},Cout={cout},{r}x{s},s={stride[0]},pad={pad[0]},zp={in_zp},array={rows}x{cols})"
    check(f"fast == direct  {tag}", np.array_equal(fast, ref))
    check(f"tiled == direct {tag}", np.array_equal(tiled, ref))

    k_len = r * s if depthwise else r * s * cin
    n_col = cin if depthwise else cout
    kt, ct = -(-k_len // rows), -(-n_col // cols)
    ho, wo = ref.shape[:2]
    check(f"trace has {kt} K-tiles x {ct} col-tiles per pixel {tag}", len(tr) == ho * wo * kt * ct)
    last = [e for e in tr if e["k_tile"] == kt - 1]
    ok = all(np.array_equal(e["psum"][:min(cols, n_col - e["col_tile"] * cols)],
                            ref[e["oy"], e["ox"], e["col_tile"] * cols:e["col_tile"] * cols + cols])
             for e in last)
    pad_cols_zero = all((e["psum"][min(cols, n_col - e["col_tile"] * cols):] == 0).all() for e in tr)
    check(f"trace last K-tile == output, padded columns stay 0 {tag}", ok and pad_cols_zero)


mac_case("conv divisible", 5, 5, 16, 16, 3, 3, (1, 1), (1, 1))
mac_case("conv1-like K=27 (2 K-tiles)", 7, 7, 3, 8, 3, 3, (2, 2), (1, 1))
mac_case("conv Cin/Cout non-divisible", 5, 5, 17, 20, 3, 3, (1, 1), (1, 1))
mac_case("pointwise Cin=33 Cout=15", 4, 4, 33, 15, 1, 1, (1, 1), (0, 0))
mac_case("pointwise Cin=8 Cout=40", 3, 3, 8, 40, 1, 1, (1, 1), (0, 0))
mac_case("depthwise C=16", 6, 6, 16, 0, 3, 3, (1, 1), (1, 1), depthwise=True)
mac_case("depthwise C=10 (<16)", 6, 6, 10, 0, 3, 3, (1, 1), (1, 1), depthwise=True)
mac_case("depthwise C=37 stride 2", 9, 9, 37, 0, 3, 3, (2, 2), (1, 1), depthwise=True)
mac_case("depthwise 5x5 taps > 16 rows", 7, 7, 6, 0, 5, 5, (1, 1), (2, 2), depthwise=True)
mac_case("conv in_zp=-7 with padding", 5, 5, 5, 6, 3, 3, (1, 1), (1, 1), in_zp=-7)
mac_case("conv TF-SAME s2 asymmetric pad", 8, 8, 3, 8, 3, 3, (2, 2), (0, 1, 0, 1), in_zp=-5)
mac_case("depthwise TF-SAME s2 asymmetric pad", 8, 8, 20, 0, 3, 3, (2, 2), (0, 1, 0, 1), depthwise=True, in_zp=4)

check("same_padding(96,96,3x3,s2) == (0,1,0,1)  [conv1 of target net]",
      gm.same_padding(96, 96, 3, 3, (2, 2)) == (0, 1, 0, 1))
check("same_padding(48,48,3x3,s1) == (1,1,1,1)", gm.same_padding(48, 48, 3, 3, (1, 1)) == (1, 1, 1, 1))
check("same_padding(3,3,3x3,s2) == (1,1,1,1)  [odd size, 3x3 at the net's tail]",
      gm.same_padding(3, 3, 3, 3, (2, 2)) == (1, 1, 1, 1))
mac_case("conv small 4x4 array", 5, 5, 9, 10, 3, 3, (1, 1), (1, 1), rows=4, cols=4)


def fc_ok():
    x = rand_int8((50,))
    w = rand_int8((3, 50))
    ref = [sum(int(x[i]) * int(w[o, i]) for i in range(50)) for o in range(3)]
    return (gm.fully_connected(x, w).tolist() == ref and
            gm.fully_connected(x, w, fast=False).tolist() == ref)


check("fully_connected (fast & tiled) == direct dot product", fc_ok())


def overflow_fires():
    x = np.full((3, 3, 4), 127, dtype=np.int8)
    w = np.full((1, 3, 3, 4), 127, dtype=np.int8)
    p = gm.ConvParams(acc_bits=16)
    return rejects(lambda: gm.conv2d_int8_fast(x, w, p)) and rejects(lambda: gm.conv2d_int8_tiled(x, w, p))


check("accumulator overflow raises on both paths (A4)", overflow_fires())


# --------------------------------------------------------------------------
# 2b. MAC core beat model (mac_schedule) vs plain-loop references
#     Every beat is checked, not only the final output: column sums, running
#     psum, gating counts, and that junk in disabled slots is ignored.
# --------------------------------------------------------------------------

def ref_window(x, r, s, stride, pad4, in_zp, oy, ox):
    """im2col vector of one output pixel in (r, s, c) order (A6), plain loops,
    spatial padding = in_zp."""
    h, wid, cin = x.shape
    pt, _, pl, _ = pad4
    out = []
    for rr in range(r):
        for ss in range(s):
            for ci in range(cin):
                iy, ix = oy * stride[0] + rr - pt, ox * stride[1] + ss - pl
                out.append(int(x[iy, ix, ci]) if 0 <= iy < h and 0 <= ix < wid else in_zp)
    return out


def beat_case(label, x, w, stride, pad, depthwise, in_zp, cfg, garbage_seed=None):
    pad4 = (pad[0], pad[0], pad[1], pad[1]) if len(pad) == 2 else pad
    groups = x.shape[2] if depthwise else 1
    garbage = np.random.default_rng(garbage_seed) if garbage_seed is not None else None
    sched = gm.mac_schedule(x, w, gm.ConvParams(stride, pad, groups, in_zp), cfg, garbage=garbage)
    rows, cols = cfg.rows, cfg.cols
    cout, r, s, _ = w.shape
    cin = x.shape[2]
    k_len = r * s if depthwise else r * s * cin
    n_col = cin if depthwise else cout
    ref = ref_conv_direct(x, w, stride, pad, groups, in_zp)
    ho, wo = ref.shape[:2]

    def term(win, k, ch):
        if depthwise:
            rr, ss = divmod(k, s)
            return win[k * cin + ch] * int(w[ch, rr, ss, 0])
        t, ci = divmod(k, cin)
        rr, ss = divmod(t, s)
        return win[k] * int(w[ch, rr, ss, ci])

    def act_of(win, k, ch):
        return win[k * cin + ch] if depthwise else win[k]

    bad = dict(col=0, psum=0, active=0, flags=0)
    exp_zero = exp_zp = 0
    wins = {}
    for b in sched.beats:
        win = wins.setdefault((b.oy, b.ox), ref_window(x, r, s, stride, pad4, in_zp, b.oy, b.ox))
        k0, k1 = b.k_tile * rows, min((b.k_tile + 1) * rows, k_len)
        valid_c = min(cols, n_col - b.col_tile * cols)
        for c in range(cols):
            ch = b.col_tile * cols + c
            exp_col = sum(term(win, k, ch) for k in range(k0, k1)) if c < valid_c else 0
            exp_ps = sum(term(win, k, ch) for k in range(0, k1)) if c < valid_c else 0
            bad["col"] += int(b.col_sum[c]) != exp_col
            bad["psum"] += int(b.psum[c]) != exp_ps
        vals = [act_of(win, k, b.col_tile * cols + c) for k in range(k0, k1) for c in range(valid_c)]
        n_en, n_nz = len(vals), sum(v != 0 for v in vals)
        exp_zero += n_en - n_nz
        exp_zp += sum(v == in_zp for v in vals)
        bad["active"] += b.active != (n_nz if cfg.zero_gate else n_en) or b.active_nogate != n_en
        bad["flags"] += (b.k_first != (b.k_tile == 0) or b.k_last != (k1 == k_len) or
                         list(b.row_en) != [i < k1 - k0 for i in range(rows)] or
                         list(b.col_en) != [i < valid_c for i in range(cols)])
    st = sched.stats
    kt, ct = -(-k_len // rows), -(-n_col // cols)
    stats_ok = (st["beats"] == ho * wo * kt * ct and st["useful_mac"] == ho * wo * n_col * k_len and
                st["zero_gated"] == exp_zero and st["zp_code"] == exp_zp and
                st["pe_slots"] == st["beats"] * rows * cols)
    tag = f"{label} (array {rows}x{cols}, kt_depth={cfg.kt_depth}, zero_gate={cfg.zero_gate}" + \
          (", junk in disabled slots)" if garbage is not None else ")")
    check(f"beat model output == direct conv            {tag}", np.array_equal(sched.acc, ref))
    check(f"every beat: column sums & psum == loop ref  {tag}", bad["col"] == 0 and bad["psum"] == 0, str(bad))
    check(f"every beat: active count, row/col_en, flags {tag}", bad["active"] == 0 and bad["flags"] == 0, str(bad))
    check(f"stats: beats, MACs, zero/zp counts          {tag}", stats_ok, str(st))
    return sched


A16 = gm.ArrayConfig()                        # the Fig.1 configuration
x8 = rand_int8((8, 8, 3))
beat_case("conv1-like K=27 (2 K-tiles), M=8, SAME s2, zp=-128", x8, rand_int8((8, 3, 3, 3)),
          (2, 2), (0, 1, 0, 1), False, -128, A16, garbage_seed=1)
beat_case("pointwise K=40 (3 K-tiles), M=20 (2 col tiles)", rand_int8((3, 3, 40)), rand_int8((20, 1, 1, 40)),
          (1, 1), (0, 0), False, -128, A16, garbage_seed=2)
beat_case("depthwise C=10 (<16 columns), zp=-128", rand_int8((6, 6, 10)), rand_int8((10, 3, 3, 1)),
          (1, 1), (1, 1), True, -128, A16, garbage_seed=3)
beat_case("depthwise C=37 (3 col tiles) SAME s2", rand_int8((9, 9, 37)), rand_int8((37, 3, 3, 1)),
          (2, 2), (1, 1, 1, 1), True, 5, A16, garbage_seed=4)
beat_case("depthwise 5x5 = 25 taps (2 K-tiles)", rand_int8((6, 6, 5)), rand_int8((5, 5, 5, 1)),
          (1, 1), (2, 2), True, 0, A16, garbage_seed=5)
xz = rand_int8((5, 5, 6))
xz[RNG.random(xz.shape) < 0.5] = 0              # half the activations are raw 0 -> data gating fires
wz = rand_int8((12, 3, 3, 6))
sz = beat_case("conv with 50% zero activations", xz, wz, (1, 1), (1, 1), False, 0, A16, garbage_seed=6)
sn = beat_case("conv with 50% zero activations", xz, wz, (1, 1), (1, 1), False, 0,
               gm.ArrayConfig(zero_gate=False), garbage_seed=6)
check("zero gating never changes a value, and does fire on this data",
      np.array_equal(sz.acc, sn.acc) and sz.stats["zero_gated"] > 0 and
      sum(b.active for b in sz.beats) < sum(b.active for b in sn.beats))
beat_case("small 4x4 array, K=45 -> 12 K-tiles", rand_int8((4, 4, 5)), rand_int8((6, 3, 3, 5)),
          (1, 1), (1, 1), False, -3, gm.ArrayConfig(rows=4, cols=4, kt_depth=12), garbage_seed=7)


def kt_depth_ok():
    x = rand_int8((1, 1, 256))
    fits = gm.mac_schedule(x, rand_int8((2, 1, 1, 256)), gm.ConvParams(), A16, emit_beats=False)
    return fits.k_tiles == 16 and rejects(
        lambda: gm.mac_schedule(rand_int8((1, 1, 257)), rand_int8((2, 1, 1, 257)), gm.ConvParams(), A16))


check("weight RF depth: K=256 fits 16 K-slots (VWW Kmax), K=257 is rejected", kt_depth_ok())


def col_width_ok():
    # One full K-tile of 16 rows, every product = (-128)*(-128) = 2^14 -> column sum 2^18,
    # which needs 20 signed bits: the default col_bits = 16 + clog2(16) must hold it,
    # 19 bits must not. The real VWW weights are in [-127, 127] -> 19 bits would be enough.
    x = np.full((1, 1, 16), -128, dtype=np.int8)
    w128 = np.full((1, 1, 1, 16), -128, dtype=np.int8)
    w127 = np.full((1, 1, 1, 16), -127, dtype=np.int8)
    p = gm.ConvParams()
    s20 = gm.mac_schedule(x, w128, p, A16)
    return (A16.col_w == 20 and int(s20.beats[0].col_sum[0]) == 1 << 18 and
            rejects(lambda: gm.mac_schedule(x, w128, p, gm.ArrayConfig(col_bits=19))) and
            int(gm.mac_schedule(x, w127, p, gm.ArrayConfig(col_bits=19)).beats[0].col_sum[0]) == 16 * 128 * 127)


check("column adder width: 20 bits hold 16*(-128)^2, 19 bits overflow (enough only for weights >= -127)",
      col_width_ok())


# --------------------------------------------------------------------------
# 3. End-to-end layer: exact vs integer reference, semantics vs float model
# --------------------------------------------------------------------------

def e2e(label, kind, cin, cout, r, s, stride, pad, in_zp, out_zp, act, rounding, hw=6):
    if kind == "depthwise":
        cout = cin
        x = rand_int8((hw, hw, cin))
        w = rand_int8((cin, r, s, 1))
        groups = cin
    else:
        x = rand_int8((hw, hw, cin))
        w = rand_int8((cout, r, s, cin))
        groups = 1
    scale_x, scale_out = 0.05, 0.9
    scale_w = RNG.uniform(0.002, 0.02, size=cout)
    bias = RNG.integers(-3000, 3000, size=cout)

    got = gm.run_layer(x, w, bias, scale_x, scale_w, scale_out, in_zp=in_zp, out_zp=out_zp,
                       kind=kind, stride=stride, pad=pad, act=act, rounding=rounding, fast=False)

    if pad == "same":   # TF SAME, written out by hand for the sizes used below
        pad = {(6, 3, 2): (0, 1, 0, 1), (7, 3, 2): (1, 1, 1, 1), (6, 3, 1): (1, 1, 1, 1)}[(hw, r, stride[0])]
    raw = ref_conv_direct(x, w, stride, pad, groups, in_zp)
    wsum = [int(v) for v in w.astype(np.int64).reshape(cout, -1).sum(axis=1)]
    lo = max(out_zp, -128) if act in ("relu", "relu6") else -128
    hi_int = min(127, out_zp + int(math.floor(6.0 / scale_out + 0.5))) if act == "relu6" else 127
    hi_flt = min(127.0, out_zp + 6.0 / scale_out) if act == "relu6" else 127.0
    exact = np.empty(raw.shape, dtype=np.int64)
    flt = np.empty(raw.shape, dtype=np.float64)
    for co in range(cout):
        m0, sh = ref_quantize_multiplier(scale_x * scale_w[co] / scale_out)
        for idx in np.ndindex(raw.shape[:2]):
            a = int(raw[idx + (co,)]) + int(bias[co]) - in_zp * wsum[co]
            exact[idx + (co,)] = min(hi_int, max(lo, ref_mbqm(a, m0, sh, rounding) + out_zp))
            real = a * scale_x * scale_w[co]          # dequantized pre-activation
            flt[idx + (co,)] = min(hi_flt, max(lo, real / scale_out + out_zp))
    tag = f"{label} ({kind},Cin={cin},Cout={cout},in_zp={in_zp},out_zp={out_zp},act={act},{rounding})"
    check(f"run_layer bit-exact vs integer reference {tag}", np.array_equal(got.astype(np.int64), exact))
    err = np.abs(got.astype(np.float64) - flt).max()
    check(f"run_layer within 1 LSB of float model   {tag}", err <= 1.0, f"max err {err:.3f}")


e2e("conv", "conv", 17, 20, 3, 3, (1, 1), (1, 1), in_zp=0, out_zp=0, act="none", rounding="double")
e2e("conv zp", "conv", 5, 18, 3, 3, (2, 2), (1, 1), in_zp=-9, out_zp=4, act="relu", rounding="double")
e2e("depthwise", "depthwise", 19, 0, 3, 3, (1, 1), (1, 1), in_zp=3, out_zp=-2, act="relu", rounding="double")
e2e("pointwise", "pointwise", 33, 15, 1, 1, (1, 1), (0, 0), in_zp=-128, out_zp=-128, act="none", rounding="double")
e2e("conv single", "conv", 17, 20, 3, 3, (1, 1), (1, 1), in_zp=6, out_zp=1, act="none", rounding="single")
e2e("conv SAME s2 relu6", "conv", 3, 8, 3, 3, (2, 2), "same", in_zp=-1, out_zp=-3, act="relu6", rounding="double")
e2e("dw SAME s2 odd", "depthwise", 21, 0, 3, 3, (2, 2), "same", in_zp=2, out_zp=0, act="relu6", rounding="double", hw=7)
e2e("dw SAME s1", "depthwise", 12, 0, 3, 3, (1, 1), "same", in_zp=0, out_zp=5, act="relu6", rounding="single")


def act_range_ok():
    ok = gm.activation_range("none", 0.1, 3) == (-128, 127)
    ok &= gm.activation_range("relu", 0.1, -20) == (-20, 127)
    ok &= gm.activation_range("relu6", 0.1, -20) == (-20, 40)          # -20 + 60
    ok &= gm.activation_range("relu6", 0.0235, -128) == (-128, 127)    # 6/0.0235=255.3 -> clipped
    return ok


check("activation_range none/relu/relu6 hand values", act_range_ok())
check("out_zp outside int8 is rejected",
      rejects(lambda: gm.requantize(np.zeros((1, 1)), np.zeros(1), np.array([1 << 30]), np.array([-1]), out_zp=200)))


def fc_e2e():
    x = rand_int8((40,))
    w = rand_int8((5, 40))
    out = gm.run_layer(x, w, np.zeros(5, dtype=np.int64), 0.05, 0.01, 0.5, kind="fc")
    return out.shape == (5,) and out.dtype == np.int8


check("run_layer fc returns int8 vector (Cout,)", fc_e2e())


# --------------------------------------------------------------------------
# 4. avg_pool2d_int8 vs a hand-written C++-semantics reference
# --------------------------------------------------------------------------

def ref_avg_pool(x, ph, pw, sh, sw, act_min, act_max):
    # tensorflow/lite/kernels/internal/reference/integer_ops/pooling.h (int8):
    #   acc = acc > 0 ? (acc + filter_count / 2) / filter_count
    #                 : (acc - filter_count / 2) / filter_count;
    h, w_, c = x.shape
    ho = (h - ph) // sh + 1
    wo = (w_ - pw) // sw + 1
    count = ph * pw
    out = np.empty((ho, wo, c), dtype=np.int64)
    for oy in range(ho):
        for ox in range(wo):
            for ch in range(c):
                acc = int(x[oy * sh:oy * sh + ph, ox * sw:ox * sw + pw, ch].astype(np.int64).sum())
                q = c_div(acc + count // 2, count) if acc > 0 else c_div(acc - count // 2, count)
                out[oy, ox, ch] = min(act_max, max(act_min, q))
    return out


def avgpool_case(label, h, w_, c, pool=None, stride=None, act_min=-128, act_max=127):
    x = rand_int8((h, w_, c))
    got = gm.avg_pool2d_int8(x, pool=pool, stride=stride, act_min=act_min, act_max=act_max)
    ph, pw = pool if pool else (h, w_)
    sh, sw = stride if stride else (ph, pw)
    ref = ref_avg_pool(x, ph, pw, sh, sw, act_min, act_max)
    check(f"avg_pool2d_int8 matches C-semantics reference {label} (HxW={h}x{w_},C={c})",
          np.array_equal(got.astype(np.int64), ref))


avgpool_case("global pool (VWW tail: 3x3xC -> 1x1xC)", 3, 3, 20)
avgpool_case("global pool odd window 5x5", 5, 5, 7)
avgpool_case("windowed 2x2 s2 on 6x6", 6, 6, 4, pool=(2, 2), stride=(2, 2))
avgpool_case("global pool with clamp act_min=out_zp", 4, 4, 6, act_min=10, act_max=127)
avgpool_case("global pool, mostly-negative values (checks truncation direction)", 3, 3, 5)

check("avg_pool2d_int8 hand values: mean -2.5 -> -3, +2.5 -> 3 (ties away from zero)",
      gm.avg_pool2d_int8(np.array([[[-2], [-3]], [[-2], [-3]]], dtype=np.int8)).item() == -3 and
      gm.avg_pool2d_int8(np.array([[[2], [3]], [[2], [3]]], dtype=np.int8)).item() == 3)
check("avg_pool2d_int8 rejects window larger than input",
      rejects(lambda: gm.avg_pool2d_int8(rand_int8((3, 3, 2)), pool=(4, 4))))


print("\n" + "=" * 60)
if FAILURES:
    print(f"{len(FAILURES)} FAILURE(S):")
    for f in FAILURES:
        print(" -", f)
    raise SystemExit(1)
print("ALL CHECKS PASSED")
