# -*- coding: utf-8 -*-
"""
Golden reference model (bit-exact, integer-only) for the U01 INT8 NPU (Fig.1).

MAC stage -- two implementations that must agree bit-for-bit:
  * mac_schedule / conv2d_int8_tiled : beat-level model of the Fig.1 MAC core
    (reference RTL: thuc_hien/MAC-unit/pe_array_reference/mac_core.sv), one
    "beat" = one cycle of the array:
        act_dist -> PE[r][c] = act * W -> column adder tree -> psum row
      Mode A (conv / pointwise / FC): rows carry K = R*S*Cin (im2col order
        r,s,c), the activation of row r is broadcast to every column,
        columns carry output channels.
      Mode B (depthwise): rows carry the R*S taps, every PE gets its own
        activation, columns carry channels.
    Accumulation follows Fig.1 exactly: each column sums its ROWS products
    in the SAME beat (column adder tree, 16 + clog2(ROWS) = 20 bits), and the
    "16 x INT32" psum row adds the column sums of consecutive K-tiles of ONE
    output pixel. There is no accumulator inside the PE any more (the 32-bit
    accumulator of Bang IV IS that psum row).
    Because the K-tiles of one pixel pass back to back, every PE must hold
    the weights of all K-tiles of the current column tile: a weight register
    file of kt_depth K-slots (Kmax = 256 in VWW -> 16 slots at 16 rows).
    Loop order = the schedule the RTL runs: column tile (weights loaded
    once) -> output pixel -> K-tile. Rows beyond K and columns beyond Cout
    are disabled (row_en / col_en) and gated, never zero-padded in data.
    Emits every beat (inputs, column sums, psum, gating counts) so the same
    stream can drive an RTL testbench (pe_array_reference/export_rtl_vectors.py).
  * conv2d_int8_fast  : vectorized numpy, for full-network golden runs.

Epilogue (Fig.1): +bias -> x M0 (Q0.31) -> rounding shift n -> +out_zp ->
clamp (ReLU) -> saturate INT8.

ASSUMPTIONS -- to be ratified by the team before sign-off:
  A1. Activations: per-tensor affine (in_zp / out_zp). Weights: per-output-
      channel symmetric (zero-point 0). Standard TFLite INT8 scheme.
  A2. The PE array computes the RAW sum(x*w) (mac_unit.sv has no zero-point
      logic). The input zero-point is folded into the bias by the compiler:
      bias_fused = bias - in_zp * sum(w). Spatial padding is filled with
      in_zp (the stored code for real 0). In the real VWW model EVERY MAC
      layer has in_zp = -128 (inputs are ReLU outputs / [0,1] images), so
      the report's "pad with raw 0 because zero-point = 0" is wrong for
      this model: padding with 0 changes outputs by up to 255 LSB.
  A3. Rounding. Two options, selected by `rounding=`:
      "double" (default) -- TFLite reference kernels / gemmlowp:
          SaturatingRoundingDoublingHighMul (ties toward +inf) then
          RoundingDivideByPOT (ties away from zero). Transcribed from
          gemmlowp fixedpoint.h. Lets the team cross-check against a TFLite
          interpreter as an independent oracle.
      "single" -- TFLite's TFLITE_SINGLE_ROUNDING variant:
          (x*M0 + 2^(30+n)) >> (31+n), ties toward +inf. One 64-bit
          product, one adder, one arithmetic shift -- cheaper in RTL.
      The RTL must implement exactly the one the team chooses.
  A4. Accumulator INT32; bias INT32; acc+bias must fit INT32. Any overflow
      raises instead of wrapping.
  A5. Real multiplier scale_x*scale_w/scale_out < 1.0, so the epilogue only
      needs a right shift n = -shift in [0, 31] (Fig.1 has no left shift).
  A6. im2col K ordering is (r, s, c) -- channels contiguous, matching the
      NHWC activation layout. Only affects the per-tile trace and the RTL
      vectors, never the final output.
  A8. PE data gating (Bang IV "gating khi activation = 0") fires on the RAW
      activation code 0, because the PE multiplies raw codes (A2). With
      in_zp = -128 a ReLU zero is the code -128, NOT 0, so this gate rarely
      fires on the real model; mac_schedule() reports both counts
      (zero_gated vs zp_code) so the team can measure it. Gating never
      changes a value (0 * w = 0), only switching activity.
  A7. Padding is (top, bottom, left, right). TFLite "SAME" with stride 2 on
      an even input is ASYMMETRIC (e.g. 96x96, 3x3, s2 -> top/left 0,
      bottom/right 1; see same_padding()); PyTorch-style padding=1 is
      symmetric. The two give different outputs, so the address generator
      must implement whichever convention the trained model used.

RESOLVED against the actual target model (not guessed): mlcommons/tiny's
visual_wake_words/vww_model.py trains MobileNetV1 a=0.25 @96x96x3 in
tf.keras with every Conv2D/DepthwiseConv2D using padding='same' (confirms
A7 = TFLite SAME, use pad="same"), converts with tf.lite.TFLiteConverter to
full int8, and pools with AveragePooling2D(pool_size=x.shape[1:3]), which
lowers to AVERAGE_POOL_2D (not MEAN) -- see avg_pool2d_int8().

A3 = "double": the .tflite file does not fix a rounding mode; the rounding
is a property of the kernel that runs it. "double" is what the TFLite /
TFLite-Micro *reference* kernels (MultiplyByQuantizedMultiplier) do, i.e.
the reference behaviour of the spec. Optimized runtimes may differ: the
default tf.lite.Interpreter uses optimized kernels plus the XNNPACK
delegate, so a bit-exact cross-check must be run with
experimental_op_resolver_type=tf.lite.experimental.OpResolverType.BUILTIN_REF.

Verified on the real vww_96_int8.tflite (run_tflite_model.py): 31 ops =
CONV/DEPTHWISE (all SAME, ReLU, in_zp=-128, weights in [-127,127]) +
AVERAGE_POOL_2D 3x3 + RESHAPE + FULLY_CONNECTED + SOFTMAX; Kmax = 256; real
multipliers <= 0.091 (A5 holds); right shift n in 3..31 for live channels;
20 channels underflow to M0 = 0; some int32 biases are ~2^30. Every layer of
the golden model is within 1 LSB of an independent float model.
"""
from __future__ import annotations

