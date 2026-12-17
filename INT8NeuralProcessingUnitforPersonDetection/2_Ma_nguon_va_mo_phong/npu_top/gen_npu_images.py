# -*- coding: utf-8 -*-
"""
Sinh anh bo nho cho toan mang VWW chay tren npu_top (A + B) va ket qua mong doi.

Tu vww_96_int8.tflite:
  - bang descriptor (29 lop: conv1, 13 cap dw/pw, avgpool (kind = 3), FC)
  - Weight SRAM: lop -> tile cot -> K-slot -> hang PE, moi tu 16 byte (hang/cot thieu = 0)
  - Param SRAM : moi kenh {n, M0, bias da gop zero-point}, 16 muc moi tile cot
  - anh vao 96x96x3 (INT8) dat o dia chi 0 cua Activation SRAM
  - cap phat vung ngo vao / ngo ra cua tung lop trong 64 KiB (ping-pong 2 dau SRAM)
Ket qua mong doi cua TUNG LOP lay tu TFLite that (LiteRT, kernel tham chieu BUILTIN_REF),
khong phai tu golden model; golden duoc dung de tinh trong so da xep va tham so requant.

Tep ra npu_images.txt (hex):
  H <vung> <tu32> <gia tri32>      ghi host: vung 0 = Act, 1 = Weight, 2 = Param, 3 = Desc
  N <so lop>
  L <chi so> <ten> <out_base> <so byte>      roi cac dong Y <32 byte> ket qua mong doi
  F <logit0> <logit1>                         2 logit INT8 cua FC (TFLite)
  END
Chay (trong npu_top/):
  python gen_npu_images.py --image anh.jpg     anh that (.jpg/.png/...) hoac mang INT8 (.npy, 96x96x3)
  python gen_npu_images.py [--seed 0]          anh ngau nhien (chi de kiem phan cung)
Tien xu ly anh that GIONG luc huan luyen VWW (train_vww.py, convert_vww.py):
  xoay theo EXIF -> RGB -> thu NGUYEN anh ve 96x96 -> ma INT8 = diem anh - 128
  (ngo vao mo hinh: scale = 1/255, zero-point = -128)
"""
import argparse
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
GM = os.path.normpath(os.path.join(HERE, "..", "golden_model"))
sys.path.insert(0, GM)
sys.path.insert(0, os.path.normpath(os.path.join(HERE, "..", "npu_ctrl_ref")))
import golden_model as gm            # noqa: E402
import run_tflite_model as rtm       # noqa: E402
from export_ctrl_vectors import pack_desc   # noqa: E402  (cung bo cuc desc_t)

MODEL = os.path.normpath(os.path.join(HERE, "..", "model", "vww_96_int8.tflite"))
OUT = os.path.join(HERE, "npu_images.txt")
ACT_BYTES = 65536


def u32(b4):
    b = [int(x) & 0xFF for x in b4]
    return b[0] | (b[1] << 8) | (b[2] << 16) | (b[3] << 24)


