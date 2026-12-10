import io

P = 'fpga/jtag/_board_run.ps1'
s = io.open(P, encoding='utf-8').read()

start = s.find('function Test-LoadOk()')
end = s.find('}', s.find('return $true', start)) + 1
assert 0 < start < end, 'gate function not found'

new_fn = '''function Test-LoadOk() {
    $E = @{ 0 = 10396224; 1 = 24883200; 2 = 9600000; 3 = 2400000; 4 = 1440000 }
    $t = $sb.ToString()
    $ch = ($t -split "`n" | Where-Object { $_ -match '\\[udp\\] ch0=' } | Select-Object -Last 1)
    if (-not $ch) { Write-Host '[gate] no ch summary line'; return $false }
    Write-Host ("[gate] " + $ch.Trim())
    foreach ($m in [regex]::Matches($ch, 'ch(\\d)=(\\d+)')) {
        $i = [int]$m.Groups[1].Value
        $v = [long]$m.Groups[2].Value
        if ($E[$i] -ne $v) {
            Write-Host ("[gate] ch{0}: {1} != {2} (short {3} B)" -f $i, $v, $E[$i], ($E[$i] - $v))
            return $false
        }
    }
    return $true
}'''

s = s[:start] + new_fn + s[end:]
io.open(P, 'w', encoding='utf-8', newline='\n').write(s)
print('gate function rewritten cleanly')
