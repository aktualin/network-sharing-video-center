# Catat CPU, RAM, dan GPU (bila tersedia) proses server tiap 2 detik ke CSV.
# Pemakaian (PowerShell, saat media_server berjalan):
#   powershell -ExecutionPolicy Bypass -File tools\perf_snapshot.ps1 -Label "I3-grid2x2" -Seconds 120
param(
  [string]$Process = "media_server",
  [string]$Label = "uji",
  [int]$Seconds = 120,
  [string]$Out = "perf-$Label-$(Get-Date -Format yyyyMMdd-HHmmss).csv"
)

$cores = (Get-CimInstance Win32_ComputerSystem).NumberOfLogicalProcessors
"waktu,label,cpu_persen,ram_mb,gpu_persen" | Out-File -Encoding utf8 $Out
$end = (Get-Date).AddSeconds($Seconds)
while ((Get-Date) -lt $end) {
  $p = Get-Process -Name $Process -ErrorAction SilentlyContinue | Select-Object -First 1
  if (-not $p) { Write-Warning "Proses $Process tidak ditemukan"; Start-Sleep 2; continue }
  $cpu = (Get-Counter "\Process($Process)\% Processor Time" -ErrorAction SilentlyContinue).CounterSamples.CookedValue / $cores
  $ram = [math]::Round($p.WorkingSet64 / 1MB)
  $gpu = ""
  try {
    $gpu = [math]::Round(((Get-Counter "\GPU Engine(pid_$($p.Id)*engtype_3D)\Utilization Percentage" -ErrorAction Stop).CounterSamples | Measure-Object CookedValue -Sum).Sum, 1)
  } catch { }
  "$(Get-Date -Format HH:mm:ss),$Label,$([math]::Round($cpu,1)),$ram,$gpu" | Out-File -Append -Encoding utf8 $Out
  Start-Sleep 2
}
Write-Host "Selesai: $Out"
