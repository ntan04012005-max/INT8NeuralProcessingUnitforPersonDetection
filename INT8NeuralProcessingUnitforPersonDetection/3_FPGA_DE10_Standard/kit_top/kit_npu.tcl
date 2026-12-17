# kit_npu.tcl -- chay trong System Console (Quartus): nap du lieu vao NPU tren kit DE10-Standard qua
#                JTAG-to-Avalon Master, bat start, doi done, doc thanh ghi ket qua.
# Dung qua kit_run.py (tao file lenh va goi):
#   system-console --cli --script=kit_npu.tcl <file_lenh>
# File lenh (moi dong):
#   W <dia_chi_byte_hex> <gia_tri_hex> <gia_tri_hex> ...   ghi cac tu 32 bit LIEN TIEP tu dia chi do
#   RUN <so_lop>                                           bat start, doi STATUS.done
#   END
# In ra cac dong "KQ <ten> <gia tri>" de kit_run.py doc.

set REG 0x400000
proc reg_addr {i} { global REG; return [format 0x%X [expr {$REG + 4 * $i}]] }

set f [lindex $argv 0]
set paths [get_service_paths master]
if {[llength $paths] == 0} { puts "KQ LOI khong_tim_thay_JTAG_master(kit_chua_noi_hoac_chua_nap_sof)"; exit 1 }
set m [lindex $paths 0]
foreach p $paths { if {[string match "*jtag*" $p] || [string match "*master_0*" $p]} { set m $p } }
open_service master $m

set id [master_read_32 $m [reg_addr 0] 1]
puts "KQ ID $id"
if {$id != 0x4E505531} { puts "KQ LOI ID_sai(sof_khong_phai_NPU)"; close_service master $m; exit 1 }

set t0 [clock milliseconds]
set nw 0
set fh [open $f r]
while {[gets $fh line] >= 0} {
    set w [split [string trim $line]]
    switch -- [lindex $w 0] {
        W {
            set a [lindex $w 1]
            set vals {}
            foreach v [lrange $w 2 end] { lappend vals 0x$v }
            master_write_32 $m 0x$a $vals
            incr nw [llength $vals]
        }
        RUN {
            puts "KQ NAP_TU $nw"
            puts "KQ NAP_MS [expr {[clock milliseconds] - $t0}]"
            set n [lindex $w 1]
            master_write_32 $m [reg_addr 1] [format 0x%X [expr {($n << 8) | 1}]]
            set tries 0
            while {1} {
                set st [master_read_32 $m [reg_addr 2] 1]
                if {$st & 2} break
                incr tries
                if {$tries > 2000} { puts "KQ LOI het_gio_cho_done(STATUS=$st)"; break }
                after 1
            }
            foreach {i name} {3 CYCLES 4 CHK_SUM 5 CHK_ADDR 6 NBYTES 7 LOGITS 8 PF_BEATS 9 PF_ACTIVE 10 PF_STALL 11 PF_BYPASS} {
                puts "KQ $name [master_read_32 $m [reg_addr $i] 1]"
            }
        }
        END { break }
    }
}
close $fh
close_service master $m
puts "KQ XONG 1"