def load_input(path):
    """Anh that -> mang INT8 (96, 96, 3) dung nhu luc huan luyen; .npy thi dung nguyen."""
    if path.lower().endswith(".npy"):
        x = np.load(path)
        if x.shape != (96, 96, 3) or x.dtype != np.int8:
            raise SystemExit(f"{path}: can mang int8 kich thuoc (96, 96, 3), dang co {x.dtype} {x.shape}")
        return x
    from PIL import Image, ImageOps
    img = ImageOps.exif_transpose(Image.open(path))          # anh dien thoai: xoay dung chieu
    img = img.convert("RGB").resize((96, 96), Image.BILINEAR)  # RGB, thu ca anh ve 96x96
    x = np.asarray(img, dtype=np.int16) - 128                  # 0..255 -> -128..127 (KHONG ep thang uint8)
    return x.astype(np.int8)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--seed", type=int, default=0, help="anh ngau nhien (khi khong co --image)")
    ap.add_argument("--image", help="anh that (.jpg/.png/...) hoac mang INT8 .npy (96, 96, 3)")
    args = ap.parse_args()

    from ai_edge_litert import interpreter as tfl
    layers = rtm.load_layers(MODEL)
    it = tfl.Interpreter(model_path=MODEL, experimental_op_resolver_type=tfl.OpResolverType.BUILTIN_REF,
                         experimental_preserve_all_tensors=True)
    it.allocate_tensors()
    x0 = load_input(args.image) if args.image else         np.random.default_rng(args.seed).integers(-128, 128, size=(96, 96, 3)).astype(np.int8)
    src = os.path.basename(args.image) if args.image else f"anh ngau nhien (seed {args.seed})"
    it.set_tensor(it.get_input_details()[0]["index"], x0[None])
    it.invoke()
    ops = it._get_ops_details()

    host = []                      # (vung, tu32, gia tri)
    descs, expect = [], []
    wwords, pent = [], []          # anh Weight SRAM (list 16 byte), Param SRAM (list (bias, m0, n))
    in_base, x = 0, x0
    n_dw = n_conv = 0

    for k, L in enumerate(layers):
        if L["kind"] == "softmax":
            break
        y = it.get_tensor(ops[k]["outputs"][0])
        if L["kind"] == "reshape":
            continue
        y3 = y.reshape(1, 1, -1) if y.ndim == 2 else y[0]
        size_out = y3.size
        size_in = x.size
        # cap phat: ngo vao o dau nay thi ngo ra o dau kia cua SRAM
        out_base = (ACT_BYTES - ((size_out + 15) // 16) * 16) if in_base == 0 else 0
        assert (in_base == 0 and size_in <= out_base) or (out_base == 0 and size_out <= in_base), L["kind"]
        xin = x.reshape(1, 1, -1) if L["kind"] == "fc" else (x if x.ndim == 3 else x.reshape(1, 1, -1))

        if L["kind"] == "avgpool":
            ph, pw = L["pool"]
            amin, amax = gm.activation_range(L["act"], L["out_scale"], L["out_zp"])
            d = dict(kind=3, r=ph, s=pw, stride=L["stride"][0], h_in=xin.shape[0], w_in=xin.shape[1],
                     c_in=xin.shape[2], c_out=xin.shape[2], in_zp=L["in_zp"], out_zp=L["out_zp"],
                     act_min=amin, act_max=amax, act_in_base=in_base, act_out_base=out_base)
            name = "avgpool"
        else:
            cout = L["w"].shape[0]
            m0, shift = gm.layer_requant_params(L["in_scale"], L["w_scale"], L["out_scale"], cout)
            amin, amax = gm.activation_range(L["act"], L["out_scale"], L["out_zp"])
            if L["kind"] == "fc":
                w = L["w"].reshape(cout, 1, 1, -1)
                p = gm.ConvParams((1, 1), (0, 0), 1, L["in_zp"])
                kind, r, st, pad = 2, 1, 1, (0, 0, 0, 0)
                name = "fc"
            else:
                w = L["w"]
                r = w.shape[1]
                st = L["stride"][0]
                pad = gm.same_padding(xin.shape[0], xin.shape[1], r, r, L["stride"]) if L["padding"] == 0 \
                    else (0, 0, 0, 0)
                if L["kind"] == "depthwise":
                    kind = 1; n_dw += 1; name = f"dw{n_dw}"
                    p = gm.ConvParams((st, st), pad, xin.shape[2], L["in_zp"])
                else:
                    kind = 0 if r == 3 else 2
                    name = "conv1" if n_conv == 0 else f"pw{n_conv}"
                    n_conv += 1
                    p = gm.ConvParams((st, st), pad, 1, L["in_zp"])
            sched = gm.mac_schedule(np.zeros(xin.shape, np.int8), w, p, emit_beats=False)
            bias = gm.fold_input_zero_point(L["bias"], w, L["in_zp"])
            # kiem: golden (mac_schedule tren anh that + requantize) phai khop tensor TFLite
            acc = gm.mac_schedule(xin.astype(np.int8), w, p, emit_beats=False).acc
            yg = gm.requantize(acc, bias, m0, shift, L["out_zp"], amin, amax)
            assert np.array_equal(yg, y3), f"golden lech TFLite o {name}"
            w_base, p_base = len(wwords), len(pent)
            for ct in range(sched.c_tiles):
                for kt in range(sched.k_tiles):
                    for rr in range(16):
                        wwords.append(sched.weights[ct, kt, rr].astype(np.int64))
                for lane in range(16):
                    c = ct * 16 + lane
                    pent.append((int(bias[c]), int(m0[c]), int(-shift[c])) if c < cout else (0, 0, 0))
            d = dict(kind=kind, r=r, s=r, stride=st, pad_t=pad[0], pad_b=pad[1], pad_l=pad[2], pad_r=pad[3],
                     h_in=xin.shape[0], w_in=xin.shape[1], c_in=xin.shape[2], c_out=cout, in_zp=L["in_zp"],
                     out_zp=L["out_zp"], act_min=amin, act_max=amax, act_in_base=in_base,
                     act_out_base=out_base, w_base=w_base, p_base=p_base)
        descs.append(pack_desc(**d))
        expect.append((name, out_base, y3.astype(np.int64).reshape(-1)))
        in_base, x = out_base, y3

    assert len(wwords) <= 16384 and len(pent) <= 4096 and len(descs) <= 31
    # ---- lenh ghi host ----
    xb = x0.astype(np.int64).reshape(-1)
    for i in range(0, len(xb), 4):
        host.append((0, i // 4, u32(xb[i:i + 4])))
    for wi, wv in enumerate(wwords):
        for j in range(4):
            host.append((1, wi * 4 + j, u32(wv[4 * j:4 * j + 4])))
    for pi, (b, m, n) in enumerate(pent):
        host += [(2, pi * 4, b & 0xFFFFFFFF), (2, pi * 4 + 1, m), (2, pi * 4 + 2, n)]
    for di, dv in enumerate(descs):
        for j in range(5):
            host.append((3, di * 8 + j, (dv >> (32 * j)) & 0xFFFFFFFF))

    tmp = OUT + ".tmp"
    with open(tmp, "w") as f:
        for s, a, v in host:
            f.write(f"H {s} {a:x} {v:08x}\n")
        f.write(f"N {len(descs)}\n")
        for i, (name, ob, yb) in enumerate(expect):
            f.write(f"L {i} {name} {ob:x} {len(yb)}\n")
            for j in range(0, len(yb), 32):
                f.write("Y " + " ".join(format(int(v) & 0xFF, "02x") for v in yb[j:j + 32]) + "\n")
        logits = expect[-1][2]
        f.write(f"F {int(logits[0])} {int(logits[1])}\n")
        f.write("END\n")
    os.replace(tmp, OUT)
    print(f"{len(descs)} lop, {len(wwords)} tu Weight SRAM ({len(wwords) * 16} byte), {len(pent)} muc Param, "
          f"{len(host)} lenh ghi host")
    for i, (name, ob, yb) in enumerate(expect):
        print(f"  {i:2d} {name:8s} out_base={ob:5d}  {len(yb):6d} byte")
    print(f"anh vao: {src}")
    print(f"logit FC (TFLite) = {list(map(int, expect[-1][2]))}  ->  "
          f"{'CO NGUOI' if expect[-1][2][1] > expect[-1][2][0] else 'KHONG CO NGUOI'}")
    print(f"Da ghi {OUT} ({os.path.getsize(OUT) / 1e6:.1f} MB)")


if __name__ == "__main__":
    main()
