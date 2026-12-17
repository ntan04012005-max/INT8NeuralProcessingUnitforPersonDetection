# Golden model (bit-exact, integer-only)

`golden_model.py` là mô hình tham chiếu số nguyên cho khối NPU ở Hình 1 (mảng PE +
epilogue requantization). Kết quả khớp từng bit, kể cả khi số kênh không chia hết
cho số PE.

```
pip install numpy
python test_golden_model.py                  # 100 check, phải in "ALL CHECKS PASSED"

pip install tflite                           # chỉ cần cho lệnh dưới
python run_tflite_model.py vww_96_int8.tflite   # chạy nguyên mạng VWW thật
```

`vww_96_int8.tflite` lấy từ `mlcommons/tiny`, thư mục
`benchmark/training/visual_wake_words/trained_models/`.

Mọi check đều so với reference **độc lập**: thuật toán gốc chép lại bằng Python int,
vòng lặp convolution trực tiếp, hoặc mô hình float. Không có check nào so model với
chính nó. Mỗi check mới đều đã được mutation-test (cài lại lỗi để xem check có bắt
được không).

## Nội dung

| File / hàm | Vai trò |
|---|---|
| `conv2d_int8_tiled` | Tính psum theo đúng cách chia tile của mảng PE ở Hình 1. **Chế độ A** (conv/pointwise/FC): K = R·S·Cin chia thành ceil(K/16) tile hàng, Cout chia thành ceil(M/16) tile cột, phần dư zero-pad. **Chế độ B** (depthwise): hàng là tap R·S, cột là kênh. Truyền `trace=[]` để lấy vector psum 16×INT32 sau từng K-tile. |
| `conv2d_int8_fast` | Bản numpy nhanh, bit-exact với bản tiled. |
| `requantize` | Epilogue: +bias → ×M0 (Q0.31) → rounding shift n → +out_zp → clamp → INT8. |
| `fold_input_zero_point` | Việc của compiler: bias' = bias − in_zp·Σw. |
| `same_padding` | Padding "SAME" kiểu TFLite (top, bottom, left, right). |
| `activation_range` | act_min/act_max cho `none` / `relu` / `relu6`, tính như TFLite. |
| `avg_pool2d_int8` | AVERAGE_POOL_2D int8, chép đúng kernel tham chiếu TFLite (không qua M0/shift). |
| `run_layer` | Một lớp hoàn chỉnh int8 → int8 (`kind` = conv / depthwise / pointwise / fc). |
| `run_tflite_model.py` | Đọc file `.tflite`, chạy từng lớp qua golden model, so với mô hình float độc lập, rồi in các tham số requant mà phần cứng phải hỗ trợ. |

## Kết quả trên model thật `vww_96_int8.tflite`

31 op: CONV_2D / DEPTHWISE_CONV_2D (tất cả padding SAME, ReLU) → AVERAGE_POOL_2D 3×3 →
RESHAPE → FULLY_CONNECTED → SOFTMAX. Mọi lớp của golden model lệch **≤ 1 LSB** so với
mô hình float độc lập, và không có lớp nào tràn số. Phép so này bắt được lỗi padding
đối xứng và lỗi pad bằng 0 thay vì zero-point: cả hai lệch tới 255 LSB.

Các con số đọc thẳng từ file model:

| Thông số | Giá trị | Hệ quả cho phần cứng |
|---|---|---|
| Zero-point input của mọi lớp MAC | **−128** | Padding phải bơm **−128**, không phải 0 (xem A2). |
| Trọng số | đối xứng, dải [−127, 127], per-channel (FC per-tensor) | Tích lớn nhất 128·127. |
| Kmax | 256 (pointwise cuối, FC) | Xem mục accumulator bên dưới. |
| Hệ số nhân thực | ≤ 0,091 | Chỉ cần shift phải (A5 đúng). |
| Shift phải n (kênh còn sống) | 3 … 31 | Trường n cần 5 bit; single rounding cần shift tổng tới 62. |
| Kênh "chết" (M0 = 0) | 20 kênh | Output = out_zp. Phần cứng phải xử lý M0 = 0. |
| Bias int32 lớn nhất | ≈ 2^30 | Đường cộng bias bắt buộc 32 bit. |

