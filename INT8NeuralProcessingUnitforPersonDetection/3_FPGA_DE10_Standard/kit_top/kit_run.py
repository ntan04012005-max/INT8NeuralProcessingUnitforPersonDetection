# -*- coding: utf-8 -*-
"""
Chay NPU tren kit DE10-Standard tu PC (qua cap USB-Blaster, System Console).

  python kit_run.py --nap-sof                     nap file .sof xuong kit (1 lan sau khi cap dien)
  python kit_run.py --image ../images/000000032887.jpg            nap TOAN BO (anh + trong so + tham so
                                                                  + descriptor) roi chay
  python kit_run.py --image ../images/x.jpg --chi-anh              chi nap anh (trong so da co tren kit)

Quy trinh: anh -> gen_npu_images.py (mang INT8 + dap an TFLite) -> file lenh (cac khoi dia chi lien
tiep) -> System Console chay kit_npu.tcl -> doc thanh ghi -> so voi dap an:
  * 2 logit = TFLite
  * CHK_SUM / CHK_ADDR / NBYTES = gia tri tinh tu dap an TFLite tung lop (kit_checksum.py)
    -> trung ca 3 nghia la MOI byte ra cua 29 lop tren kit dung nhu TFLite
  * CYCLES = 137.814 (bang mo phong RTL)
"""
import argparse
import os
import re
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, ".."))
sys.path.insert(0, os.path.join(ROOT, "npu_top"))
sys.path.insert(0, HERE)
import kit_checksum                                   # noqa: E402

QUARTUS = os.environ.get("QUARTUS_ROOTDIR", r"D:\primequartus\quartus")
SYSCON = os.path.join(QUARTUS, "sopc_builder", "bin", "system-console.exe")
PGM = os.path.join(QUARTUS, "bin64", "quartus_pgm.exe")
SOF = os.path.join(ROOT, "quartus", "b2_kit", "output_files", "de10_npu.sof")
CYCLES_RTL = 137814
WORK = os.path.join(tempfile.gettempdir(), "npu_kit_U01")


def nap_sof():
    # chuoi JTAG cua DE10-Standard: thiet bi 1 = HPS, thiet bi 2 = FPGA 5CSXFC6
    cmd = [PGM, "-m", "jtag", "-o", f"p;{SOF}@2"]
    print(" ".join(cmd))
    return subprocess.call(cmd)


def tao_du_lieu(image):
    import gen_npu_images as gen
    os.makedirs(WORK, exist_ok=True)
    gen.OUT = os.path.join(WORK, "npu_images.txt")
    old = sys.argv
    sys.argv = ["gen_npu_images.py", "--image", image]
    try:
        gen.main()
    finally:
        sys.argv = old
    return gen.OUT


def tao_file_lenh(npu_images, chi_anh, n_layers):
    """Gom cac dong 'H sel tu gia_tri' thanh cac khoi dia chi byte lien tiep."""
    runs, cur = [], None
    n_lop = n_layers
    with open(npu_images) as f:
        for line in f:
            w = line.split()
            if not w:
                continue
            if w[0] == "N":
                n_lop = int(w[1])
            if w[0] != "H":
                if w[0] in ("N", "L"):
                    break
                continue
            sel, word, val = int(w[1]), int(w[2], 16), w[3]
            if chi_anh and sel != 0:
                continue
            a = ((sel << 18) | word) << 2
            if cur and a == cur[0] + 4 * len(cur[1]) and len(cur[1]) < 256:
                cur[1].append(val)
            else:
                cur = [a, [val]]
                runs.append(cur)
    path = os.path.join(WORK, "kit_lenh.txt")
    with open(path, "w") as f:
        for a, vals in runs:
            f.write(f"W {a:x} " + " ".join(vals) + "\n")
        f.write(f"RUN {n_lop}\nEND\n")
    return path, sum(len(v) for _, v in runs)


def chay(image, chi_anh=False):
    npu_images = tao_du_lieu(image)
    exp = kit_checksum.expected(npu_images)
    lenh, nw = tao_file_lenh(npu_images, chi_anh, 29)
    print(f"File lenh: {lenh} ({nw} tu 32 bit)")
    out = subprocess.run([SYSCON, "--cli", f"--script={os.path.join(HERE, 'kit_npu.tcl')}", lenh],
                         capture_output=True, text=True)
    kq = {}
    for line in (out.stdout + out.stderr).splitlines():
        m = re.match(r"\s*KQ (\S+) (.*)", line)
        if m:
            kq[m[1]] = m[2].strip()
    if "LOI" in kq or "LOGITS" not in kq:
        print(out.stdout[-2000:], out.stderr[-2000:])
        raise SystemExit("Loi: " + kq.get("LOI", "khong doc duoc ket qua tu kit"))
    s8 = lambda v: v - 256 if v > 127 else v
    lg = int(kq["LOGITS"], 16)
    l0, l1 = s8(lg & 0xFF), s8((lg >> 8) & 0xFF)
    res = dict(logits=(l0, l1), ref=exp["LOGITS"], cycles=int(kq["CYCLES"], 16),
               chk_ok=(int(kq["CHK_SUM"], 16) == exp["CHK_SUM"] and int(kq["CHK_ADDR"], 16) == exp["CHK_ADDR"]
                       and int(kq["NBYTES"], 16) == exp["NBYTES"]),
               nbytes=int(kq["NBYTES"], 16), nap_ms=int(kq.get("NAP_MS", "0")), raw=kq)
    res["pass"] = res["chk_ok"] and res["logits"] == res["ref"]
    return res


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--image")
    ap.add_argument("--chi-anh", action="store_true", help="chi nap anh (trong so da nap lan truoc)")
    ap.add_argument("--nap-sof", action="store_true", help="nap de10_npu.sof xuong kit")
    a = ap.parse_args()
    if a.nap_sof:
        raise SystemExit(nap_sof())
    if not a.image:
        ap.error("can --image hoac --nap-sof")
    r = chay(a.image, a.chi_anh)
    print(f"Logit kit    : {r['logits']}   TFLite: {r['ref']}")
    print(f"Checksum     : {'TRUNG' if r['chk_ok'] else 'LECH'} ({r['nbytes']} byte, mong doi 231810)")
    print(f"Chu ky       : {r['cycles']} (mo phong RTL: {CYCLES_RTL}) = {r['cycles'] / 25000:.2f} ms o 25 MHz")
    print(f"Thoi gian nap: {r['nap_ms']} ms")
    print("KET LUAN     :", "CO NGUOI" if r["logits"][1] > r["logits"][0] else "KHONG CO NGUOI",
          "| PASS" if r["pass"] else "| FAIL")
