# 探查 Vivado 2022.2 有哪些 BD 复制/另存类命令
puts "=== info commands 匹配 bd_design ==="
foreach c [info commands *bd_design*] { puts "  $c" }

puts "=== info commands 匹配 save_bd ==="
foreach c [info commands save_bd*] { puts "  $c" }

puts "=== info commands 匹配 copy_bd ==="
foreach c [info commands copy_bd*] { puts "  $c" }

puts "=== help save_bd_design_as（若存在）==="
if {[catch {help save_bd_design_as} e]} { puts "  不存在：$e" } else { puts $e }

puts "=== help create_bd_design ==="
if {[catch {help create_bd_design} e2]} { puts "  失败：$e2" } else { puts $e2 }

puts "=== PROBE_DONE ==="
exit 0
