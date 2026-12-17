# -*- coding: utf-8 -*-
"""
Run a real int8 .tflite model (e.g. mlcommons/tiny vww_96_int8.tflite) through
golden_model.py layer by layer, and check every layer against an independent
float simulation of the same quantized layer (dequantize -> float conv in the
TFLite-native weight layout -> requantize). Differences must be <= 1 LSB.

Also prints the requant parameters the hardware must support (shift range,
dead channels, zero-points, bias magnitude).

Usage:  pip install numpy tflite
        python run_tflite_model.py path/to/vww_96_int8.tflite
Softmax (last op) is not modelled: the network output reported here is the
int8 FULLY_CONNECTED logits and their argmax.
"""
import math
import sys

import numpy as np
import tflite

import golden_model as gm

ACT = {0: "none", 1: "relu", 3: "relu6"}


def _opts(op, cls):
    t = op.BuiltinOptions()
    o = cls()
    o.Init(t.Bytes, t.Pos)
    return o


def load_layers(path):
    """Return the list of ops as dicts with int8/int32 numpy tensors in the
    golden-model weight layout."""
    buf = open(path, "rb").read()
    model = tflite.Model.GetRootAsModel(buf, 0)
    sg = model.Subgraphs(0)
    names = {v: k for k, v in vars(tflite.BuiltinOperator).items() if not k.startswith("_")}

    def tensor(i):
        t = sg.Tensors(i)
        q = t.Quantization()
        data = model.Buffers(t.Buffer()).DataAsNumpy()
        return dict(shape=[int(v) for v in t.ShapeAsNumpy()],
                    scale=q.ScaleAsNumpy().astype(np.float64) if q is not None and q.ScaleLength() else None,
                    zp=int(q.ZeroPointAsNumpy()[0]) if q is not None and q.ZeroPointLength() else None,
                    data=None if isinstance(data, int) else data)

    layers = []
    for k in range(sg.OperatorsLength()):
        op = sg.Operators(k)
        oc = model.OperatorCodes(op.OpcodeIndex())
        name = names[max(oc.BuiltinCode(), oc.DeprecatedBuiltinCode())]
        ins = [tensor(op.Inputs(i)) for i in range(op.InputsLength())]
        out = tensor(op.Outputs(0))
        L = dict(op=name, in_scale=float(ins[0]["scale"][0]), in_zp=ins[0]["zp"],
                 out_scale=float(out["scale"][0]), out_zp=out["zp"], out_shape=out["shape"])
        if name in ("CONV_2D", "DEPTHWISE_CONV_2D", "FULLY_CONNECTED"):
            w = ins[1]
            wq = w["data"].view(np.int8).reshape(w["shape"])
            L.update(w_tfl=wq, w_scale=w["scale"], bias=ins[2]["data"].view(np.int32).astype(np.int64))
            if name == "CONV_2D":
                o = _opts(op, tflite.Conv2DOptions)
                L.update(kind="conv", w=wq, stride=(o.StrideH(), o.StrideW()), padding=o.Padding(),
                         act=ACT[o.FusedActivationFunction()])
            elif name == "DEPTHWISE_CONV_2D":
                o = _opts(op, tflite.DepthwiseConv2DOptions)
                if o.DepthMultiplier() != 1:
                    raise NotImplementedError("depth multiplier != 1")
                # TFLite depthwise layout [1,R,S,C] -> golden layout (C,R,S,1)
                L.update(kind="depthwise", w=np.ascontiguousarray(wq[0].transpose(2, 0, 1)[..., None]),
                         stride=(o.StrideH(), o.StrideW()), padding=o.Padding(),
                         act=ACT[o.FusedActivationFunction()])
            else:
                o = _opts(op, tflite.FullyConnectedOptions)
                L.update(kind="fc", w=wq, act=ACT[o.FusedActivationFunction()])
        elif name == "AVERAGE_POOL_2D":
            o = _opts(op, tflite.Pool2DOptions)
            if o.Padding() != 1:
                raise NotImplementedError("only VALID average pooling is modelled")
            L.update(kind="avgpool", pool=(o.FilterHeight(), o.FilterWidth()),
                     stride=(o.StrideH(), o.StrideW()), act=ACT[o.FusedActivationFunction()])
        elif name == "RESHAPE":
            L.update(kind="reshape")
        elif name == "SOFTMAX":
            L.update(kind="softmax")
        else:
            raise NotImplementedError(name)
        layers.append(L)
    return layers


