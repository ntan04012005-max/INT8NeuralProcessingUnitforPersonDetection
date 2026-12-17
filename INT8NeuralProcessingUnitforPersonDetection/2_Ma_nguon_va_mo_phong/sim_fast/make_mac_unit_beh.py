# -*- coding: utf-8 -*-
"""
Sinh mac_unit_beh.sv: BAN MO PHONG NHANH cua mac_unit.sv.

Giong HET mac_unit.sv tung dong, chi thay khoi nhan Booth (Partial_Products +
Partial_Products_Adder) bang phep nhan hanh vi:
    assign product = $signed(act_q) * $signed(w_sel);
Dung cung brentkung_adder_beh.sv (phep + hanh vi).

Ly do: ModelSim ALTERA Starter tu giam toc khi thiet ke vuot dung luong; mang
256 bo nhan Booth muc cong chay ~1,4 giay MOT chu ky. Bo nhan Booth da duoc kiem
VET CAN rieng (tb_mac_unit, 65.536 cap INT8), nen o tang mang / he thong dung ban
nhanh van giu nguyen do phu cho moi phan con lai.

Chay (trong sim_fast/):  python make_mac_unit_beh.py
"""
import os

HERE = os.path.dirname(os.path.abspath(__file__))
src = open(os.path.join(HERE, "..", "MAC-array", "mac_unit.sv"), encoding="utf-8").read()
i = src.index("    Partial_Products #(.WIDTH(WIDTH)) u_pp (")
j = src.index(");", src.index("Partial_Products_Adder #(.WIDTH(WIDTH)) u_ppa (")) + 2
out = src[:i] + "    assign product = $signed(act_q) * $signed(w_sel);   // BAN NHANH: nhan hanh vi\n" + src[j:]
open(os.path.join(HERE, "mac_unit_beh.sv"), "w", encoding="utf-8").write(out)
print("da tao mac_unit_beh.sv")
