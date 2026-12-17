# -*- coding: utf-8 -*-
"""
Phan tich mot (hoac nhieu) anh theo dung luong cua do an:
    anh goc -> anh 96x96 RGB -> mang INT8 (diem anh - 128) -> ket qua mo hinh
In ra va ve hinh cho tung anh:
  - anh goc, anh 96x96 ma NPU "thay", 3 kenh R/G/B cua mang INT8
  - trich mot vung 4x4 diem anh cua mang INT8 (gia tri that)
  - mo hinh VWW SO THUC goc (vww_96_float.tflite, nhan anh/255 dung nhu luc huan luyen)
  - mo hinh INT8 (vww_96_int8.tflite, TFLite kernel tham chieu = giong NPU tung bit):
    2 logit INT8 cua lop FC va xac suat sau softmax
Ket qua luu: results/anh/<ten>.png va results/anh/tong_hop.csv

Chay (trong npu_top/):  python phan_tich_anh.py ../images/*.jpg
"""
import csv
import glob
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from gen_npu_images import load_input          # noqa: E402  (cung buoc tien xu ly voi NPU)

MODEL_I8 = os.path.normpath(os.path.join(HERE, "..", "model", "vww_96_int8.tflite"))
MODEL_F = os.path.normpath(os.path.join(HERE, "..", "model", "vww_96_float.tflite"))
OUT = os.path.normpath(os.path.join(HERE, "..", "results", "anh"))


def main(paths):
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    from PIL import Image
    from ai_edge_litert import interpreter as tfl
    plt.rcParams["font.family"] = "Calibri"
    plt.rcParams["axes.unicode_minus"] = False
    os.makedirs(OUT, exist_ok=True)
    i8 = tfl.Interpreter(model_path=MODEL_I8, experimental_op_resolver_type=tfl.OpResolverType.BUILTIN_REF,
                         experimental_preserve_all_tensors=True)
    i8.allocate_tensors()
    f32 = tfl.Interpreter(model_path=MODEL_F)
    f32.allocate_tensors()
    ops = i8._get_ops_details()
    fc = [o for o in ops if o["op_name"] == "FULLY_CONNECTED"][0]["outputs"][0]
    so = i8.get_output_details()[0]
    rows = []
    for p in paths:
        x = load_input(p)                                           # (96, 96, 3) int8
        i8.set_tensor(i8.get_input_details()[0]["index"], x[None]); i8.invoke()
        logit = i8.get_tensor(fc).reshape(-1).astype(int)
        q = i8.get_tensor(so["index"])[0].astype(int); s, z = so["quantization"]
        p8 = [s * (v - z) for v in q]
        f32.set_tensor(f32.get_input_details()[0]["index"],
                       ((x.astype(np.float32) + 128) / 255.0)[None])     # anh/255 dung nhu luc huan luyen
        f32.invoke()
        pf = [float(v) for v in f32.get_tensor(f32.get_output_details()[0]["index"])[0]]
        name = os.path.basename(p)
        rows.append([name, int(logit[0]), int(logit[1]), round(p8[1], 3), round(pf[1], 3),
                     "CO NGUOI" if logit[1] > logit[0] else "KHONG CO NGUOI"])

        # ---- hinh ----
        fig = plt.figure(figsize=(15, 4.3))
        gs = fig.add_gridspec(1, 6, width_ratios=[1.5, 1, 1, 1, 1, 1.25])
        a0 = fig.add_subplot(gs[0]); a0.imshow(Image.open(p).convert("RGB")); a0.set_title("① Ảnh gốc", fontsize=11)
        a1 = fig.add_subplot(gs[1]); a1.imshow((x.astype(np.int16) + 128).astype(np.uint8), interpolation="nearest")
        a1.set_title("② Ảnh 96×96 (RGB)", fontsize=11)
        a1.add_patch(plt.Rectangle((44, 44), 4, 4, fill=False, ec="yellow", lw=1.5))
        for c, (nm, cm) in enumerate((("R", "Reds"), ("G", "Greens"), ("B", "Blues"))):
            a = fig.add_subplot(gs[2 + c]); im = a.imshow(x[:, :, c], cmap=cm, vmin=-128, vmax=127)
            a.set_title(f"③ INT8 kênh {nm}\n(nhạt = −128, đậm = 127)", fontsize=10.5)
        a5 = fig.add_subplot(gs[5]); a5.axis("off")
        blk = x[44:48, 44:48, 0]
        txt = "④ Trích mảng INT8 (kênh R,\n   ô vàng: hàng 44–47, cột 44–47)\n"
        txt += "\n".join("   " + " ".join(f"{v:5d}" for v in r) for r in blk)
        txt += (f"\n\n⑤ Mô hình VWW số thực gốc:\n   P(có người) = {pf[1]:.3f}"
                f"\n⑥ TFLite INT8 (= NPU):\n   logit = ({logit[0]}, {logit[1]})\n   P(có người) = {p8[1]:.3f}"
                f"\n→ {'CÓ NGƯỜI' if logit[1] > logit[0] else 'KHÔNG CÓ NGƯỜI'}")
        a5.text(0, 1, txt, va="top", family="Consolas", fontsize=9.3)
        for a in fig.axes[:5]:
            a.set_xticks([]); a.set_yticks([])
        fig.suptitle(name, fontsize=12, fontweight="bold")
        fig.tight_layout()
        fig.savefig(os.path.join(OUT, os.path.splitext(name)[0] + ".png"), dpi=140, facecolor="white")
        plt.close(fig)
        print(f"{name}: logit ({logit[0]}, {logit[1]})  P_int8(co nguoi)={p8[1]:.3f}  P_float={pf[1]:.3f}  -> {rows[-1][5]}")
    with open(os.path.join(OUT, "tong_hop.csv"), "w", encoding="utf-8") as f:
        w = csv.writer(f)
        w.writerow(["anh", "logit0", "logit1", "P_int8_co_nguoi", "P_float_co_nguoi", "ket_luan"])
        w.writerows(rows)


if __name__ == "__main__":
    ps = []
    for a in sys.argv[1:]:
        ps += sorted(glob.glob(a))
    if not ps:
        sys.exit(__doc__)
    main(ps)
