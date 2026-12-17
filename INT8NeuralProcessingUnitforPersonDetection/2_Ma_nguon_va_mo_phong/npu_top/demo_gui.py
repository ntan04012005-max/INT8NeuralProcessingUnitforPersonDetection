# -*- coding: utf-8 -*-
"""
Demo NPU U01 (Do an 2): chon mot anh -> anh INT8 96x96x3 -> NPU -> CO NGUOI / KHONG CO NGUOI.

"NPU" phia sau giao dien:
  1. NPU RTL tren ModelSim : mach that cua do an (npu_top = B + A) chay tb_npu_top trong ModelSim
                             (co the mo giao dien ModelSim: transcript + dang song luc lop FC ra logit).
  2. TFLite tren PC        : mo hinh chuan, nhanh, chi de doi chieu.
Khi co kit DE10 chi can thay phan "chay ModelSim" bang "gui/nhan qua cap"; giao dien giu nguyen.

Chay (trong thu muc npu_top):   python demo_gui.py
Can: thu vien mo phong sim_work/work_fast (tao bang scripts/run_all.ps1), ModelSim (vsim) va
     cac goi Python da dung trong do an (numpy, Pillow, ai_edge_litert).
"""
import contextlib
import csv
import glob
import io
import math
import os
import queue
import re
import shutil
import subprocess
import sys
import tempfile
import threading
import time
import tkinter as tk
from tkinter import ttk, filedialog, messagebox

import numpy as np
from PIL import Image, ImageOps, ImageTk

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, ".."))
sys.path.insert(0, HERE)
import gen_npu_images as gen          # noqa: E402  (load_input, MODEL, main, rtm)

LIB = os.path.join(ROOT, "sim_work", "work_fast")
RUN_DIR = os.path.join(tempfile.gettempdir(), "npu_demo_U01")
IMG_EXT = (".jpg", ".jpeg", ".png", ".bmp")
N_LAYERS = 29
T_END_NS = 2081590          # thoi diem $finish cua tb_npu_top (co dinh voi mo hinh VWW nay)

# tin hieu hien trong cua so song cua ModelSim (giong hinh 6.2 trong tai lieu)
WAVES = [
    ("", "/tb_npu_top/clk"), ("", "/tb_npu_top/busy"), ("", "/tb_npu_top/done"),
    ("-radix unsigned -label {lop dang chay}", "/tb_npu_top/layer"),
    ("-radix unsigned -label {layer_ctrl trang thai}", "/tb_npu_top/dut/u_ctrl/u_lc/st"),
    ("-label {IF-3 bt_valid}", "/tb_npu_top/dut/bt_valid"),
    ("-label {IF-5 ob_valid}", "/tb_npu_top/dut/ob_valid"),
    ("-radix hexadecimal -label {ob_mask}", "/tb_npu_top/dut/ob_mask"),
    ("-radix decimal -label {FC logit 0 (khong nguoi)}", "/tb_npu_top/dut/ob_data[0]"),
    ("-radix decimal -label {FC logit 1 (co nguoi)}", "/tb_npu_top/dut/ob_data[1]"),
    ("-label {host doc}", "/tb_npu_top/h_re"),
    ("-radix hexadecimal -label {host doc duoc}", "/tb_npu_top/h_rdata"),
]

STEPS = ["① Đọc ảnh",
         "② Thu nhỏ 96 × 96, đổi INT8 (điểm ảnh − 128)",
         "③ TFLite tính đáp án + đóng gói npu_images.txt",
         "④ Testbench (vai CPU) nạp 70.593 từ qua cổng host",
         "⑤ NPU chạy 29 lớp",
         "⑥ CPU đọc 2 logit, so với TFLite"]

NAVY = "#1F3B5C"; GREEN = "#1E6B3A"; RED = "#A32A2A"; GREY = "#666666"; BG = "#F5F7FA"


def find_vsim():
    cand = [os.environ.get("NPU_VSIM", ""), shutil.which("vsim") or "",
            r"D:\altera\modelsim_ase\win32aloem\vsim.exe"]
    cand += glob.glob(r"C:\intelFPGA*\*\modelsim_ase\win32aloem\vsim.exe")
    cand += glob.glob(r"C:\altera\*\modelsim_ase\win32aloem\vsim.exe")
    cand += glob.glob(r"D:\intelFPGA*\*\modelsim_ase\win32aloem\vsim.exe")
    for c in cand:
        if c and os.path.isfile(c):
            return c
    return None


def nf(v, nd=0):
    """So kieu Viet Nam: 231.810 ; 2,75"""
    t = f"{v:,.{nd}f}"
    return t.replace(",", "§").replace(".", ",").replace("§", ".")