import math
from dataclasses import dataclass, field
from typing import Dict, List, Optional, Tuple

import numpy as np

INT32_MIN, INT32_MAX = -(1 << 31), (1 << 31) - 1
INT8_MIN, INT8_MAX = -128, 127


# --------------------------------------------------------------------------
# Requantization
# --------------------------------------------------------------------------

def quantize_multiplier(real_multiplier: float) -> Tuple[int, int]:
    """real_multiplier -> (M0, shift), real_multiplier ~= M0 * 2^(shift-31).

    Same algorithm as TFLite QuantizeMultiplier (std::round = ties away from
    zero, M0 in [2^30, 2^31), shift < -31 underflows to (0, 0)).
    Hardware right-shift amount is n = -shift.
    """
    if real_multiplier < 0:
        raise ValueError("real_multiplier must be >= 0")
    if real_multiplier == 0.0:
        return 0, 0
    q, shift = math.frexp(real_multiplier)
    m0 = int(math.floor(q * (1 << 31) + 0.5))
    if m0 == (1 << 31):
        m0 //= 2
        shift += 1
    if shift < -31:
        return 0, 0
    return m0, shift


def _check_int32(a: np.ndarray, what: str) -> None:
    if a.size and (a.min() < INT32_MIN or a.max() > INT32_MAX):
        raise OverflowError(f"{what} leaves the INT32 range (assumption A4)")


def _srdhm(a: np.ndarray, m0: int) -> np.ndarray:
    """gemmlowp SaturatingRoundingDoublingHighMul(a, m0) for m0 >= 0."""
    prod = a.astype(np.int64) * np.int64(m0)
    q = prod + np.where(prod >= 0, np.int64(1 << 30), np.int64(1 - (1 << 30)))
    # C integer division truncates toward zero; >> alone would floor.
    return np.where(q >= 0, q >> np.int64(31), -((-q) >> np.int64(31)))


