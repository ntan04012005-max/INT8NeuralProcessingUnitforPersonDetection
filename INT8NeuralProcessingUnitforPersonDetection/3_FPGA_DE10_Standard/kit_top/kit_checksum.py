# -*- coding: utf-8 -*-
"""
Tinh gia tri mong doi cua cac thanh ghi kiem tra tren kit (npu_avalon.sv) tu npu_images.txt.

npu_images.txt (do npu_top/gen_npu_images.py tao) chua dap an TFLite cua TUNG lop:
    L <lop> <ten> <out_base hex> <so byte>   roi cac dong  Y <toi da 32 byte hex>
Moi byte ra cua moi lop duoc NPU ghi DUNG MOT LAN vao Activation SRAM o dia chi out_base + i, nen:
    CHK_SUM  = sum( u8(gia tri) * ((dia chi mod 16) + 1) )   (mod 2^32)
    CHK_ADDR = sum( dia chi byte )                          (mod 2^32)
    NBYTES   = tong so byte
    LOGITS   = 2 byte cua lop cuoi (FC)
Khong phu thuoc thu tu ghi -> so sanh duoc voi phan cung ma khong can mo phong.

Chay:  python kit_checksum.py <npu_images.txt> [file_ra]
       file_ra (mac dinh kit_expected.txt): "CHK_SUM x / CHK_ADDR x / NBYTES n / LOGITS a b / CYCLES_TB c"
"""
import sys


def expected(path):
    chk_sum = chk_addr = nbytes = 0
    last = None
    base = remain = 0
    pos = 0
    with open(path) as f:
        for line in f:
            w = line.split()
            if not w:
                continue
            if w[0] == "L":
                base, remain, pos = int(w[3], 16), int(w[4]), 0
                last = []
            elif w[0] == "Y":
                for h in w[1:]:
                    if remain == 0:
                        break
                    v = int(h, 16)
                    a = (base + pos) & 0xFFFF
                    chk_sum = (chk_sum + v * ((a & 15) + 1)) & 0xFFFFFFFF
                    chk_addr = (chk_addr + a) & 0xFFFFFFFF
                    nbytes += 1
                    last.append(v)
                    pos += 1
                    remain -= 1
            elif w[0] == "END":
                break
    s8 = lambda v: v - 256 if v > 127 else v
    return dict(CHK_SUM=chk_sum, CHK_ADDR=chk_addr, NBYTES=nbytes, LOGITS=(s8(last[0]), s8(last[1])))


if __name__ == "__main__":
    src = sys.argv[1] if len(sys.argv) > 1 else "npu_images.txt"
    out = sys.argv[2] if len(sys.argv) > 2 else "kit_expected.txt"
    e = expected(src)
    with open(out, "w") as f:
        f.write(f"CHK_SUM {e['CHK_SUM']}\nCHK_ADDR {e['CHK_ADDR']}\nNBYTES {e['NBYTES']}\n"
                f"LOGITS {e['LOGITS'][0]} {e['LOGITS'][1]}\n")
    print(f"CHK_SUM = 0x{e['CHK_SUM']:08X}  CHK_ADDR = 0x{e['CHK_ADDR']:08X}  NBYTES = {e['NBYTES']}  "
          f"LOGITS = {e['LOGITS']}  -> {out}")