# ---- tim cua so cua ModelSim do chinh demo nay mo (theo cay tien trinh) ----
try:
    import ctypes
    from ctypes import wintypes
    _u32 = ctypes.WinDLL("user32", use_last_error=True)
    _k32 = ctypes.WinDLL("kernel32", use_last_error=True)

    class _PE32(ctypes.Structure):
        _fields_ = [("dwSize", wintypes.DWORD), ("cntUsage", wintypes.DWORD), ("th32ProcessID", wintypes.DWORD),
                    ("th32DefaultHeapID", ctypes.c_size_t), ("th32ModuleID", wintypes.DWORD),
                    ("cntThreads", wintypes.DWORD), ("th32ParentProcessID", wintypes.DWORD),
                    ("pcPriClassBase", ctypes.c_long), ("dwFlags", wintypes.DWORD), ("szExeFile", ctypes.c_wchar * 260)]

    _k32.CreateToolhelp32Snapshot.restype = ctypes.c_void_p
    _k32.CreateToolhelp32Snapshot.argtypes = [wintypes.DWORD, wintypes.DWORD]
    _k32.Process32FirstW.argtypes = [ctypes.c_void_p, ctypes.POINTER(_PE32)]
    _k32.Process32NextW.argtypes = [ctypes.c_void_p, ctypes.POINTER(_PE32)]
    _k32.CloseHandle.argtypes = [ctypes.c_void_p]
    _WNDENUMPROC = ctypes.WINFUNCTYPE(wintypes.BOOL, wintypes.HWND, wintypes.LPARAM)
    _u32.EnumWindows.argtypes = [_WNDENUMPROC, wintypes.LPARAM]
    _u32.GetWindowThreadProcessId.argtypes = [wintypes.HWND, ctypes.POINTER(wintypes.DWORD)]
    _u32.GetWindowTextLengthW.argtypes = [wintypes.HWND]
    _u32.IsWindowVisible.argtypes = [wintypes.HWND]
    _u32.GetWindowRect.argtypes = [wintypes.HWND, ctypes.POINTER(wintypes.RECT)]
    _u32.ShowWindow.argtypes = [wintypes.HWND, ctypes.c_int]
    _u32.SetForegroundWindow.argtypes = [wintypes.HWND]

    def _tree(root_pid):
        snap = _k32.CreateToolhelp32Snapshot(2, 0)
        par = {}
        e = _PE32(); e.dwSize = ctypes.sizeof(_PE32)
        ok = _k32.Process32FirstW(snap, ctypes.byref(e))
        while ok:
            par[e.th32ProcessID] = e.th32ParentProcessID
            ok = _k32.Process32NextW(snap, ctypes.byref(e))
        _k32.CloseHandle(snap)
        out, grow = {root_pid}, True
        while grow:
            grow = False
            for c, pp in par.items():
                if pp in out and c not in out:
                    out.add(c); grow = True
        return out

    def find_window(root_pid, want=None):
        """Cua so lon nhat dang hien cua cay tien trinh root_pid; want = chuoi phai co trong tieu de."""
        pids = _tree(root_pid); best = [None, 0]

        @_WNDENUMPROC
        def cb(h, _l):
            pid = wintypes.DWORD(); _u32.GetWindowThreadProcessId(h, ctypes.byref(pid))
            n = _u32.GetWindowTextLengthW(h)
            if pid.value in pids and _u32.IsWindowVisible(h) and n > 0:
                if want:
                    b = ctypes.create_unicode_buffer(n + 1); _u32.GetWindowTextW(h, b, n + 1)
                    if want not in b.value:
                        return True
                r = wintypes.RECT(); _u32.GetWindowRect(h, ctypes.byref(r))
                area = (r.right - r.left) * (r.bottom - r.top)
                if area > best[1]:
                    best[0], best[1] = h, area
            return True
        _u32.EnumWindows(cb, 0)
        return best[0]

    def show_window(h, maximize=True):
        _u32.ShowWindow(h, 3 if maximize else 9)
        _u32.SetForegroundWindow(h)
except Exception:                                                    # noqa: BLE001  (khong phai Windows)
    def find_window(root_pid, want=None):
        return None

    def show_window(h, maximize=True):
        pass


def read_labels(folder):
    """labels.csv cua thu muc anh (images/ hoac datasets/vww_test): ten anh -> 0/1."""
    p = os.path.join(folder, "labels.csv")
    out = {}
    if os.path.isfile(p):
        with open(p, encoding="utf-8") as f:
            for r in csv.DictReader(f):
                key = next((k for k in r if k.startswith("nhan")), None)
                if key and r.get("anh"):
                    out[r["anh"]] = int(r[key])
    return out