def _rdbpot(x: np.ndarray, exponent: int) -> np.ndarray:
    """gemmlowp RoundingDivideByPOT(x, exponent), 0 <= exponent <= 31."""
    mask = np.int64((1 << exponent) - 1)
    remainder = x & mask
    threshold = (mask >> np.int64(1)) + np.where(x < 0, np.int64(1), np.int64(0))
    return (x >> np.int64(exponent)) + np.where(remainder > threshold, np.int64(1), np.int64(0))


def multiply_by_quantized_multiplier(x: np.ndarray, m0: int, shift: int, rounding: str = "double") -> np.ndarray:
    """x (int32-valued ndarray) * M0 * 2^(shift-31), rounded per `rounding`."""
    if not (0 <= m0 <= INT32_MAX):
        raise ValueError("M0 must be in [0, 2^31)")
    if shift > 0:
        raise ValueError("shift > 0 (real multiplier >= 1.0) needs a left shift, which the Fig.1 epilogue does not have (A5)")
    if shift < -31:
        raise ValueError("shift < -31 not representable")
    x = np.asarray(x, dtype=np.int64)
    _check_int32(x, "requant input")
    if rounding == "double":
        return _rdbpot(_srdhm(x, m0), -shift)
    if rounding == "single":
        total = 31 - shift
        return (x * np.int64(m0) + np.int64(1 << (total - 1))) >> np.int64(total)
    raise ValueError(f"unknown rounding mode {rounding!r}")


def fold_input_zero_point(bias: np.ndarray, w: np.ndarray, in_zp: int) -> np.ndarray:
    """Compiler-side bias fusion (A2): bias - in_zp * sum(w) per output channel.
    w's first axis is the output channel (conv/depthwise/pointwise/FC layouts)."""
    bias = np.asarray(bias, dtype=np.int64)
    wsum = w.astype(np.int64).reshape(w.shape[0], -1).sum(axis=1)
    fused = bias - np.int64(in_zp) * wsum
    _check_int32(fused, "fused bias")
    return fused


def activation_range(act: str, scale_out: float, out_zp: int) -> Tuple[int, int]:
    """(act_min, act_max) for a fused activation, as TFLite
    CalculateActivationRangeQuantized computes it (float32 scale, std::round)."""
    if act == "none":
        return INT8_MIN, INT8_MAX
    lo = max(INT8_MIN, out_zp)
    if act == "relu":
        return lo, INT8_MAX
    if act == "relu6":
        six = float(np.float32(6.0) / np.float32(scale_out))
        return lo, min(INT8_MAX, out_zp + int(math.floor(six + 0.5)))
    raise ValueError(f"unknown activation {act!r}")


def requantize(acc_raw: np.ndarray, bias_fused: np.ndarray, m0: np.ndarray, shift: np.ndarray,
               out_zp: int, act_min: int = INT8_MIN, act_max: int = INT8_MAX,
               rounding: str = "double") -> np.ndarray:
    """Epilogue. acc_raw: (...,Cout) raw psum; bias_fused/m0/shift: (Cout,).
    act_min/act_max: see activation_range()."""
    cout = acc_raw.shape[-1]
    bias_fused = np.asarray(bias_fused, dtype=np.int64)
    if bias_fused.shape != (cout,) or np.shape(m0) != (cout,) or np.shape(shift) != (cout,):
        raise ValueError("bias/m0/shift must have shape (Cout,)")
    if not (INT8_MIN <= out_zp <= INT8_MAX):
        raise ValueError("out_zp must be an int8 value")
    if not (INT8_MIN <= act_min <= act_max <= INT8_MAX):
        raise ValueError("act_min/act_max must lie inside the INT8 range")
    _check_int32(bias_fused, "bias")
    acc = acc_raw.astype(np.int64) + bias_fused
    _check_int32(acc, "acc + bias")

    out = np.empty_like(acc)
    for co in range(cout):
        out[..., co] = multiply_by_quantized_multiplier(acc[..., co], int(m0[co]), int(shift[co]), rounding)
    out = np.clip(out + out_zp, act_min, act_max)
    return out.astype(np.int8)


