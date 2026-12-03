<#
  Ollama_Teshis.ps1  -  SADECE OKUR / OLCER. Hicbir ayari degistirmez, hicbir seyi silmez, kapatmaz.
  (Tek istisna: benchmark icin Ollama'ya kucuk test istekleri gonderir.)

  Calistirma (normal):
    powershell -ExecutionPolicy Bypass -File "<bu dosyanin yolu>\Ollama_Teshis.ps1"

  Secenekler:
    -BenchmarkYok   : sadece sistem bilgisi topla, modele test istegi gonderme
    -Uzun           : ek olarak ~4800 token'lik uzun prompt testi (yavassa dakikalar surebilir)
    -OzetTesti      : uygulamanin gercek "AI onerileri" istegini (/api/metrics/ozet) calistirir ve olcer
                      (Flask uygulamasi acik olmali; 15 dakikaya kadar surebilir; Ctrl+C ile kesebilirsin)
    -Zorla          : decode hizi cok dusuk olsa bile butun testleri calistir
    -Model "qwen2.5:7b"   -NumCtx 8192   -Aralik 4 (ornekleme saniyesi)

  ONEMLI: Testten once uygulamada hicbir AI islemi (sohbet, AI onerileri, not kaydi) calismiyor olsun.
  Cikti: <script klasoru>\teshis_raporlari\ollama_teshis_YYYYMMDD_HHMMSS.txt  (bu dosyayi gonder)
  Not: Script bilerek sadece ASCII karakter icerir (Turkce karakter/kodlama sorunu olmasin diye).
#>
param(
  [string]$Model = "qwen2.5:7b",
  [int]$NumCtx = 8192,
  [string]$OllamaUrl = "http://127.0.0.1:11434",
  [string]$AppUrl = "http://127.0.0.1:5050",
  [string]$OllamaKlasor = "C:\AI_IPEX\Ollama\portable",
  [string]$ProjeKlasoru = $PSScriptRoot,
  [int]$Aralik = 4,
  [switch]$BenchmarkYok,
  [switch]$Uzun,
  [switch]$OzetTesti,
  [switch]$Zorla
)

$ErrorActionPreference = "Continue"
$ProgressPreference = "SilentlyContinue"

# ---------- rapor dosyasi ----------
$kok = $PSScriptRoot
if (-not $kok) { $kok = [Environment]::GetFolderPath("Desktop") }
if (-not $ProjeKlasoru) { $ProjeKlasoru = $kok }
$RaporKlasoru = Join-Path $kok "teshis_raporlari"
New-Item -ItemType Directory -Force -Path $RaporKlasoru | Out-Null
$RaporDosya = Join-Path $RaporKlasoru ("ollama_teshis_{0}.txt" -f (Get-Date -Format "yyyyMMdd_HHmmss"))
$script:Satirlar = New-Object System.Collections.Generic.List[string]

function Yaz([string]$m = "") { Write-Host $m; $script:Satirlar.Add($m) }
function Baslik([string]$m) { Yaz ""; Yaz ("=" * 72); Yaz $m; Yaz ("=" * 72) }
function Guvenli([scriptblock]$sb, [string]$ad) {
  try { & $sb } catch { Yaz ("[HATA] {0}: {1}" -f $ad, $_.Exception.Message) }
}
function YazTablo($nesne) {
  $t = ($nesne | Format-Table -AutoSize | Out-String -Width 220)
  foreach ($s in ($t -split "`r?`n")) { if ($s.Trim().Length -gt 0) { Yaz $s } }
}

# ---------- anlik ornekleme (CPU / GPU / bellek) - dil bagimsiz WMI siniflari ----------
function Ornekle {
  $parca = @()
  $parca += (Get-Date -Format "HH:mm:ss")
  $olPids = @(Get-Process -Name "ollama-lib" -ErrorAction SilentlyContinue | ForEach-Object { $_.Id })
  try {
    $cpu = Get-CimInstance Win32_PerfFormattedData_PerfOS_Processor -Filter "Name='_Total'" -ErrorAction Stop
    $parca += ("CPU %{0}" -f $cpu.PercentProcessorTime)
  } catch {}
  try {
    $g = Get-CimInstance Win32_PerfFormattedData_GPUPerformanceCounters_GPUEngine -ErrorAction Stop
    $tur = @{}; $olTur = @{}
    foreach ($e in $g) {
      if ($e.Name -match 'pid_(\d+)_.*engtype_(\w+)') {
        $pidN = [int]$Matches[1]; $t = $Matches[2]; $v = [double]$e.UtilizationPercentage
        if (-not $tur.ContainsKey($t)) { $tur[$t] = 0.0 }
        $tur[$t] += $v
        if ($olPids -contains $pidN) {
          if (-not $olTur.ContainsKey($t)) { $olTur[$t] = 0.0 }
          $olTur[$t] += $v
        }
      }
    }
    $s1 = ($olTur.GetEnumerator() | Sort-Object Key | ForEach-Object { "{0}={1:N0}" -f $_.Key, $_.Value }) -join ","
    $s2 = ($tur.GetEnumerator() | Sort-Object Key | ForEach-Object { "{0}={1:N0}" -f $_.Key, $_.Value }) -join ","
    $parca += ("GPU% ollama-lib[{0}] tumu[{1}]" -f $s1, $s2)
  } catch { $parca += "GPU-sayac-yok" }
  try {
    $m = Get-CimInstance Win32_PerfFormattedData_GPUPerformanceCounters_GPUProcessMemory -ErrorAction Stop
    $ded = 0.0; $sh = 0.0
    foreach ($e in $m) {
      if ($e.Name -match 'pid_(\d+)_' -and ($olPids -contains [int]$Matches[1])) {
        $ded += [double]$e.DedicatedUsage; $sh += [double]$e.SharedUsage
      }
    }
    $parca += ("GPUbellek ollama-lib ozel={0:N0}MB paylasimli={1:N0}MB" -f ($ded / 1MB), ($sh / 1MB))
  } catch {}
  foreach ($p in $olPids) {
    try {
      $pr = Get-CimInstance Win32_PerfFormattedData_PerfProc_Process -Filter "IDProcess=$p" -ErrorAction Stop
      $parca += ("ollama-lib CPU %{0}" -f $pr.PercentProcessorTime)
    } catch {}
  }
  try {
    $clk = (Get-CimInstance Win32_Processor | Select-Object -First 1)
    $parca += ("CPU MHz {0}/{1}" -f $clk.CurrentClockSpeed, $clk.MaxClockSpeed)
  } catch {}
  try {
    $parca += ("RAMbos {0:N1}GB" -f ((Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory / 1MB))
  } catch {}
  return ($parca -join " | ")
}

# ---------- arka planda istek gonder, bu sirada ornekle ----------
$script:IsKodu = {
  param($url, $govde, $tsn)
  try {
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $r = Invoke-RestMethod -Uri $url -Method Post -ContentType "application/json; charset=utf-8" -Body ([System.Text.Encoding]::UTF8.GetBytes($govde)) -TimeoutSec $tsn
    $sw.Stop()
    [pscustomobject]@{ Ok = $true; Sn = $sw.Elapsed.TotalSeconds; R = $r }
  } catch {
    [pscustomobject]@{ Ok = $false; Hata = $_.Exception.Message }
  }
}

function IsKosturVeOrnekle([string]$govde, [string]$url, [int]$tsn) {
  $job = Start-Job -ScriptBlock $script:IsKodu -ArgumentList $url, $govde, $tsn
  $t0 = Get-Date
  $sonuc = $null
  try {
    while ($job.State -eq "Running") {
      Yaz ("   [{0,5:N0}s] {1}" -f ((Get-Date) - $t0).TotalSeconds, (Ornekle))
      Start-Sleep -Seconds $Aralik
    }
    $sonuc = Receive-Job $job -ErrorAction SilentlyContinue
  } finally {
    if ($job.State -eq "Running") { Stop-Job $job }
    Remove-Job $job -Force -ErrorAction SilentlyContinue
  }
  return ($sonuc | Select-Object -Last 1)
}

function Test-Generate([string]$ad, [string]$prompt, [int]$numPredict, [int]$tsn) {
  Yaz ""; Yaz ("--- TEST: {0}" -f $ad)
  $govde = (@{
      model = $Model; prompt = $prompt; stream = $false; keep_alive = "24h"
      options = @{ num_ctx = $NumCtx; num_predict = $numPredict; temperature = 0.2 }
    } | ConvertTo-Json -Depth 5 -Compress)
  $s = IsKosturVeOrnekle $govde ("{0}/api/generate" -f $OllamaUrl) $tsn
  if (-not $s) { Yaz "[HATA] sonuc alinamadi"; return $null }
  if (-not $s.Ok) { Yaz ("[HATA] {0}" -f $s.Hata); return $null }
  $r = $s.R
  $peSn = [double]$r.prompt_eval_duration / 1e9
  $evSn = [double]$r.eval_duration / 1e9
  $peHiz = 0.0; if ($peSn -gt 0) { $peHiz = [double]$r.prompt_eval_count / $peSn }
  $evHiz = 0.0; if ($evSn -gt 0) { $evHiz = [double]$r.eval_count / $evSn }
  Yaz ("Duvar saati          : {0:N1} sn" -f $s.Sn)
  Yaz ("Model yukleme        : {0:N2} sn   (0'a yakin olmali; buyukse model yeniden yuklendi)" -f ([double]$r.load_duration / 1e9))
  Yaz ("Prompt (girdi) isleme: {0} token, {1:N2} sn  ->  {2:N1} token/sn" -f $r.prompt_eval_count, $peSn, $peHiz)
  Yaz ("Uretim (cikti)       : {0} token, {1:N2} sn  ->  {2:N1} token/sn" -f $r.eval_count, $evSn, $evHiz)
  return [pscustomobject]@{ PeHiz = $peHiz; EvHiz = $evHiz }
}

# =====================================================================
try {

Baslik "0) BILGI"
Yaz ("Script          : Ollama_Teshis.ps1")
Yaz ("Rapor dosyasi   : {0}" -f $RaporDosya)
Yaz ("Model / num_ctx : {0} / {1}" -f $Model, $NumCtx)
Yaz ("PowerShell      : {0}" -f $PSVersionTable.PSVersion)

# ---------------------------------------------------------------- 1
Baslik "1) SISTEM"
Guvenli {
  $os = Get-CimInstance Win32_OperatingSystem
  $cs = Get-CimInstance Win32_ComputerSystem
  $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
  Yaz ("Tarih/Saat                 : {0}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"))
  Yaz ("Windows                    : {0} (build {1})" -f $os.Caption, $os.BuildNumber)
  Yaz ("Son acilis                 : {0}" -f $os.LastBootUpTime)
  Yaz ("CPU                        : {0}" -f $cpu.Name)
  Yaz ("CPU MHz (simdi / maks)     : {0} / {1}" -f $cpu.CurrentClockSpeed, $cpu.MaxClockSpeed)
  Yaz ("RAM toplam GB              : {0:N1}" -f ($cs.TotalPhysicalMemory / 1GB))
  Yaz ("RAM bos GB                 : {0:N1}" -f ($os.FreePhysicalMemory / 1MB))
  Yaz ("Sayfa dosyasi bos MB       : {0:N0}" -f ($os.FreeSpaceInPagingFiles / 1024))
} "sistem"
Guvenli {
  YazTablo (Get-CimInstance Win32_LogicalDisk -Filter "DriveType=3" |
      Select-Object DeviceID, @{n = "Bos_GB"; e = { [math]::Round($_.FreeSpace / 1GB, 1) } }, @{n = "Toplam_GB"; e = { [math]::Round($_.Size / 1GB, 1) } })
} "disk"

# ---------------------------------------------------------------- 2
Baslik "2) GUC / PIL (CPU-GPU hizini dogrudan etkiler)"
Guvenli {
  Add-Type -AssemblyName System.Windows.Forms
  $pw = [System.Windows.Forms.SystemInformation]::PowerStatus
  Yaz ("Sebeke (prize) durumu : {0}" -f $pw.PowerLineStatus)
  Yaz ("Pil seviyesi          : %{0:N0}" -f ($pw.BatteryLifePercent * 100))
} "guc durumu"
Guvenli { foreach ($s in @(powercfg /getactivescheme)) { Yaz ("Aktif guc plani: {0}" -f $s) } } "powercfg"
Yaz "(Elle not et: Ayarlar > Sistem > Guc ve pil > 'Guc modu' = ?  Prize takili mi? Fan sesi/sicaklik yuksek mi?)"

# ---------------------------------------------------------------- 3
Baslik "3) EKRAN KARTI SURUCUSU ve SON WINDOWS GUNCELLEMELERI"
Guvenli {
  YazTablo (Get-CimInstance Win32_PnPSignedDriver | Where-Object { $_.DeviceClass -eq "DISPLAY" } |
      Select-Object DeviceName, DriverVersion, DriverDate, Manufacturer)
} "surucu"
Guvenli {
  YazTablo (Get-HotFix | Sort-Object InstalledOn -Descending | Select-Object -First 6 HotFixID, InstalledOn, Description)
} "hotfix"

# ---------------------------------------------------------------- 4
Baslik "4) OLLAMA / PYTHON SURECLERI  (hangi ollama.exe cevap veriyor?)"
Guvenli {
  $ps = Get-CimInstance Win32_Process | Where-Object { $_.Name -match "^ollama" }
  if (-not $ps) { Yaz "[UYARI] Calisan ollama sureci bulunamadi." }
  foreach ($p in $ps) {
    Yaz ("PID {0,-6} {1,-18} RAM {2,7:N0} MB" -f $p.ProcessId, $p.Name, ($p.WorkingSetSize / 1MB))
    Yaz ("      Yol  : {0}" -f $p.ExecutablePath)
    Yaz ("      Komut: {0}" -f $p.CommandLine)
    if ($p.ExecutablePath -and ($p.ExecutablePath -notlike "*AI_IPEX*") -and ($p.Name -notmatch "app")) {
      Yaz "      [UYARI] Bu surec IPEX klasorunun DISINDA. Normal Ollama olabilir (GPU yerine CPU kullanabilir)."
    }
    if ($p.Name -match "app") { Yaz "      [UYARI] 'ollama app' (normal Ollama tepsi uygulamasi) calisiyor; IPEX ile cakisabilir." }
  }
} "ollama surecleri"
Guvenli {
  $bag = Get-NetTCPConnection -LocalPort 11434 -State Listen -ErrorAction Stop
  foreach ($b in $bag) {
    $pr = Get-CimInstance Win32_Process -Filter ("ProcessId={0}" -f $b.OwningProcess)
    Yaz ("11434 portunu dinleyen: PID {0} -> {1}" -f $b.OwningProcess, $pr.ExecutablePath)
  }
} "port 11434"
Guvenli {
  $py = Get-CimInstance Win32_Process -Filter "Name='python.exe' OR Name='pythonw.exe'"
  if (-not $py) { Yaz "Calisan python sureci yok (Flask uygulamasi kapali olabilir)." }
  foreach ($p in $py) {
    Yaz ("python PID {0,-6} RAM {1,6:N0} MB  {2}" -f $p.ProcessId, ($p.WorkingSetSize / 1MB), $p.CommandLine)
  }
  if (@($py | Where-Object { $_.CommandLine -match "app.py" }).Count -gt 1) {
    Yaz "[UYARI] Birden fazla app.py calisiyor olabilir (iki uygulama ayni Ollama'ya istek atar)."
  }
} "python surecleri"
Guvenli {
  Yaz "-- En cok CPU kullanan 8 surec (anlik):"
  YazTablo (Get-CimInstance Win32_PerfFormattedData_PerfProc_Process |
      Where-Object { $_.Name -ne "_Total" -and $_.Name -ne "Idle" } |
      Sort-Object PercentProcessorTime -Descending | Select-Object -First 8 Name, IDProcess, PercentProcessorTime)
  Yaz "-- En cok RAM kullanan 10 surec:"
  YazTablo (Get-Process | Sort-Object WorkingSet64 -Descending | Select-Object -First 10 Name, Id, @{n = "RAM_MB"; e = { [math]::Round($_.WorkingSet64 / 1MB) } })
} "en cok kaynak kullananlar"

# ---------------------------------------------------------------- 5
Baslik "5) ORTAM DEGISKENLERI (kalici) ve PROXY"
Guvenli {
  foreach ($hedef in @("User", "Machine")) {
    $d = [Environment]::GetEnvironmentVariables([System.EnvironmentVariableTarget]$hedef)
    foreach ($k in ($d.Keys | Sort-Object)) {
      if ($k -match "^(OLLAMA|IPEX|SYCL|ONEAPI|ZES|GGML|NO_PROXY|HTTP_PROXY|HTTPS_PROXY|ALL_PROXY)") {
        Yaz ("[{0}] {1} = {2}" -f $hedef, $k, $d[$k])
      }
    }
  }
  Yaz "(Liste bossa: kalici OLLAMA/IPEX degiskeni yok; ayarlar sadece Ollama_Start.bat icinde.)"
} "ortam degiskenleri"
Guvenli {
  $ie = Get-ItemProperty "HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings"
  Yaz ("Windows proxy: ProxyEnable={0} ProxyServer={1} ProxyOverride={2} AutoConfigURL={3}" -f $ie.ProxyEnable, $ie.ProxyServer, $ie.ProxyOverride, $ie.AutoConfigURL)
} "proxy"

# ---------------------------------------------------------------- 6
Baslik "6) OLLAMA DOSYALARI ve SURUMU"
Guvenli {
  if (Test-Path $OllamaKlasor) {
    YazTablo (Get-ChildItem -Path $OllamaKlasor -Filter *.exe | Select-Object Name, Length, LastWriteTime, @{n = "Surum"; e = { $_.VersionInfo.ProductVersion } })
  } else { Yaz ("[UYARI] Klasor yok: {0}" -f $OllamaKlasor) }
} "ollama dosyalari"
Guvenli {
  $v = Invoke-RestMethod -Uri ("{0}/api/version" -f $OllamaUrl) -TimeoutSec 5
  Yaz ("Ollama API surumu: {0}" -f $v.version)
} "api/version"

# ---------------------------------------------------------------- 7
Baslik "7) OLLAMA API: yuklu modeller (ps) ve indirilmis modeller (tags)"
Guvenli {
  $ps = Invoke-RestMethod -Uri ("{0}/api/ps" -f $OllamaUrl) -TimeoutSec 5
  if (-not $ps.models -or @($ps.models).Count -eq 0) { Yaz "Bellekte yuklu model yok." }
  else {
    YazTablo ($ps.models | Select-Object name, @{n = "size_MB"; e = { [math]::Round($_.size / 1MB) } }, @{n = "vram_MB"; e = { [math]::Round($_.size_vram / 1MB) } }, expires_at, context_length)
    Yaz "(NOT: IPEX surumunde vram_MB=0 gorunebilir; GPU'nun gercekten kullanildigi bolum 9'daki GPU % sayaclarindan anlasilir.)"
  }
} "api/ps"
Guvenli {
  $t = Invoke-RestMethod -Uri ("{0}/api/tags" -f $OllamaUrl) -TimeoutSec 5
  YazTablo ($t.models | Select-Object name, @{n = "GB"; e = { [math]::Round($_.size / 1GB, 2) } }, modified_at)
} "api/tags"
Guvenli {
  $r = Invoke-WebRequest -Uri ("{0}/api/ollama/durum" -f $AppUrl) -UseBasicParsing -TimeoutSec 5
  Yaz ("Flask uygulamasi /api/ollama/durum: {0}" -f $r.Content)
} "flask durum"

# ---------------------------------------------------------------- 8
Baslik "8) PROJE VERISI (prompt boyutunu belirleyen veri buyuklugu)"
Guvenli {
  $py = Get-Command python -ErrorAction SilentlyContinue
  if (-not $py) { Yaz "python PATH'te yok, atlandi."; return }
  if (-not (Test-Path (Join-Path $ProjeKlasoru "config.py"))) { Yaz ("config.py bulunamadi: {0} (script'i proje klasorune koy veya -ProjeKlasoru ver)" -f $ProjeKlasoru); return }
  $tmp = Join-Path $env:TEMP "ollama_teshis_db.py"
  $kod = @"
import sys, sqlite3
sys.path.insert(0, r'$ProjeKlasoru')
import config
c = sqlite3.connect(str(config.ADAY_DB))
def q(s):
    return c.execute(s).fetchone()[0]
print('DB dosyasi          :', config.ADAY_DB)
print('adaylar (satir)     :', q('select count(*) from adaylar'))
print('aday_olaylari       :', q('select count(*) from aday_olaylari'))
print('olay_metni toplam   :', q('select coalesce(sum(length(olay_metni)),0) from aday_olaylari'), 'karakter')
print('olay_metni ortalama :', round(q('select coalesce(avg(length(olay_metni)),0) from aday_olaylari'), 1), 'karakter')
print('en uzun olay_metni  :', q('select coalesce(max(length(olay_metni)),0) from aday_olaylari'), 'karakter')
"@
  [System.IO.File]::WriteAllText($tmp, $kod, (New-Object System.Text.UTF8Encoding($false)))
  Push-Location $ProjeKlasoru
  try { foreach ($s in @(& python $tmp 2>&1)) { Yaz ([string]$s) } } finally { Pop-Location; Remove-Item $tmp -ErrorAction SilentlyContinue }
} "proje verisi"
Guvenli {
  $dbler = Get-ChildItem -Path $ProjeKlasoru -Recurse -Include *.db -ErrorAction SilentlyContinue | Select-Object -First 6
  YazTablo ($dbler | Select-Object FullName, @{n = "KB"; e = { [math]::Round($_.Length / 1KB) } }, LastWriteTime)
} "db dosyalari"

# ---------------------------------------------------------------- 9
Baslik "9) OLCUM: modelin gercek hizi (benchmark)"
Yaz ("Bosta ornek: {0}" -f (Ornekle))
if ($BenchmarkYok) {
  Yaz "-BenchmarkYok verildi, test atlandi."
} else {
  $nonce = [guid]::NewGuid().ToString("N").Substring(0, 8)
  $cumle = "Aday ile gorusme yapildi, linkedin uzerinden davet gonderildi ve randevu icin uygun gun soruldu. "

  $p1 = "[id:$nonce] Turkiye'deki dort mevsimi yaklasik 150 kelimeyle anlat."
  $t1 = Test-Generate "T1 kisa prompt, ~100 token uretim (decode hizi)" $p1 100 400

  $devam = $true
  if ($t1 -and ($t1.EvHiz -lt 2.0) -and (-not $Zorla)) {
    Yaz ""
    Yaz "[UYARI] Decode hizi 2 token/sn altinda. Uzun testler atlandi (-Zorla ile zorlayabilirsin)."
    $devam = $false
  }
  if (-not $t1) { $devam = $false }

  if ($devam) {
    $p2 = "[id:$nonce-b] " + ($cumle * 25) + "`nYukaridaki metni tek cumleyle ozetle."
    $t2 = Test-Generate "T2 orta prompt (~1200 token) + 40 token uretim (prefill hizi)" $p2 40 900
  }
  if ($devam -and $Uzun) {
    $p3 = "[id:$nonce-c] " + ($cumle * 100) + "`nYukaridaki metni tek cumleyle ozetle."
    $t3 = Test-Generate "T3 uzun prompt (~4800 token) + 40 token uretim" $p3 40 1800
  }
  Yaz ""
  Yaz "Bitiste ornek: $(Ornekle)"
}

# ---------------------------------------------------------------- 10
if ($OzetTesti) {
  Baslik "10) GERCEK SENARYO: AI onerileri  (POST /api/metrics/ozet)"
  Yaz "Baslatiliyor. 15 dakikaya kadar surebilir; her ornekleme satiri GPU/CPU durumunu gosterir."
  $s = IsKosturVeOrnekle "{}" ("{0}/api/metrics/ozet" -f $AppUrl) 1800
  if (-not $s) { Yaz "[HATA] sonuc alinamadi" }
  elseif (-not $s.Ok) { Yaz ("[HATA] {0}" -f $s.Hata) }
  else {
    Yaz ("AI onerileri toplam sure: {0:N1} sn" -f $s.Sn)
    $o = $s.R.ozet
    if ($o) { Yaz ("Yanit uzunlugu: {0} karakter" -f ([string]$o).Length) }
  }
  Yaz "(Ollama konsolundaki 'POST /api/chat' satirindaki sure ile karsilastir; Flask konsolundaki 'ilk token: X sn' satirini da not et.)"
}

} finally {
  Baslik "BITTI"
  Yaz ("Rapor: {0}" -f $RaporDosya)
  try {
    [System.IO.File]::WriteAllLines($RaporDosya, $script:Satirlar.ToArray(), (New-Object System.Text.UTF8Encoding($true)))
    Write-Host ""
    Write-Host ("Rapor kaydedildi -> {0}" -f $RaporDosya) -ForegroundColor Green
    Write-Host "Bu dosyayi bana gonder. Ayrica Flask (app.py) konsolundaki 'ilk token: X sn' satirlarini da yapistir."
  } catch { Write-Host ("Rapor yazilamadi: {0}" -f $_.Exception.Message) -ForegroundColor Red }
}