class TFLiteRef:
    """Mo hinh chuan TFLite (BUILTIN_REF) — tao mot lan, dung lai."""

    def __init__(self):
        from ai_edge_litert import interpreter as tfl
        self.layers = gen.rtm.load_layers(gen.MODEL)
        self.it = tfl.Interpreter(model_path=gen.MODEL, experimental_op_resolver_type=tfl.OpResolverType.BUILTIN_REF,
                                  experimental_preserve_all_tensors=True)
        self.it.allocate_tensors()
        self.fc_k = next(k for k, L in enumerate(self.layers) if L["kind"] == "fc")
        fc = self.layers[self.fc_k]
        self.s, self.zp = float(fc["out_scale"]), int(fc["out_zp"])

    def logits(self, x):
        it = self.it
        it.set_tensor(it.get_input_details()[0]["index"], x[None])
        it.invoke()
        y = it.get_tensor(it._get_ops_details()[self.fc_k]["outputs"][0]).reshape(-1).astype(int)
        return int(y[0]), int(y[1])

    def prob(self, l0, l1):
        """P(co nguoi) = softmax cua 2 logit da doi ra so thuc."""
        a, b = self.s * (l0 - self.zp), self.s * (l1 - self.zp)
        return 1.0 / (1.0 + math.exp(a - b))