# --------------------------------------------------------------------------
# MAC stage
# --------------------------------------------------------------------------

@dataclass
class ConvParams:
    stride: Tuple[int, int] = (1, 1)
    pad: Tuple[int, ...] = (0, 0)   # (py, px) symmetric or (top, bottom, left, right)
    groups: int = 1          # 1 = conv/pointwise/FC (mode A); Cin = depthwise (mode B)
    in_zp: int = 0
    acc_bits: int = 32


def same_padding(h: int, w: int, r: int, s: int, stride: Tuple[int, int]) -> Tuple[int, int, int, int]:
    """TensorFlow/TFLite 'SAME' padding (extra pixel goes bottom/right)."""
    def one(n, k, st):
        out = -(-n // st)
        total = max((out - 1) * st + k - n, 0)
        return total // 2, total - total // 2
    t, b = one(h, r, stride[0])
    l, rr = one(w, s, stride[1])
    return t, b, l, rr


def _norm_pad(pad) -> Tuple[int, int, int, int]:
    if len(pad) == 2:
        pad = (pad[0], pad[0], pad[1], pad[1])
    if len(pad) != 4 or min(pad) < 0:
        raise ValueError("pad must be (py, px) or (top, bottom, left, right), all >= 0")
    return tuple(int(v) for v in pad)


def _prepare(x: np.ndarray, w: np.ndarray, p: ConvParams):
    if x.dtype != np.int8 or w.dtype != np.int8:
        raise TypeError("x and w must be int8 arrays")
    h, wid, cin = x.shape
    cout, r, s, cin_g = w.shape
    if cin % p.groups or cout % p.groups or cin_g != cin // p.groups:
        raise ValueError("shape mismatch between x, w and groups")
    if not (INT8_MIN <= p.in_zp <= INT8_MAX):
        raise ValueError("in_zp must be an int8 value")
    sy, sx = p.stride
    if sy < 1 or sx < 1:
        raise ValueError("stride must be >= 1")
    pt, pb, pl, pr = _norm_pad(p.pad)
    ho = (h + pt + pb - r) // sy + 1
    wo = (wid + pl + pr - s) // sx + 1
    if ho <= 0 or wo <= 0:
        raise ValueError("kernel larger than padded input")
    xp = np.pad(x.astype(np.int64), ((pt, pb), (pl, pr), (0, 0)), constant_values=p.in_zp)
    return xp, ho, wo


def _acc_range(p: ConvParams) -> Tuple[int, int]:
    return -(1 << (p.acc_bits - 1)), (1 << (p.acc_bits - 1)) - 1


def conv2d_int8_fast(x: np.ndarray, w: np.ndarray, p: ConvParams) -> np.ndarray:
    """Raw psum (Ho,Wo,Cout) = sum(x*w), spatial padding = in_zp. No bias."""
    xp, ho, wo = _prepare(x, w, p)
    cout, r, s, cin_g = w.shape
    cout_g = cout // p.groups
    sy, sx = p.stride
    acc = np.zeros((ho, wo, cout), dtype=np.int64)
    for g in range(p.groups):
        xin = xp[..., g * cin_g:(g + 1) * cin_g]
        wg = w[g * cout_g:(g + 1) * cout_g].astype(np.int64)
        for rr in range(r):
            for ss in range(s):
                patch = xin[rr:rr + sy * ho:sy, ss:ss + sx * wo:sx, :]
                acc[..., g * cout_g:(g + 1) * cout_g] += np.tensordot(patch, wg[:, rr, ss, :], axes=([2], [1]))
    lo, hi = _acc_range(p)
    if acc.min() < lo or acc.max() > hi:
        raise OverflowError(f"raw accumulator overflows acc_bits={p.acc_bits} (A4)")
    return acc


def clog2(n: int) -> int:
    """ceil(log2(n)) for n >= 1, as SystemVerilog $clog2."""
    return (n - 1).bit_length() if n > 1 else 0


def _fits(a: np.ndarray, bits: int) -> bool:
    return a.min() >= -(1 << (bits - 1)) and a.max() <= (1 << (bits - 1)) - 1


@dataclass
class ArrayConfig:
    """Parameters of the Fig.1 MAC core. Must match mac_core.sv.

    kt_depth : K-slots in each PE's weight register file (KT_DEPTH); a layer
               needing more K-tiles than this cannot run. None = unlimited
               (pure functional use).
    zero_gate: PE data gating on raw activation code 0 (ZERO_GATE, A8).
    col_bits : width of the column adder tree; default 2*8 + clog2(rows),
               the smallest width that holds ROWS products of two INT8.
    psum_bits: width of the psum row ("16 x INT32" in Fig.1).
    """
    rows: int = 16
    cols: int = 16
    kt_depth: Optional[int] = 16
    zero_gate: bool = True
    col_bits: Optional[int] = None
    psum_bits: int = 32

    @property
    def col_w(self) -> int:
        return self.col_bits if self.col_bits is not None else 2 * 8 + clog2(self.rows)


@dataclass
class Beat:
    """One cycle of the MAC core: its input ports and its results."""
    col_tile: int
    oy: int
    ox: int
    k_tile: int
    k_first: bool
    k_last: bool
    row_en: np.ndarray    # (rows,) bool
    col_en: np.ndarray    # (cols,) bool
    act: np.ndarray       # port value: mode A act_row (rows,), mode B act_pe (rows, cols); int8
    col_sum: np.ndarray   # (cols,) column adder outputs
    psum: np.ndarray      # (cols,) psum row after this beat
    active: int           # PEs that multiplied (enabled and not zero-gated)
    active_nogate: int    # the same with ZERO_GATE = 0 (= enabled PEs)


@dataclass
class MacSchedule:
    mode: str             # "A" or "B"
    k_len: int
    n_col: int
    k_tiles: int
    c_tiles: int
    weights: np.ndarray   # (c_tiles, k_tiles, rows, cols) int8: PE weight RF per column tile
    acc: np.ndarray       # (Ho, Wo, Cout) raw psum at the last K-tile
    beats: List[Beat] = field(default_factory=list)
    stats: Dict[str, int] = field(default_factory=dict)


def mac_schedule(x: np.ndarray, w: np.ndarray, p: ConvParams, cfg: Optional[ArrayConfig] = None, *,
                 emit_beats: bool = True, garbage: Optional[np.random.Generator] = None) -> MacSchedule:
    """Beat-level model of the Fig.1 MAC core running one layer.

    Loop order is the RTL schedule: column tile -> output pixel -> K-tile.
    Per beat: row_en = rows holding real K elements, col_en = columns holding
    real output channels; a PE multiplies only if enabled and (zero_gate)
    its activation code is not 0. Column c sums its ROWS products; the psum
    row restarts at the first K-tile and adds every later one.

    garbage: if an RNG is given, disabled activation slots and padded weight
    slots are filled with random int8 instead of 0. The hardware must ignore
    them (row_en / col_en), so the result must not change -- the RTL vectors
    are generated this way to test the enables.

    stats: beats, pe_slots (= beats*rows*cols), useful_mac (enabled PE
    slots = the MACs of the layer), zero_gated (enabled slots whose raw code
    is 0), zp_code (enabled slots whose code equals in_zp, i.e. a real 0).
    """
    cfg = cfg or ArrayConfig()
    xp, ho, wo = _prepare(x, w, p)
    cout, r, s, cin_g = w.shape
    cin = xp.shape[2]
    sy, sx = p.stride
    rows, cols = cfg.rows, cfg.cols

    if p.groups == 1:
        mode, k_len, n_col = "A", r * s * cin, cout
        # rows = K (im2col order r,s,c), cols = output channels
        wmat = w.astype(np.int64).transpose(1, 2, 3, 0).reshape(k_len, cout)
    elif p.groups == cin and cout == cin:
        mode, k_len, n_col = "B", r * s, cin
        # rows = taps (r,s), cols = channels
        wmat = w[..., 0].astype(np.int64).transpose(1, 2, 0).reshape(k_len, cin)
    else:
        raise NotImplementedError("MAC core supports groups=1 (mode A) or depthwise with multiplier 1 (mode B)")

    k_tiles = -(-k_len // rows)
    c_tiles = -(-n_col // cols)
    if cfg.kt_depth is not None and k_tiles > cfg.kt_depth:
        raise ValueError(f"layer needs {k_tiles} K-tiles but each PE weight register file holds "
                         f"kt_depth={cfg.kt_depth} (K={k_len}, rows={rows})")

    def junk(shape):
        if garbage is None:
            return np.zeros(shape, dtype=np.int64)
        return garbage.integers(-128, 128, size=shape).astype(np.int64)

    wpad = junk((k_tiles * rows, c_tiles * cols))
    wpad[:k_len, :n_col] = wmat
    # wpad[kt*rows + rr, ct*cols + cc] -> weights[ct, kt, rr, cc]
    weights = wpad.reshape(k_tiles, rows, c_tiles, cols).transpose(2, 0, 1, 3)
    w64 = weights.astype(np.int64)

    col_w, psum_w = cfg.col_w, cfg.psum_bits
    acc = np.zeros((ho, wo, cout), dtype=np.int64)
    sched = MacSchedule(mode, k_len, n_col, k_tiles, c_tiles, weights.astype(np.int8), acc)
    st = dict(beats=0, pe_slots=0, useful_mac=0, zero_gated=0, zp_code=0)
    ridx, cidx = np.arange(rows), np.arange(cols)

    for ct in range(c_tiles):
        valid_c = min(cols, n_col - ct * cols)
        col_en = cidx < valid_c
        for oy in range(ho):
            for ox in range(wo):
                window = xp[oy * sy:oy * sy + r, ox * sx:ox * sx + s, :]      # (r, s, cin)
                if mode == "A":
                    src = junk(k_tiles * rows)
                    src[:k_len] = window.reshape(k_len)
                else:
                    src = junk((k_tiles * rows, cols))
                    src[:k_len, :valid_c] = window.reshape(k_len, cin)[:, ct * cols:ct * cols + valid_c]
                psum = None
                for kt in range(k_tiles):
                    row_en = ridx < min(rows, k_len - kt * rows)
                    act = src[kt * rows:(kt + 1) * rows]
                    act_eff = np.broadcast_to(act[:, None], (rows, cols)) if mode == "A" else act
                    en = row_en[:, None] & col_en[None, :]
                    zero = act_eff == 0
                    mul = en & ~zero if cfg.zero_gate else en
                    prod = np.where(mul, act_eff * w64[ct, kt], 0)
                    col_sum = prod.sum(axis=0)
                    if not _fits(col_sum, col_w):
                        raise OverflowError(f"column sum overflows col_bits={col_w} at oy={oy} ox={ox} "
                                            f"col_tile={ct} k_tile={kt}")
                    psum = col_sum.copy() if kt == 0 else psum + col_sum
                    if not _fits(psum, psum_w):
                        raise OverflowError(f"psum overflows acc_bits={psum_w} at oy={oy} ox={ox} "
                                            f"col_tile={ct} k_tile={kt} (A4)")
                    n_en = int(en.sum())
                    st["beats"] += 1
                    st["useful_mac"] += n_en
                    st["zero_gated"] += int((en & zero).sum())
                    st["zp_code"] += int((en & (act_eff == p.in_zp)).sum())
                    if emit_beats:
                        sched.beats.append(Beat(ct, oy, ox, kt, kt == 0, kt == k_tiles - 1, row_en.copy(),
                                                col_en.copy(), act.astype(np.int8), col_sum, psum.copy(),
                                                int(mul.sum()), n_en))
                acc[oy, ox, ct * cols:ct * cols + valid_c] = psum[:valid_c]
    st["pe_slots"] = st["beats"] * rows * cols
    sched.stats = st
    return sched


def conv2d_int8_tiled(x: np.ndarray, w: np.ndarray, p: ConvParams, rows: int = 16, cols: int = 16,
                      trace: Optional[List[dict]] = None) -> np.ndarray:
    """Raw psum computed beat by beat as the Fig.1 MAC core does (mac_schedule).

    If `trace` is a list, one dict per beat is appended: {mode, oy, ox,
    col_tile, k_tile, col_sum, psum}, psum being the full COLS-wide psum row
    (disabled columns included, they stay 0) after that K-tile. Match entries
    to the RTL by key (oy, ox, col_tile, k_tile).
    """
    sched = mac_schedule(x, w, p, ArrayConfig(rows=rows, cols=cols, kt_depth=None, psum_bits=p.acc_bits),
                         emit_beats=trace is not None)
    if trace is not None:
        trace.extend(dict(mode=sched.mode, oy=b.oy, ox=b.ox, col_tile=b.col_tile, k_tile=b.k_tile,
                          col_sum=b.col_sum, psum=b.psum) for b in sched.beats)
    return sched.acc


# --------------------------------------------------------------------------
# Layer-kind wrappers
# --------------------------------------------------------------------------

def _mac(x, w, p, fast, rows, cols, trace):
    if fast:
        return conv2d_int8_fast(x, w, p)
    return conv2d_int8_tiled(x, w, p, rows=rows, cols=cols, trace=trace)


def conv2d(x, w, *, stride=(1, 1), pad=(0, 0), in_zp=0, acc_bits=32, fast=True, rows=16, cols=16, trace=None):
    """x (H,W,Cin) int8, w (Cout,R,S,Cin) int8."""
    return _mac(x, w, ConvParams(stride, pad, 1, in_zp, acc_bits), fast, rows, cols, trace)


def depthwise_conv2d(x, w, *, stride=(1, 1), pad=(0, 0), in_zp=0, acc_bits=32, fast=True, rows=16, cols=16, trace=None):
    """x (H,W,C) int8, w (C,R,S,1) int8 (channel multiplier 1)."""
    return _mac(x, w, ConvParams(stride, pad, x.shape[-1], in_zp, acc_bits), fast, rows, cols, trace)


def pointwise_conv2d(x, w, *, in_zp=0, acc_bits=32, fast=True, rows=16, cols=16, trace=None):
    """x (H,W,Cin) int8, w (Cout,1,1,Cin) int8."""
    return conv2d(x, w, in_zp=in_zp, acc_bits=acc_bits, fast=fast, rows=rows, cols=cols, trace=trace)


def fully_connected(x, w, *, in_zp=0, acc_bits=32, fast=True, rows=16, cols=16, trace=None):
    """x (Cin,) int8, w (Cout,Cin) int8 -> raw psum (Cout,)."""
    acc = conv2d(x.reshape(1, 1, -1), w.reshape(w.shape[0], 1, 1, w.shape[1]),
                 in_zp=in_zp, acc_bits=acc_bits, fast=fast, rows=rows, cols=cols, trace=trace)
    return acc.reshape(-1)


def avg_pool2d_int8(x: np.ndarray, *, pool: Optional[Tuple[int, int]] = None,
                    stride: Optional[Tuple[int, int]] = None,
                    act_min: int = INT8_MIN, act_max: int = INT8_MAX) -> np.ndarray:
    """TFLite reference int8 AveragePool
    (kernels/internal/reference/integer_ops/pooling.h), transcribed exactly.
    Input and output share the SAME quantization params (no M0/shift):
        acc = sum(window)
        acc = acc > 0 ? (acc + count/2) / count : (acc - count/2) / count
        out = clamp(acc, act_min, act_max)
    with C++ truncating division, i.e. round half away from zero. (The uint8
    version in reference/pooling.h only adds count/2 -- NOT the same for
    negative sums, which are the common case when zero_point = -128.)

    Default pool = stride = full (H,W): the AveragePooling2D(pool_size=
    x.shape[1:3]) idiom mlcommons/tiny's VWW model uses for global pooling
    (lowers to AVERAGE_POOL_2D, not the MEAN op GlobalAveragePooling2D
    would produce -- the two are not guaranteed bit-exact).
    """
    h, w_, c = x.shape
    ph, pw = pool if pool is not None else (h, w_)
    sh, sw = stride if stride is not None else (ph, pw)
    if ph <= 0 or pw <= 0 or sh <= 0 or sw <= 0:
        raise ValueError("pool and stride must be positive")
    ho = (h - ph) // sh + 1
    wo = (w_ - pw) // sw + 1
    if ho <= 0 or wo <= 0:
        raise ValueError("pool window larger than input")
    if not (INT8_MIN <= act_min <= act_max <= INT8_MAX):
        raise ValueError("act_min/act_max must lie inside the INT8 range")

    xi = x.astype(np.int64)
    count = ph * pw
    nudge = count // 2
    out = np.empty((ho, wo, c), dtype=np.int64)
    for oy in range(ho):
        for ox in range(wo):
            acc = xi[oy * sh:oy * sh + ph, ox * sw:ox * sw + pw, :].sum(axis=(0, 1))
            q = np.where(acc > 0, acc + nudge, acc - nudge)
            out[oy, ox, :] = np.where(q >= 0, q // count, -((-q) // count))
    return np.clip(out, act_min, act_max).astype(np.int8)


def layer_requant_params(scale_x: float, scale_w, scale_out: float, cout: int):
    """Per-channel (M0, shift) for real multiplier scale_x*scale_w/scale_out."""
    sw = np.broadcast_to(np.asarray(scale_w, dtype=np.float64), (cout,))
    m0 = np.empty(cout, dtype=np.int64)
    shift = np.empty(cout, dtype=np.int64)
    for co in range(cout):
        m0[co], shift[co] = quantize_multiplier(float(scale_x * sw[co] / scale_out))
    return m0, shift


def run_layer(x, w, bias, scale_x, scale_w, scale_out, *, in_zp=0, out_zp=0, kind="conv",
              stride=(1, 1), pad=(0, 0), act="none", rounding="double",
              fast=True, rows=16, cols=16, trace=None):
    """One full layer: MAC + epilogue, int8 in -> int8 out.

    bias: int32 per output channel, quantized with scale scale_x*scale_w,
    NOT yet fused with in_zp (fusion is done here, as the compiler would).
    scale_w: float (per-tensor) or (Cout,) array (per-channel).
    pad: (py, px), (top, bottom, left, right), or "same" (TFLite SAME, A7).
    act: "none" | "relu" | "relu6".
    """
    if isinstance(pad, str):
        if pad != "same":
            raise ValueError("pad string must be 'same'")
        pad = same_padding(x.shape[0], x.shape[1], w.shape[1], w.shape[2], stride) if kind in ("conv", "depthwise") else (0, 0)
    kw = dict(in_zp=in_zp, fast=fast, rows=rows, cols=cols, trace=trace)
    if kind == "conv":
        acc = conv2d(x, w, stride=stride, pad=pad, **kw)
    elif kind == "depthwise":
        acc = depthwise_conv2d(x, w, stride=stride, pad=pad, **kw)
    elif kind == "pointwise":
        acc = pointwise_conv2d(x, w, **kw)
    elif kind == "fc":
        acc = fully_connected(x, w, **kw).reshape(1, 1, -1)
    else:
        raise ValueError(kind)

    cout = acc.shape[-1]
    m0, shift = layer_requant_params(scale_x, scale_w, scale_out, cout)
    bias_fused = fold_input_zero_point(np.broadcast_to(np.asarray(bias, dtype=np.int64), (cout,)), w, in_zp)
    act_min, act_max = activation_range(act, scale_out, out_zp)
    out = requantize(acc, bias_fused, m0, shift, out_zp, act_min=act_min, act_max=act_max, rounding=rounding)
    return out.reshape(-1) if kind == "fc" else out