def run_golden(L, x):
    if L["kind"] in ("conv", "depthwise", "fc"):
        pad = "same" if L.get("padding", 0) == 0 else (0, 0)
        return gm.run_layer(x, L["w"], L["bias"], L["in_scale"], L["w_scale"], L["out_scale"],
                            in_zp=L["in_zp"], out_zp=L["out_zp"], kind=L["kind"],
                            stride=L.get("stride", (1, 1)), pad=pad, act=L["act"], rounding="double")
    if L["kind"] == "avgpool":
        lo, hi = gm.activation_range(L["act"], L["out_scale"], L["out_zp"])
        return gm.avg_pool2d_int8(x, pool=L["pool"], stride=L["stride"], act_min=lo, act_max=hi)
    if L["kind"] == "reshape":
        return x.reshape(L["out_shape"][1:])
    raise NotImplementedError(L["kind"])


def float_reference(L, x):
    """Independent float model of one quantized layer, TFLite-native layouts,
    TF 'SAME' padding computed here from the TF formula (real value 0)."""
    xf = (x.astype(np.float64) - L["in_zp"]) * L["in_scale"]
    if L["kind"] == "avgpool":
        ph, pw = L["pool"]
        yf = xf[:ph, :pw].mean(axis=(0, 1))[None, None, :]
        return np.clip(np.round(yf / L["out_scale"]) + L["out_zp"], -128, 127)
    w = L["w_tfl"].astype(np.float64)
    sw = L["w_scale"]
    if L["kind"] == "fc":
        cout = w.shape[0]
        swc = np.broadcast_to(sw, (cout,))
        yf = (w * swc[:, None]) @ xf.reshape(-1) + L["bias"] * L["in_scale"] * swc
    else:
        sy, sx = L["stride"]
        h, wid, _ = xf.shape
        if L["kind"] == "conv":
            cout, r, s, _ = w.shape
        else:
            _, r, s, cout = w.shape
        ho, wo = -(-h // sy), -(-wid // sx)
        th = max((ho - 1) * sy + r - h, 0)
        tw = max((wo - 1) * sx + s - wid, 0)
        xp = np.pad(xf, ((th // 2, th - th // 2), (tw // 2, tw - tw // 2), (0, 0)))
        swc = np.broadcast_to(sw, (cout,))
        yf = np.zeros((ho, wo, cout))
        for rr in range(r):
            for ss in range(s):
                patch = xp[rr:rr + sy * ho:sy, ss:ss + sx * wo:sx, :]
                if L["kind"] == "conv":
                    yf += patch @ (w[:, rr, ss, :] * swc[:, None]).T
                else:
                    yf += patch * (w[0, rr, ss, :] * swc)
        yf += L["bias"] * L["in_scale"] * swc
    if L["act"] == "relu":
        yf = np.maximum(yf, 0.0)
    q = np.round(yf / L["out_scale"]) + L["out_zp"]
    return np.clip(q, -128, 127)


def main(path, seed=0):
    layers = load_layers(path)
    rng = np.random.default_rng(seed)
    first = layers[0]
    x = rng.integers(-128, 128, size=(96, 96, 3)).astype(np.int8)
    print(f"input 96x96x3 random int8 (zp={first['in_zp']})\n")
    print(f"{'#':>2} {'op':18s} {'out shape':>14s} {'max|diff|':>9s} {'#diff':>7s}")
    worst = 0
    shifts, dead = [], 0
    for k, L in enumerate(layers):
        if L["kind"] == "softmax":
            print(f"{k:2d} {'SOFTMAX':18s} (not modelled: output = FC logits)")
            break
        y = run_golden(L, x)
        if L["kind"] != "reshape":
            ref = float_reference(L, x).reshape(y.shape)
            diff = np.abs(y.astype(np.int64) - ref.astype(np.int64))
            worst = max(worst, int(diff.max()))
            print(f"{k:2d} {L['op']:18s} {str(list(y.shape)):>14s} {int(diff.max()):9d} {int((diff > 0).sum()):7d}")
        if L["kind"] in ("conv", "depthwise", "fc"):
            cout = L["w"].shape[0]
            m0, sh = gm.layer_requant_params(L["in_scale"], L["w_scale"], L["out_scale"], cout)
            dead += int((m0 == 0).sum())
            shifts += [-int(v) for v, m in zip(sh, m0) if m != 0]
        x = y
    print(f"\nFC int8 logits = {x.tolist()}  -> argmax = {int(np.argmax(x))}")
    print(f"worst per-layer |golden - float model| = {worst} LSB (expected <= 1)")
    print(f"requant right-shift n over live channels: {min(shifts)}..{max(shifts)}; "
          f"dead channels (multiplier underflow, M0=0): {dead}")
    return worst


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    sys.exit(0 if main(sys.argv[1]) <= 1 else 1)