class App:
    def __init__(self, root):
        self.root = root
        root.title("NPU INT8 nhận diện người — Demo Đồ án 2 (U01)")
        root.geometry("1400x860"); root.configure(bg=BG)
        try:
            root.state("zoomed")
        except tk.TclError:
            pass
        self.q = queue.Queue()
        self.vsim = find_vsim()
        self.proc = None
        self.busy = False
        self.t0 = None
        self.sel = None            # duong dan anh dang chon
        self.labels = {}           # ten anh -> nhan
        self.tfl = None
        self.thumbs = []
        self._style()
        self._build()
        self.load_folder(os.path.join(ROOT, "images"))
        self.root.after(100, self._poll)
        self._check_env()

    # ------------------------------------------------------------------ giao dien
    def _style(self):
        st = ttk.Style(); st.theme_use("clam")
        st.configure(".", font=("Segoe UI", 10), background=BG)
        st.configure("H.TLabel", font=("Segoe UI", 12, "bold"), foreground=NAVY, background=BG)
        st.configure("Big.TButton", font=("Segoe UI", 12, "bold"), padding=8)
        st.configure("TLabelframe", background=BG); st.configure("TLabelframe.Label", font=("Segoe UI", 10, "bold"),
                                                                 foreground=NAVY, background=BG)
        st.configure("TRadiobutton", background=BG); st.configure("TCheckbutton", background=BG)

    def _build(self):
        main = ttk.Frame(self.root, padding=8); main.pack(fill="both", expand=True)
        # ---- trai: thu vien anh
        left = ttk.Frame(main, width=400); left.pack(side="left", fill="y"); left.pack_propagate(False)
        ttk.Label(left, text="Thư viện ảnh — bấm để chọn", style="H.TLabel").pack(anchor="w")
        bar = ttk.Frame(left); bar.pack(fill="x", pady=4)
        ttk.Button(bar, text="Mở thư mục ảnh…", command=self.ask_folder).pack(side="left")
        ttk.Button(bar, text="Thêm ảnh…", command=self.ask_files).pack(side="left", padx=4)
        self.lbl_folder = ttk.Label(left, text="", foreground=GREY, wraplength=380); self.lbl_folder.pack(anchor="w")
        wrap = ttk.Frame(left); wrap.pack(fill="both", expand=True, pady=4)
        self.cv = tk.Canvas(wrap, bg="white", highlightthickness=0)
        sb = ttk.Scrollbar(wrap, orient="vertical", command=self.cv.yview)
        self.cv.configure(yscrollcommand=sb.set); sb.pack(side="right", fill="y"); self.cv.pack(side="left", fill="both", expand=True)
        self.gal = tk.Frame(self.cv, bg="white"); self.cv.create_window((0, 0), window=self.gal, anchor="nw")
        self.gal.bind("<Configure>", lambda e: self.cv.configure(scrollregion=self.cv.bbox("all")))
        self.cv.bind_all("<MouseWheel>", lambda e: self.cv.yview_scroll(int(-e.delta / 120), "units"))

        # ---- phai
        right = ttk.Frame(main, padding=(10, 0)); right.pack(side="left", fill="both", expand=True)
        f1 = ttk.LabelFrame(right, text="Ảnh đã chọn → mảng INT8 96 × 96 × 3 (giống hệt dữ liệu nạp vào NPU)", padding=6)
        f1.pack(fill="x")
        self.im_orig = ttk.Label(f1); self.im_orig.grid(row=0, column=0, padx=4)
        self.im_96 = ttk.Label(f1); self.im_96.grid(row=0, column=1, padx=4)
        self.txt_int8 = tk.Text(f1, width=36, height=13, font=("Consolas", 9), relief="flat", bg="#F4F6F8")
        self.txt_int8.grid(row=0, column=2, padx=4, sticky="n")
        self.cap_orig = ttk.Label(f1, foreground=GREY); self.cap_orig.grid(row=1, column=0)
        ttk.Label(f1, text="② 96 × 96 (phóng to, mỗi ô = 1 điểm)", foreground=GREY).grid(row=1, column=1)

        f2 = ttk.LabelFrame(right, text="Chạy nhận diện", padding=6); f2.pack(fill="x", pady=6)
        self.mode = tk.StringVar(value="rtl")
        ttk.Radiobutton(f2, text="NPU RTL trên ModelSim — mạch thật của đồ án (≈ 2–3 phút/ảnh do ModelSim Starter)",
                        variable=self.mode, value="rtl").grid(row=0, column=0, sticky="w")
        ttk.Radiobutton(f2, text="TFLite trên PC — mô hình chuẩn, nhanh (chỉ để đối chiếu)",
                        variable=self.mode, value="tfl").grid(row=1, column=0, sticky="w")
        self.show_ms = tk.BooleanVar(value=True)
        ttk.Checkbutton(f2, text="Mở giao diện ModelSim (transcript từng lớp + dạng sóng lúc lớp FC ra logit)",
                        variable=self.show_ms).grid(row=2, column=0, sticky="w", padx=22)
        self.btn = ttk.Button(f2, text="▶  Chạy nhận diện", style="Big.TButton", command=self.start)
        self.btn.grid(row=0, column=1, rowspan=3, padx=16)
        self.btn_ms = ttk.Button(f2, text="Xem cửa sổ ModelSim", command=self.show_ms_window)
        self.btn_ms.grid(row=0, column=2, rowspan=3, padx=4); self.btn_ms.state(["disabled"])
        self.ms_hwnd = None

        f3 = ttk.LabelFrame(right, text="Quá trình xử lý", padding=6); f3.pack(fill="x")
        self.step_lbl = []
        for i, s in enumerate(STEPS):
            l = ttk.Label(f3, text="○  " + s, foreground=GREY); l.grid(row=i // 2, column=i % 2, sticky="w", padx=4, pady=1)
            self.step_lbl.append(l)
        self.pb = ttk.Progressbar(f3, maximum=N_LAYERS, length=640); self.pb.grid(row=3, column=0, columnspan=2, sticky="we", pady=4)
        self.lbl_status = ttk.Label(f3, text="Chọn một ảnh bên trái.", foreground=NAVY)
        self.lbl_status.grid(row=4, column=0, columnspan=2, sticky="w")

        f4 = ttk.LabelFrame(right, text="Kết quả", padding=6); f4.pack(fill="x", pady=6)
        self.lbl_verdict = tk.Label(f4, text="—", font=("Segoe UI", 22, "bold"), fg=NAVY, bg=BG)
        self.lbl_verdict.grid(row=0, column=0, rowspan=4, padx=10, sticky="w")
        self.res = {}
        keys = [("npu", "Logit NPU (RTL)"), ("tfl", "Logit TFLite (đáp án)"), ("cmp", "NPU so với TFLite"),
                ("p", "P(có người)"), ("cyc", "Thời gian NPU"), ("lab", "Nhãn chuẩn")]
        for i, (k, t) in enumerate(keys):
            ttk.Label(f4, text=t + ":", foreground=GREY).grid(row=i, column=1, sticky="e", padx=(18, 4))
            v = ttk.Label(f4, text="—", font=("Segoe UI", 10, "bold")); v.grid(row=i, column=2, sticky="w")
            self.res[k] = v
        self.lbl_verdict.grid_configure(rowspan=6)

        f5 = ttk.LabelFrame(right, text="Nhật ký (transcript ModelSim)", padding=4); f5.pack(fill="both", expand=True)
        self.log = tk.Text(f5, height=6, font=("Consolas", 9), bg="#111", fg="#7CFC7C", insertbackground="white")
        sb2 = ttk.Scrollbar(f5, command=self.log.yview); self.log.configure(yscrollcommand=sb2.set)
        sb2.pack(side="right", fill="y"); self.log.pack(fill="both", expand=True)
        self.root.protocol("WM_DELETE_WINDOW", self.on_close)

    def _check_env(self):
        msg = []
        if not self.vsim:
            msg.append("Không tìm thấy vsim.exe (ModelSim). Đặt biến môi trường NPU_VSIM = đường dẫn vsim.exe.")
        if not os.path.isfile(os.path.join(LIB, "_info")):
            msg.append(f"Chưa có thư viện mô phỏng {LIB}. Chạy scripts\\run_all.ps1 một lần để biên dịch.")
        if msg:
            self.mode.set("tfl")
            self.logline("[!] " + " ".join(msg) + " Tạm thời chỉ chạy được chế độ TFLite.")
        else:
            self.logline(f"ModelSim: {self.vsim}\nThư viện NPU: {LIB}\nSẵn sàng.")

    # ------------------------------------------------------------------ thu vien anh
    def ask_folder(self):
        d = filedialog.askdirectory(initialdir=ROOT)
        if d:
            self.load_folder(d)

    def ask_files(self):
        fs = filedialog.askopenfilenames(filetypes=[("Ảnh", "*.jpg *.jpeg *.png *.bmp")])
        for f in fs:
            self.add_thumb(f)

    def load_folder(self, d):
        for w in self.gal.winfo_children():
            w.destroy()
        self.thumbs.clear(); self.n_thumb = 0
        self.labels = read_labels(d)
        files = sorted(f for f in os.listdir(d) if f.lower().endswith(IMG_EXT)) if os.path.isdir(d) else []
        self.lbl_folder.config(text=f"{d}  ({len(files)} ảnh" + (", có nhãn chuẩn)" if self.labels else ")"))
        for f in files[:300]:
            self.add_thumb(os.path.join(d, f))

    def add_thumb(self, path):
        try:
            im = ImageOps.exif_transpose(Image.open(path)).convert("RGB"); im.thumbnail((160, 120))
        except Exception as e:                                   # anh hong: bo qua
            self.logline(f"[!] Không mở được {path}: {e}"); return
        ph = ImageTk.PhotoImage(im); self.thumbs.append(ph)
        i = self.n_thumb; self.n_thumb += 1
        cell = tk.Frame(self.gal, bg="white", bd=2, relief="flat", cursor="hand2")
        cell.grid(row=i // 2, column=i % 2, padx=4, pady=4)
        b = tk.Label(cell, image=ph, bg="white"); b.pack()
        name = os.path.basename(path); lab = self.labels.get(name)
        tag = "" if lab is None else ("  • có người" if lab else "  • không người")
        tk.Label(cell, text=name + ("\n" + tag.strip(" •") if tag else ""), bg="white", fg=GREY,
                 font=("Segoe UI", 8)).pack()
        for w in (cell, b):
            w.bind("<Button-1>", lambda e, p=path, c=cell: self.select(p, c))

    def select(self, path, cell=None):
        if self.busy:
            return
        for w in self.gal.winfo_children():
            w.configure(bg="white")
        if cell is not None:
            cell.configure(bg="#2E5E8C")
        self.sel = path
        im0 = ImageOps.exif_transpose(Image.open(path)).convert("RGB")
        W, H = im0.size
        show = im0.copy(); show.thumbnail((300, 225)); self._ph1 = ImageTk.PhotoImage(show)
        self.im_orig.config(image=self._ph1); self.cap_orig.config(text=f"① Ảnh gốc {W} × {H}")
        x = gen.load_input(path); self.x = x
        im96 = Image.fromarray((x.astype(np.int16) + 128).astype(np.uint8)).resize((225, 225), Image.NEAREST)
        self._ph2 = ImageTk.PhotoImage(im96); self.im_96.config(image=self._ph2)
        blk = x[44:48, 44:48, :].astype(int)
        t = ["③ Mảng INT8 = điểm ảnh − 128", "   (27.648 số; trích hàng/cột 44–47)", ""]
        for ch, nm in enumerate("RGB"):
            t.append(f"kênh {nm}: " + " ".join(f"{v:4d}" for v in blk[0, :, ch]) + " …")
        t.append("")
        t.append("kênh R, 4 × 4:")
        for r in range(4):
            t.append("   " + " ".join(f"{v:5d}" for v in blk[r, :, 0]))
        p0 = im0.resize((96, 96), Image.BILINEAR).getpixel((44, 44))
        t += ["", f"điểm (44,44): RGB {p0}", f"   → INT8 {tuple(int(v) for v in x[44, 44])}"]
        self.txt_int8.delete("1.0", "end"); self.txt_int8.insert("1.0", "\n".join(t))
        self.reset_steps(); self.set_step(0, "ok"); self.set_step(1, "ok")
        lab = self.labels.get(os.path.basename(path))
        self.res["lab"].config(text="—" if lab is None else ("1 = có người" if lab else "0 = không có người"), foreground="black")
        self.lbl_status.config(text=f"Đã chọn {os.path.basename(path)}. Bấm “Chạy nhận diện”.")

    # ------------------------------------------------------------------ trang thai
    def reset_steps(self):
        for i, l in enumerate(self.step_lbl):
            l.config(text="○  " + STEPS[i], foreground=GREY)
        self.pb["value"] = 0
        self.lbl_verdict.config(text="—", fg=NAVY)
        for k in ("npu", "tfl", "cmp", "p", "cyc"):
            self.res[k].config(text="—", foreground="black")

    def set_step(self, i, state):
        mark = {"run": "◐", "ok": "✔", "skip": "–", "bad": "✘"}[state]
        col = {"run": NAVY, "ok": GREEN, "skip": GREY, "bad": RED}[state]
        self.step_lbl[i].config(text=f"{mark}  {STEPS[i]}", foreground=col)

    def logline(self, s):
        self.log.insert("end", s.rstrip("\n") + "\n"); self.log.see("end")

    # ------------------------------------------------------------------ chay
    def start(self):
        if self.busy:
            return
        if not self.sel:
            messagebox.showinfo("Chưa chọn ảnh", "Hãy bấm chọn một ảnh ở thư viện bên trái."); return
        if self.mode.get() == "rtl" and (not self.vsim or not os.path.isfile(os.path.join(LIB, "_info"))):
            messagebox.showwarning("Thiếu ModelSim", "Chưa sẵn sàng chạy ModelSim (xem nhật ký)."); return
        self.busy = True; self.btn.state(["disabled"]); self.t0 = time.time()
        self.reset_steps(); self.set_step(0, "ok"); self.set_step(1, "ok")
        self.log.delete("1.0", "end")
        self.kill_vsim()
        args = (self.sel, self.x.copy(), self.mode.get(), self.show_ms.get())
        threading.Thread(target=self.worker, args=args, daemon=True).start()

    def worker(self, path, x, mode, show_ms):
        q = self.q
        try:
            if self.tfl is None:
                q.put(("status", "Đang nạp mô hình TFLite…"))
                self.tfl = TFLiteRef()
            q.put(("step", 2, "run")); q.put(("status", "TFLite đang tính đáp án…"))
            l_ref = self.tfl.logits(x)
            if mode == "tfl":
                q.put(("step", 2, "ok"))
                for i in (3, 4, 5):
                    q.put(("step", i, "skip"))
                q.put(("done", dict(mode="tfl", ref=l_ref, npu=None))); return
            # ---- dong goi npu_images.txt cho anh nay (cung code voi tai lieu)
            os.makedirs(RUN_DIR, exist_ok=True)
            q.put(("status", "Đóng gói npu_images.txt (ảnh + 220.928 byte trọng số + tham số + 29 descriptor)…"))
            gen.OUT = os.path.join(RUN_DIR, "npu_images.txt")
            old = sys.argv; sys.argv = ["gen_npu_images.py", "--image", path]
            buf = io.StringIO()
            try:
                with contextlib.redirect_stdout(buf):
                    gen.main()
            finally:
                sys.argv = old
            q.put(("log", buf.getvalue())); q.put(("step", 2, "ok"))
            # ---- ModelSim
            log = os.path.join(RUN_DIR, "run.log")
            if os.path.exists(log):
                os.remove(log)
            cmd = [self.vsim, "-lib", LIB, "-l", log, "-wlfdeleteonquit",
                   "-wlf", os.path.join(RUN_DIR, f"run_{int(time.time())}.wlf")]
            if show_ms:
                do = os.path.join(RUN_DIR, "demo.do")
                with open(do, "w") as f:
                    f.write("onerror {resume}\nonbreak {resume}\n")
                    f.write("configure wave -namecolwidth 230 -valuecolwidth 90 -timelineunits ns -signalnamewidth 1\n")
                    for opt, sig in WAVES:
                        f.write(f"add wave -noupdate {opt} {{{sig}}}\n")
                    f.write("run -all\n")
                    f.write("view wave\n")
                    f.write(f"wave zoom range {T_END_NS - 210}ns {T_END_NS + 10}ns\n")
                    f.write("echo \"=== DEMO: mo phong xong, xem dang song lop FC ===\"\n")
                cmd += ["-onfinish", "stop", "tb_npu_top", "-do", do]
            else:
                cmd += ["-c", "tb_npu_top", "-do", "run -all; quit -f"]
            q.put(("step", 3, "run")); q.put(("status", "ModelSim đang khởi động…"))
            self.proc = subprocess.Popen(cmd, cwd=RUN_DIR, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                         stderr=subprocess.DEVNULL,
                                         creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0) if not show_ms else 0)
            if show_ms:
                threading.Thread(target=self.watch_window, args=(self.proc.pid,), daemon=True).start()
            self.follow_log(log, l_ref)
        except Exception as e:                                       # noqa: BLE001
            q.put(("error", f"{type(e).__name__}: {e}"))

    def watch_window(self, pid):
        """Cho cua so ModelSim hien ra roi dua no len truoc (de xem transcript chay tung lop)."""
        for _ in range(240):
            time.sleep(0.5)
            if self.proc is None or self.proc.pid != pid or self.proc.poll() is not None:
                return
            h = find_window(pid, "ModelSim")      # cua so chinh (co transcript)
            if h:
                self.ms_hwnd = h
                self.q.put(("ms_win", h)); show_window(h, True); return

    def follow_log(self, log, l_ref):
        q = self.q; pos = 0; t_start = time.time(); res = dict(mode="rtl", ref=l_ref, npu=None, rows=[])
        pat_l = re.compile(r"\[chu ky (\d+)\] bat dau lop (\d+) \((\w+)\)")
        pat_r = re.compile(r"^#\s+(\d+)\s+(\w+)\s+(\d+)\s+(\d+)\s+(\d+)\s*$")
        while True:
            if time.time() - t_start > 1800:
                q.put(("error", "Quá 30 phút chưa xong.")); return
            if os.path.exists(log):
                with open(log, encoding="utf-8", errors="replace") as f:
                    f.seek(pos); chunk = f.read(); pos = f.tell()
                for line in chunk.splitlines():
                    if line.startswith("# Loading") or not line.strip():
                        continue
                    q.put(("log", line))
                    if "Da nap" in line:
                        q.put(("step", 3, "ok")); q.put(("step", 4, "run"))
                    m = pat_l.search(line)
                    if m:
                        q.put(("layer", int(m[2]), m[3], int(m[1])))
                    m = pat_r.match(line)
                    if m:
                        res["rows"].append([int(m[1]), m[2], int(m[3]), int(m[4]), int(m[5])])
                    m = re.search(r"Toan mang: (\d+) chu ky", line)
                    if m:
                        res["cyc"] = int(m[1]); q.put(("step", 4, "ok")); q.put(("step", 5, "run"))
                    m = re.search(r"Logit FC: RTL \((-?\d+), (-?\d+)\)\s+TFLite \((-?\d+), (-?\d+)\)", line)
                    if m:
                        res["npu"] = (int(m[1]), int(m[2])); res["ref_file"] = (int(m[3]), int(m[4]))
                    if "ALL TESTS PASSED" in line:
                        res["pass"] = True
                    m = re.search(r"(\d+) ERROR\(S\)", line)
                    if m:
                        res["pass"] = False; res["nerr"] = int(m[1])
                    if "$finish" in line or "TREO" in line or "Fatal" in line:
                        if "pass" not in res:
                            res["pass"] = False
                        q.put(("done", res)); return
            if self.proc is not None and self.proc.poll() is not None and "pass" not in res:
                time.sleep(0.5)
                if self.proc.poll() is not None and not os.path.exists(log):
                    q.put(("error", "ModelSim đã thoát mà không có log.")); return
            time.sleep(0.3)

    # ------------------------------------------------------------------ cap nhat giao dien (luong chinh)
    def _poll(self):
        try:
            while True:
                m = self.q.get_nowait()
                k = m[0]
                if k == "status":
                    self.lbl_status.config(text=m[1])
                elif k == "step":
                    self.set_step(m[1], m[2])
                elif k == "log":
                    self.logline(m[1])
                elif k == "layer":
                    self.pb["value"] = m[1] + 1
                    self.lbl_status.config(text=f"NPU đang chạy lớp {m[1] + 1}/{N_LAYERS}: {m[2]}  (chu kỳ {nf(m[3])})")
                elif k == "ms_win":
                    self.btn_ms.state(["!disabled"])
                    self.logline("[demo] Đã mở cửa sổ ModelSim: transcript in tiến độ từng lớp; xong sẽ hiện dạng sóng lớp FC.")
                elif k == "done":
                    self.finish(m[1])
                    if m[1].get("mode") == "rtl" and self.ms_hwnd:
                        self.root.after(1500, self.show_ms_window)      # cho thay dang song lop FC
                        self.root.after(7000, self.bring_demo_front)
                elif k == "error":
                    self.busy = False; self.btn.state(["!disabled"])
                    self.lbl_status.config(text="Lỗi: " + m[1], foreground=RED); self.logline("[LỖI] " + m[1])
        except queue.Empty:
            pass
        if self.busy and self.t0:
            el = time.time() - self.t0
            cur = self.lbl_status.cget("text").split("   ⏱")[0]
            self.lbl_status.config(text=f"{cur}   ⏱ {int(el // 60)}:{int(el % 60):02d}")
        self.root.after(200, self._poll)

    def finish(self, r):
        self.busy = False; self.btn.state(["!disabled"])
        l_ref = r["ref"]
        self.res["tfl"].config(text=f"({l_ref[0]}, {l_ref[1]})")
        if r["mode"] == "tfl":
            l0, l1 = l_ref
            self.res["npu"].config(text="(không chạy NPU)", foreground=GREY)
            self.res["cmp"].config(text="—"); self.res["cyc"].config(text="—")
        else:
            if r.get("npu") is None:
                self.lbl_status.config(text="ModelSim kết thúc nhưng không đọc được logit (xem nhật ký).", foreground=RED)
                for i in (4, 5):
                    self.set_step(i, "bad")
                return
            l0, l1 = r["npu"]
            ok = r.get("pass") and r["npu"] == l_ref
            nbytes = sum(x[2] for x in r["rows"]); nbad = sum(x[4] for x in r["rows"])
            self.res["npu"].config(text=f"({l0}, {l1})")
            self.res["cmp"].config(text=(f"PASS — {len(r['rows'])}/{N_LAYERS} lớp, {nf(nbytes)} byte, lệch {nbad}"
                                         if ok else f"FAIL — lệch {nbad} byte"), foreground=GREEN if ok else RED)
            cyc = r.get("cyc", 0)
            self.res["cyc"].config(text=f"{nf(cyc)} chu kỳ ≈ {nf(cyc / 50000, 2)} ms ở 50 MHz")
            self.pb["value"] = N_LAYERS
            self.set_step(4, "ok"); self.set_step(5, "ok" if ok else "bad")
        person = l1 > l0
        self.lbl_verdict.config(text="CÓ NGƯỜI" if person else "KHÔNG CÓ NGƯỜI", fg=GREEN if person else NAVY)
        self.res["p"].config(text=f"{nf(self.tfl.prob(l0, l1) * 100, 1)} %   (softmax của 2 logit; logit[1] {'>' if person else '<'} logit[0])")
        lab = self.labels.get(os.path.basename(self.sel))
        if lab is not None:
            self.res["lab"].config(text=("1 = có người" if lab else "0 = không có người") +
                                   ("  → mô hình ĐÚNG" if (lab == 1) == person else "  → mô hình SAI"),
                                   foreground=GREEN if (lab == 1) == person else RED)
        el = time.time() - self.t0
        self.lbl_status.config(text=f"Xong sau {int(el // 60)}:{int(el % 60):02d}."
                               + ("  Cửa sổ ModelSim vẫn mở để xem dạng sóng." if r["mode"] == "rtl" and self.show_ms.get() else ""),
                               foreground=NAVY)

    def show_ms_window(self, wave_too=True):
        if self.ms_hwnd and self.proc is not None and self.proc.poll() is None:
            show_window(self.ms_hwnd, True)
            hw = find_window(self.proc.pid, "Wave") if wave_too else None
            if hw:
                show_window(hw, True)                 # cua so song (neu tach rieng) len tren cung
        else:
            self.btn_ms.state(["disabled"])

    def bring_demo_front(self):
        self.root.deiconify(); self.root.lift()
        self.root.attributes("-topmost", True); self.root.after(300, lambda: self.root.attributes("-topmost", False))
        self.root.focus_force()

    # ------------------------------------------------------------------ don dep
    def kill_vsim(self):
        """Chi dong tien trinh ModelSim do chinh demo nay mo."""
        p = self.proc
        if p is not None and p.poll() is None:
            subprocess.run(["taskkill", "/PID", str(p.pid), "/T", "/F"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        self.proc = None; self.ms_hwnd = None
        try:
            self.btn_ms.state(["disabled"])
        except tk.TclError:
            pass

    def on_close(self):
        if self.busy and not messagebox.askyesno("Đang chạy", "NPU đang chạy. Thoát và dừng ModelSim?"):
            return
        if self.busy:
            self.kill_vsim()
        self.root.destroy()


if __name__ == "__main__":
    try:
        from ctypes import windll
        windll.shcore.SetProcessDpiAwareness(1)
    except Exception:                                                # noqa: BLE001
        pass
    root = tk.Tk()
    App(root)
    root.mainloop()
