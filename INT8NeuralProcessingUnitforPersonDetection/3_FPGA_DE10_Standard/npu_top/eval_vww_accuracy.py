# -*- coding: utf-8 -*-
"""
Do do chinh xac nhan dien nguoi tren 1000 anh kiem thu chuan VWW (MLPerf Tiny vww01:
500 co nguoi, 500 khong co nguoi; anh goc COCO val2017 trong DA2/datasets/vww_test).

Mo hinh: vww_96_int8.tflite chay bang TFLite kernel THAM CHIEU (BUILTIN_REF) -- cho ket
qua giong NPU tung bit (da kiem bang tb_npu_top), nen do chinh xac do o day CHINH LA do
chinh xac cua NPU voi cung buoc chuan bi anh.

So sanh cac cach chuan bi anh (diem chua chac o muc 5.5 file Hoi dap 2):
  thu_nguyen  : thu NGUYEN anh ve 96x96 (cach gen_npu_images.py dang dung)
  cat_vuong   : cat hinh vuong o giua anh roi thu ve 96x96
Moi cach thu 2 bo loc: BILINEAR va NEAREST.

Chay (trong npu_top/):  python eval_vww_accuracy.py
Ghi ket qua tung anh vao DA2/datasets/vww_test/ket_qua.csv
"""
import csv
import os
import sys
import time

import numpy as np
from PIL import Image, ImageOps

HERE = os.path.dirname(os.path.abspath(__file__))
DATA = os.path.normpath(os.path.join(HERE, "..", "datasets", "vww_test"))
MODEL = os.path.normpath(os.path.join(HERE, "..", "model", "vww_96_int8.tflite"))


def prep(path, mode, flt):
    img = ImageOps.exif_transpose(Image.open(path)).convert("RGB")
    if mode == "cat_vuong":
        w, h = img.size
        s = min(w, h)
        img = img.crop(((w - s) // 2, (h - s) // 2, (w - s) // 2 + s, (h - s) // 2 + s))
    img = img.resize((96, 96), flt)
    return (np.asarray(img, dtype=np.int16) - 128).astype(np.int8)     # ma INT8 = diem anh - 128


def main():
    from ai_edge_litert import interpreter as tfl
    it = tfl.Interpreter(model_path=MODEL, experimental_op_resolver_type=tfl.OpResolverType.BUILTIN_REF)
    it.allocate_tensors()
    ii, oo = it.get_input_details()[0]["index"], it.get_output_details()[0]["index"]
    rows = list(csv.reader(open(os.path.join(DATA, "labels.csv"))))[1:]
    methods = [("thu_nguyen", Image.BILINEAR, "thu nguyen + BILINEAR (dang dung)"),
               ("thu_nguyen", Image.NEAREST, "thu nguyen + NEAREST"),
               ("cat_vuong", Image.BILINEAR, "cat vuong + BILINEAR"),
               ("cat_vuong", Image.NEAREST, "cat vuong + NEAREST")]
    stat = {m[2]: [[0, 0], [0, 0]] for m in methods}           # [nhan][du doan]
    out = []
    t0 = time.time()
    for n, (f, lab) in enumerate(rows, 1):
        lab = int(lab)
        rec = [f, lab]
        for mode, flt, name in methods:
            it.set_tensor(ii, prep(os.path.join(DATA, f), mode, flt)[None])
            it.invoke()
            q = it.get_tensor(oo)[0].astype(int)
            pred = int(q[1] > q[0])
            stat[name][lab][pred] += 1
            rec += [pred]
        out.append(rec)
        if n % 200 == 0:
            print(f"  {n}/{len(rows)} anh ({time.time() - t0:.0f} s)", flush=True)
    with open(os.path.join(DATA, "ket_qua.csv"), "w") as fo:
        fo.write("anh,nhan," + ",".join(m[2] for m in methods) + "\n")
        for r in out:
            fo.write(",".join(map(str, r)) + "\n")
    print(f"\n{len(rows)} anh ({sum(int(r[1]) for r in rows)} co nguoi)")
    print(f"{'cach chuan bi anh':36s} {'dung':>6s}  {'co nguoi: dung':>15s}  {'khong nguoi: dung':>18s}")
    for _, _, name in methods:
        m = stat[name]
        acc = (m[0][0] + m[1][1]) / len(rows)
        print(f"{name:36s} {100 * acc:5.1f}%  {m[1][1]:5d}/{m[1][0] + m[1][1]:<9d}  {m[0][0]:5d}/{m[0][0] + m[0][1]}")


if __name__ == "__main__":
    main()