## Các quyết định và giả định (chi tiết ở docstring A1–A7)

1. **A1**: activation affine theo tensor (in_zp/out_zp); weight đối xứng theo kênh.
2. **A2**: mảng PE tính Σx·w **thô**; in_zp được compiler gộp vào bias; padding điền
   **in_zp**. Model thật có in_zp = −128 ở mọi lớp. Vì vậy câu "bơm 0 khi vượt biên vì
   zero-point = 0" trong báo cáo/phản biện **không đúng với model này**. Bộ sinh địa chỉ
   hoặc line buffer phải bơm giá trị in_zp của từng lớp (một thanh ghi cấu hình).
3. **A3, đã chốt `rounding="double"`**: SRDHM + RoundingDivideByPOT của gemmlowp, giống
   kernel tham chiếu của TFLite / TFLite-Micro. File `.tflite` không tự quy định kiểu
   rounding; rounding là thuộc tính của kernel chạy nó. `"single"` rẻ hơn khi làm RTL
   nhưng lệch ±1 LSB so với reference.
4. **A4**: accumulator/bias INT32. Nếu tràn thì báo lỗi, không âm thầm wrap.
5. **A5**: hệ số nhân < 1, nên chỉ cần shift phải n ∈ [0, 31].
6. **A6**: thứ tự K khi im2col là (r, s, c). Thứ tự này chỉ ảnh hưởng tới trace. So trace
   với RTL theo khóa (oy, ox, col_tile, k_tile).
7. **A7, đã chốt `pad="same"`**: `vww_model.py` dùng `padding='same'`. Với stride 2 và
   kích thước chẵn, padding là bất đối xứng (conv1 96×96: top/left 0, bottom/right 1).

**Average pool**: model dùng `AveragePooling2D(pool_size=x.shape[1:3])`, sinh ra op
AVERAGE_POOL_2D (không phải MEAN). Kernel int8 tham chiếu
(`reference/integer_ops/pooling.h`) dùng chung tham số lượng tử hóa cho input và output,
và làm tròn **ra xa 0**: `acc > 0 ? (acc + n/2)/n : (acc − n/2)/n`. Bản uint8 trong
`reference/pooling.h` chỉ cộng n/2. Hai bản khác nhau khi tổng âm, mà với zp = −128 thì
tổng âm là trường hợp phổ biến.

## Việc còn mở

- **Softmax** (op cuối) chưa được mô phỏng; golden model dừng ở logits int8 của FC. Để
  quyết định người/không người thì argmax của logits là đủ, vì softmax đơn điệu. Nếu cần
  điểm xác suất thì softmax chạy bằng phần mềm, và đề tài yêu cầu tính phần này vào độ
  trễ đầu-cuối.
- **Độ rộng accumulator trong PE.** Đề tài chỉ cố định toán hạng INT8. Với weight trong
  [−127, 127] và Kmax = 256 thì |acc| ≤ 256·128·127 < 2^22, nên **23 bit là đủ**; 24 bit
  của `mac_unit.sv` dư 1 bit. Con số 24 bit này vốn được chọn cho KWS/ECG (comment dòng
  27, 36), không suy ra từ U01. Chỗ cộng bias thì bắt buộc INT32 vì bias ≈ 2^30. Cần chốt
  cách nối PE với thanh ghi psum ở top-level.
- **Đối chiếu bit-exact với TFLite**: máy này chưa có TensorFlow. Khi có máy cài được,
  so `run_tflite_model.py` với
  `tf.lite.Interpreter(model_path, experimental_op_resolver_type=tf.lite.experimental.OpResolverType.BUILTIN_REF)`.
  Phải dùng `BUILTIN_REF`: resolver mặc định dùng kernel tối ưu kèm delegate XNNPACK,
  và cách làm tròn của chúng có thể khác kernel tham chiếu.

Việc gộp nhóm cột (column-group folding) khi C < 16 là chuyện lập lịch phần cứng. Nó
không làm thay đổi giá trị đầu ra, nên golden model không mô phỏng.
