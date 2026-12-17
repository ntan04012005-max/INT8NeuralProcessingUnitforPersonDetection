# -*- coding: utf-8 -*-
"""
Tai 1.000 anh kiem thu chuan VWW (MLPerf Tiny vww01: 500 co nguoi, 500 khong co nguoi)
tu kho anh COCO (images.cocodataset.org, val2017) vao datasets/vww_test/.
Danh sach va nhan lay tu y_labels_vww01.csv (copy tu repo mlcommons/tiny).
Moi file duoc kiem la anh JPEG hop le (chu ky FF D8 FF + mo duoc bang Pillow); file
khong dat bi xoa. Khoang 161 MB.

Chay (trong datasets/):  python download_vww_test.py
"""
import concurrent.futures as cf
import csv
import os
import urllib.request

from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "vww_test")
ids = [(r[0].strip().replace(".bin", ""), int(r[2]))
       for r in csv.reader(open(os.path.join(HERE, "y_labels_vww01.csv"))) if r]


def ok_jpeg(path):
    with open(path, "rb") as f:
        if f.read(3) != b"\xff\xd8\xff":
            return False
    try:
        with Image.open(path) as im:
            im.verify()
        return True
    except Exception:
        return False


def get(item):
    i, _ = item
    dst = os.path.join(OUT, i + ".jpg")
    if os.path.exists(dst) and ok_jpeg(dst):
        return "da co"
    req = urllib.request.Request(f"http://images.cocodataset.org/val2017/{i}.jpg",
                                 headers={"User-Agent": "Mozilla/5.0"})
    try:
        data = urllib.request.urlopen(req, timeout=60).read()
    except Exception:
        return "khong tai duoc"
    with open(dst, "wb") as f:
        f.write(data)
    if ok_jpeg(dst):
        return "tai xong"
    os.remove(dst)
    return "khong phai JPEG - da xoa"


if __name__ == "__main__":
    os.makedirs(OUT, exist_ok=True)
    with cf.ThreadPoolExecutor(8) as ex:
        res = list(ex.map(get, ids))
    with open(os.path.join(OUT, "labels.csv"), "w") as f:
        f.write("anh,nhan(1=co nguoi)\n")
        for (i, lab), st in zip(ids, res):
            if st in ("da co", "tai xong"):
                f.write(f"{i}.jpg,{lab}\n")
    from collections import Counter
    print(Counter(res))
