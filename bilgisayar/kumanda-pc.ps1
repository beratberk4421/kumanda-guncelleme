# Kumanda PC ajanı: saatten/telefondan gelen komutları dinler (port 8765, sadece doğru anahtarla).
# Ekran ve kamera görüntüsü, pano geçmişi, dosya alıp verme, durum, uygulama/site açma, medya tuşları.
$ErrorActionPreference = 'Continue'
$dir = Join-Path $env:APPDATA 'Kumanda'
$tokFile = Join-Path $dir 'anahtar.txt'
if (-not (Test-Path $tokFile)) { exit 1 }
$token = (Get-Content $tokFile -Raw).Trim()
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

$masaustu = Join-Path ([Environment]::GetFolderPath('Desktop')) 'Kumanda'
$gelen = Join-Path $masaustu 'Gelen'
$giden = Join-Path $masaustu 'Telefona'
$gitti = Join-Path $giden 'gonderildi'
New-Item -ItemType Directory -Force -Path $gelen, $giden, $gitti | Out-Null

Add-Type -ReferencedAssemblies System.Drawing, System.Windows.Forms -TypeDefinition @"
using System; using System.Drawing; using System.Drawing.Imaging; using System.IO; using System.Runtime.InteropServices; using System.Windows.Forms;
public static class KGoruntu {
  static ImageCodecInfo jpg = Array.Find(ImageCodecInfo.GetImageEncoders(), e => e.MimeType == "image/jpeg");
  public static byte[] Jpeg(Image src, int w, long q) {
    if (w <= 0 || w > src.Width) w = src.Width;
    int h = src.Height * w / src.Width;
    using (var s = new Bitmap(w, h)) {
      using (var g = Graphics.FromImage(s)) { g.InterpolationMode = System.Drawing.Drawing2D.InterpolationMode.HighQualityBilinear; g.DrawImage(src, 0, 0, w, h); }
      var p = new EncoderParameters(1); p.Param[0] = new EncoderParameter(System.Drawing.Imaging.Encoder.Quality, q);
      using (var ms = new MemoryStream()) { s.Save(ms, jpg, p); return ms.ToArray(); }
    }
  }
  public static byte[] Ekran(int w, long q) {
    var b = SystemInformation.VirtualScreen;
    using (var bmp = new Bitmap(b.Width, b.Height)) {
      using (var g = Graphics.FromImage(bmp)) g.CopyFromScreen(b.Left, b.Top, 0, 0, b.Size);
      return Jpeg(bmp, w, q);
    }
  }
}
"@

# Kamera: ffmpeg (DirectShow) arka planda çalışır, saniyede ~6 kareyi tek bir jpg dosyasına yazar.
# Ajan her istekte son kareyi okur, böylece hiçbir istek kamerayı beklerken takılmaz.
# 20 sn kimse izlemezse ffmpeg kapatılır (kamera ışığı söner).
$kam = @{ son = [DateTime]::MinValue; p = $null; w = 320; cihaz = $null; hata = ''; deneme = 0; dosya = (Join-Path $env:TEMP 'kumanda-kam.jpg') }
function FfmpegYolu {
  $c = Get-Command ffmpeg.exe -ErrorAction SilentlyContinue | Select-Object -First 1
  if ($c) { return $c.Source }
  $ara = @("$env:LOCALAPPDATA\Microsoft\WinGet\Packages", "$env:ProgramFiles\ffmpeg", "$PSScriptRoot")
  foreach ($k in $ara) { if (Test-Path $k) { $f = Get-ChildItem $k -Recurse -Filter ffmpeg.exe -ErrorAction SilentlyContinue | Select-Object -First 1; if ($f) { return $f.FullName } } }
  return $null
}
function KameraCihaz($ff) {
  $o = & $ff -hide_banner -list_devices true -f dshow -i dummy 2>&1 | Out-String
  $m = [regex]::Matches($o, '"([^"]+)"\s*\(video\)')
  if ($m.Count -gt 0) { return $m[0].Groups[1].Value }
  return $null
}
function KameraDur {
  if ($kam.p) { try { if (-not $kam.p.HasExited) { $kam.p.Kill() } } catch {}; $kam.p = $null }
  Remove-Item $kam.dosya -ErrorAction SilentlyContinue
}
function KameraBaslat {
  KameraDur
  $ff = FfmpegYolu
  if (-not $ff) { $kam.hata = 'ffmpeg bulunamadi (winget install Gyan.FFmpeg)'; return }
  if (-not $kam.cihaz) { $kam.cihaz = KameraCihaz $ff }
  if (-not $kam.cihaz) { $kam.hata = 'Kamera bulunamadi'; return }
  $boyut = if ($kam.deneme % 2 -eq 0) { '-vcodec mjpeg -video_size 640x480 ' } else { '' }
  $si = New-Object System.Diagnostics.ProcessStartInfo
  $si.FileName = $ff; $si.UseShellExecute = $false; $si.CreateNoWindow = $true
  $si.Arguments = '-hide_banner -loglevel error -f dshow -rtbufsize 16M ' + $boyut + '-i video="' + $kam.cihaz + '" -vf "fps=6,scale=' + $kam.w + ':-2" -q:v 7 -atomic_writing 1 -update 1 -y "' + $kam.dosya + '"'
  try { $kam.p = [System.Diagnostics.Process]::Start($si); $kam.hata = '' } catch { $kam.hata = "$_" }
}
function KameraKare {
  for ($i = 0; $i -lt 3; $i++) {
    try {
      $fs = [System.IO.File]::Open($kam.dosya, 'Open', 'Read', 'ReadWrite,Delete')
      $b = New-Object byte[] $fs.Length; [void]$fs.Read($b, 0, $b.Length); $fs.Close()
      if ($b.Length -gt 4 -and $b[0] -eq 0xFF -and $b[1] -eq 0xD8 -and $b[$b.Length-2] -eq 0xFF -and $b[$b.Length-1] -eq 0xD9) { return ,$b }
    } catch {}
    Start-Sleep -Milliseconds 40
  }
  return $null
}

$panolar = New-Object System.Collections.ArrayList
$sonPano = ''
function PanoEkle($t, $kaynak) {
  if ([string]::IsNullOrWhiteSpace($t)) { return }
  $t = $t.Trim(); if ($t.Length -gt 2000) { $t = $t.Substring(0, 2000) }
  for ($i = $panolar.Count - 1; $i -ge 0; $i--) { if ($panolar[$i].x -eq $t) { $panolar.RemoveAt($i) } }
  $panolar.Insert(0, [pscustomobject]@{ x = $t; k = $kaynak; z = (Get-Date -Format 'HH:mm') }) | Out-Null
  while ($panolar.Count -gt 20) { $panolar.RemoveAt($panolar.Count - 1) }
}
function Json($o) { ConvertTo-Json -InputObject @($o) -Compress -Depth 4 }

function Durum {
  $pil = $null; $sarj = $null
  try { $b = Get-CimInstance Win32_Battery -ErrorAction Stop | Select-Object -First 1; if ($b) { $pil = $b.EstimatedChargeRemaining; $sarj = ($b.BatteryStatus -eq 2) } } catch {}
  $cpu = (Get-CimInstance Win32_Processor | Measure-Object -Property LoadPercentage -Average).Average
  $os = Get-CimInstance Win32_OperatingSystem
  $ram = [math]::Round(100 - ($os.FreePhysicalMemory / $os.TotalVisibleMemorySize * 100))
  $acik = [math]::Round(((Get-Date) - $os.LastBootUpTime).TotalMinutes)
  $kilit = [bool](Get-Process -Name LogonUI -ErrorAction SilentlyContinue)
  '{"ad":"' + $env:COMPUTERNAME + '","pil":' + $(if ($pil -ne $null) { $pil } else { 'null' }) + ',"sarj":' + $(if ($sarj) { 'true' } else { 'false' }) +
    ',"cpu":' + [int]$cpu + ',"ram":' + $ram + ',"acik":' + $acik + ',"kilitli":' + $(if ($kilit) { 'true' } else { 'false' }) + '}'
}

# Pil merkezi (telefonda PC sekmesi açılınca bir kez sorulur, arka planda hiçbir şey yapmaz)
$pilKoru = @('idle','system','registry','smss','csrss','wininit','winlogon','services','lsass','svchost','explorer','dwm','fontdrvhost',
  'sihost','ctfmon','runtimebroker','searchhost','startmenuexperiencehost','shellexperiencehost','textinputhost','audiodg','spoolsv',
  'msmpeng','nissrv','securityhealthservice','securityhealthsystray','memory compression','powershell','pwsh','conhost','taskmgr','lsaiso','wudfhost',
  'claude','windowsterminal','openconsole','cmd')
function PilRapor {
  $pil = $null; $sarj = $false
  try { $b = Get-CimInstance Win32_Battery -ErrorAction Stop | Select-Object -First 1
        if ($b) { $pil = [int]$b.EstimatedChargeRemaining; $sarj = @(2,6,7,8,9,11) -contains [int]$b.BatteryStatus } } catch {}
  $seri = New-Object System.Collections.ArrayList
  if ($pil -ne $null) {
    $f = Join-Path $env:TEMP 'kumanda-pil.xml'
    try {
      & powercfg.exe /batteryreport /xml /output $f /duration 7 2>$null | Out-Null
      [xml]$x = Get-Content $f -Raw -Encoding UTF8
      $epoch = [DateTime]'1970-01-01'
      foreach ($e in $x.SelectNodes("//*[local-name()='UsageEntry']")) {
        $ts = $e.GetAttribute('LocalTimestamp'); if (-not $ts) { $ts = $e.GetAttribute('Timestamp') }
        $c = $e.GetAttribute('ChargeCapacity'); $fc = $e.GetAttribute('FullChargeCapacity')
        if (-not $ts -or -not $c -or -not $fc -or [double]$fc -le 0) { continue }
        $t = [DateTime]::Parse($ts)
        if (-not $e.GetAttribute('LocalTimestamp')) { $t = $t.ToLocalTime() }
        $ms = [int64](($t.ToUniversalTime() - $epoch).TotalMilliseconds)
        $yuzde = [int][math]::Round([double]$c / [double]$fc * 100)
        $ac = 0; if ($e.GetAttribute('Ac') -eq '1' -or $e.GetAttribute('Ac') -eq 'true') { $ac = 1 }
        [void]$seri.Add(@($ms, [math]::Min(100, $yuzde), $ac))
      }
      Remove-Item $f -ErrorAction SilentlyContinue
    } catch {}
  }
  $top = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Id -ne $PID -and $_.CPU -gt 1 } | Group-Object ProcessName | ForEach-Object {
      $cpu = ($_.Group | Measure-Object CPU -Sum).Sum; $p = $_.Group[0]
      $ad = $p.ProcessName; try { if ($p.Description) { $ad = $p.Description } } catch {}
      [pscustomobject]@{ n = $_.Name; ad = $ad; cpu = [math]::Round($cpu, 1); koru = ($pilKoru -contains $_.Name.ToLower()) } } |
    Sort-Object cpu -Descending | Select-Object -First 6)
  $sinir = (Get-Date).AddDays(-7).ToString('yyyyMMdd')
  $yeni = @(Get-ItemProperty 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue |
    Where-Object { $_.DisplayName -and $_.InstallDate -match '^\d{8}$' -and [string]$_.InstallDate -ge $sinir -and -not $_.SystemComponent -and -not $_.ParentKeyName -and
      $_.DisplayName -notmatch 'Visual C\+\+|\.NET|Runtime|Redistributable|Update for|\(KB\d+\)|SDK|Targeting Pack|Windows App Runtime' } |
    Sort-Object InstallDate -Descending | Select-Object -First 5 | ForEach-Object {
      $d = [DateTime]::ParseExact([string]$_.InstallDate, 'yyyyMMdd', $null).AddHours(12)
      [pscustomobject]@{ ad = [string]$_.DisplayName; t = [int64](($d.ToUniversalTime() - [DateTime]'1970-01-01').TotalMilliseconds) } })
  $o = [ordered]@{ ad = $env:COMPUTERNAME; pil = $pil; sarj = $sarj; seri = $seri.ToArray(); top = $top; yeni = $yeni }
  ConvertTo-Json -InputObject $o -Compress -Depth 5
}

function Cevap($stream, $code, $type, [byte[]]$body) {
  $head = [System.Text.Encoding]::ASCII.GetBytes("HTTP/1.1 $code`r`nContent-Type: $type`r`nContent-Length: $($body.Length)`r`nConnection: close`r`n`r`n")
  $stream.Write($head, 0, $head.Length); if ($body.Length) { $stream.Write($body, 0, $body.Length) }; $stream.Flush()
}
function Yazi($s) { [System.Text.Encoding]::UTF8.GetBytes([string]$s) }
function GuvenliAd($a) { $a = [IO.Path]::GetFileName($a); foreach ($c in [IO.Path]::GetInvalidFileNameChars()) { $a = $a.Replace([string]$c, '_') }; if (-not $a) { $a = 'dosya' }; $a }

# İzlenince haber ver: tepside simge + balon uyarısı
$simge = New-Object System.Windows.Forms.NotifyIcon
$simge.Icon = [System.Drawing.SystemIcons]::Information; $simge.Text = 'Kumanda'; $simge.Visible = $true
$izlenme = @{ ekran = [DateTime]::MinValue; kamera = [DateTime]::MinValue }
function IzlenmeUyar($tur) {
  if ($serbest) { return }
  if (((Get-Date) - $izlenme[$tur]).TotalSeconds -gt 30) {
    $simge.ShowBalloonTip(4000, 'Kumanda', $(if ($tur -eq 'kamera') { 'Kameran saatten/telefondan izleniyor' } else { 'Ekranin saatten/telefondan izleniyor' }), 'Warning')
    [System.Windows.Forms.Application]::DoEvents()
  }
  $izlenme[$tur] = Get-Date
}
# Uzaktan sadece web adresleri ve bu programlar açılabilir (komut çalıştırma yok)
$serbest = Test-Path (Join-Path $dir 'serbest.txt')   # kullanıcı kendi bilgisayarında kısıtlamasız istedi
$izinli = @('calc', 'notepad', 'chrome', 'msedge', 'explorer', 'spotify', 'mspaint')

$listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Any, 8765)
$listener.Start()
$panoZaman = [DateTime]::MinValue
$hata = @{}; $yasak = @{}   # 10 yanlış anahtar = o cihaz 10 dk engelli
while ($true) {
  # Pano geçmişi (1.5 sn'de bir) ve boşta kalan kamerayı kapatma
  if (((Get-Date) - $panoZaman).TotalMilliseconds -gt 1500) {
    $panoZaman = Get-Date
    try { $p = Get-Clipboard -Raw -ErrorAction Stop; if ($p -and $p -ne $sonPano) { $sonPano = $p; PanoEkle $p 'pc' } } catch {}
  }
  if ($kam.p -and ((Get-Date) - $kam.son).TotalSeconds -gt 20) { KameraDur }
  if (-not $listener.Pending()) { Start-Sleep -Milliseconds 30; continue }
  $client = $listener.AcceptTcpClient()
  try {
    $client.ReceiveTimeout = 15000
    $stream = $client.GetStream()
    # Başlıkları bayt bayt oku (gövde ikili olabilir)
    $hb = New-Object System.Collections.Generic.List[byte]
    while ($true) { $b = $stream.ReadByte(); if ($b -lt 0) { break }; $hb.Add([byte]$b); $n = $hb.Count; if ($n -ge 4 -and $hb[$n-4] -eq 13 -and $hb[$n-3] -eq 10 -and $hb[$n-2] -eq 13 -and $hb[$n-1] -eq 10) { break }; if ($n -gt 16384) { break } }
    $hdr = [System.Text.Encoding]::ASCII.GetString($hb.ToArray())
    $line = ($hdr -split "`r`n")[0]
    $len = 0; if ($hdr -match '(?im)^Content-Length:\s*(\d+)') { $len = [int64]$Matches[1] }
    $cmd = ''; $q = @{}
    if ($line -match '^(GET|POST) /([a-z]+)(?:\?([^ ]*))?') {
      $cmd = $Matches[2]
      if ($Matches[3]) { foreach ($kv in $Matches[3].Split('&')) { $i = $kv.IndexOf('='); if ($i -gt 0) { $q[$kv.Substring(0, $i)] = [Uri]::UnescapeDataString($kv.Substring($i + 1).Replace('+', ' ')) } } }
    }
    $x = [string]$q['x']
    $ip = $client.Client.RemoteEndPoint.Address.ToString()
    if ($yasak[$ip] -and (Get-Date) -lt $yasak[$ip]) { $client.Close(); continue }
    if ($q['t'] -ne $token) { $hata[$ip] = 1 + [int]$hata[$ip]; if ($hata[$ip] -ge 10) { $yasak[$ip] = (Get-Date).AddMinutes(10); $hata[$ip] = 0 }; Cevap $stream '401 Unauthorized' 'text/plain; charset=utf-8' (Yazi 'Anahtar yanlis'); $client.Close(); continue }
    $sonra = $null
    switch ($cmd) {
      'ping'     { Cevap $stream '200 OK' 'text/plain; charset=utf-8' (Yazi 'Bilgisayar acik') }
      'lock'     { Cevap $stream '200 OK' 'text/plain; charset=utf-8' (Yazi 'Bilgisayar kilitlendi'); $sonra = { rundll32.exe user32.dll,LockWorkStation } }
      'sleep'    { Cevap $stream '200 OK' 'text/plain; charset=utf-8' (Yazi 'Bilgisayar uyuyor'); $sonra = { Start-Sleep 1; [System.Windows.Forms.Application]::SetSuspendState('Suspend', $false, $false) | Out-Null } }
      'shutdown' { Cevap $stream '200 OK' 'text/plain; charset=utf-8' (Yazi 'Bilgisayar kapaniyor'); $sonra = { shutdown.exe /s /t 5 } }
      'restart'  { Cevap $stream '200 OK' 'text/plain; charset=utf-8' (Yazi 'Bilgisayar yeniden basliyor'); $sonra = { shutdown.exe /r /t 5 } }
      'yaz'      { Set-Clipboard -Value $x; $sonPano = $x; PanoEkle $x ([string]$q['k'] -replace '^$', 'telefon'); Cevap $stream '200 OK' 'text/plain; charset=utf-8' (Yazi 'Bilgisayarin panosuna kopyalandi') }
      'volup'    { (New-Object -ComObject WScript.Shell).SendKeys([string][char]175 * 3); Cevap $stream '200 OK' 'text/plain; charset=utf-8' (Yazi 'Ses acildi') }
      'voldown'  { (New-Object -ComObject WScript.Shell).SendKeys([string][char]174 * 3); Cevap $stream '200 OK' 'text/plain; charset=utf-8' (Yazi 'Ses kisildi') }
      'mute'     { (New-Object -ComObject WScript.Shell).SendKeys([string][char]173); Cevap $stream '200 OK' 'text/plain; charset=utf-8' (Yazi 'Ses kapatildi/acildi') }
      'play'     { (New-Object -ComObject WScript.Shell).SendKeys([string][char]179); Cevap $stream '200 OK' 'text/plain; charset=utf-8' (Yazi 'Oynat/Duraklat') }
      'next'     { (New-Object -ComObject WScript.Shell).SendKeys([string][char]176); Cevap $stream '200 OK' 'text/plain; charset=utf-8' (Yazi 'Sonraki') }
      'prev'     { (New-Object -ComObject WScript.Shell).SendKeys([string][char]177); Cevap $stream '200 OK' 'text/plain; charset=utf-8' (Yazi 'Onceki') }
      'ekran'    { IzlenmeUyar 'ekran'; $w = 0; [int]::TryParse([string]$q['w'], [ref]$w) | Out-Null; $kal = 55; if ($w -eq 0) { $kal = 85 }
                   Cevap $stream '200 OK' 'image/jpeg' ([KGoruntu]::Ekran($w, $kal)) }
      'kamera'   { IzlenmeUyar 'kamera'; $w = 320; [int]::TryParse([string]$q['w'], [ref]$w) | Out-Null; if ($w -lt 80 -or $w -gt 1280) { $w = 320 }
                   $kam.son = Get-Date
                   if ($w -ne $kam.w) { $kam.w = $w; KameraDur }
                   $kare = $null; $bas = Get-Date
                   while (-not $kare -and ((Get-Date) - $bas).TotalSeconds -lt 7) {
                     if (-not $kam.p -or $kam.p.HasExited) {
                       if ($kam.p) { $kam.deneme++; $kam.hata = 'ffmpeg kapandi (kod ' + $kam.p.ExitCode + ')'; $kam.p = $null; if ($kam.deneme % 2 -eq 0) { $kam.cihaz = $null } }
                       if ($kam.deneme -gt 4) { break }
                       KameraBaslat; if (-not $kam.p) { break }
                     }
                     $kare = KameraKare; if (-not $kare) { Start-Sleep -Milliseconds 100 }
                   }
                   if ($kare) { $kam.deneme = 0; Cevap $stream '200 OK' 'image/jpeg' ([byte[]]$kare) }
                   else { if ($kam.deneme -gt 4) { $kam.deneme = 0 }; Cevap $stream '503 Service Unavailable' 'text/plain; charset=utf-8' (Yazi ('Kamera acilamadi: ' + $(if ($kam.hata) { $kam.hata } else { 'goruntu gelmedi' }))) } }
      'kameradur'{ $kam.son = [DateTime]::MinValue; KameraDur; Cevap $stream '200 OK' 'text/plain; charset=utf-8' (Yazi 'Kamera kapandi') }
      'durum'    { Cevap $stream '200 OK' 'application/json; charset=utf-8' (Yazi (Durum)) }
      'pil'      { Cevap $stream '200 OK' 'application/json; charset=utf-8' (Yazi (PilRapor)) }
      'pildurdur'{ $ad = $x.Trim()
                   if (-not $ad -or $ad -match '[\*\?\[\]]' -or $pilKoru -contains $ad.ToLower()) { Cevap $stream '200 OK' 'text/plain; charset=utf-8' (Yazi "$ad korunuyor, kapatmadim"); break }
                   $ps = @(Get-Process -Name $ad -ErrorAction SilentlyContinue | Where-Object { $_.Id -ne $PID })
                   if (-not $ps.Count) { Cevap $stream '200 OK' 'text/plain; charset=utf-8' (Yazi "$ad zaten kapali"); break }
                   $ps | Stop-Process -Force -ErrorAction SilentlyContinue
                   Cevap $stream '200 OK' 'text/plain; charset=utf-8' (Yazi "$ad kapatildi") }
      'ac'       { if (-not $serbest -and -not ($x -match '^https?://[^\s"]+$' -or $izinli -contains $x.ToLower())) { Cevap $stream '200 OK' 'text/plain; charset=utf-8' (Yazi "Izin yok: sadece site adresi ya da $($izinli -join ', ')"); break }
                   try { Start-Process $x -ErrorAction Stop; Cevap $stream '200 OK' 'text/plain; charset=utf-8' (Yazi "Acildi: $x") } catch { Cevap $stream '200 OK' 'text/plain; charset=utf-8' (Yazi "Acilamadi: $x") } }
      'pano'     { Cevap $stream '200 OK' 'text/plain; charset=utf-8' (Yazi (Get-Clipboard -Raw)) }
      'panolar'  { Cevap $stream '200 OK' 'application/json; charset=utf-8' (Yazi (Json $panolar)) }
      'dosyalar' { $l = @(Get-ChildItem $giden -File | Sort-Object LastWriteTime -Descending | ForEach-Object { [pscustomobject]@{ ad = $_.Name; boyut = $_.Length } })
                   Cevap $stream '200 OK' 'application/json; charset=utf-8' (Yazi (Json $l)) }
      'indir'    { $f = Join-Path $giden (GuvenliAd $x)
                   if (Test-Path $f) { $by = [IO.File]::ReadAllBytes($f); Cevap $stream '200 OK' 'application/octet-stream' $by; Move-Item $f (Join-Path $gitti (GuvenliAd $x)) -Force }
                   else { Cevap $stream '404 Not Found' 'text/plain; charset=utf-8' (Yazi 'Dosya yok') } }
      'yukle'    { $ad = GuvenliAd $x; $f = Join-Path $gelen $ad
                   $buf = New-Object byte[] 65536; $fs = [IO.File]::Create($f); $kalan = $len
                   while ($kalan -gt 0) { $r = $stream.Read($buf, 0, [int][math]::Min($buf.Length, $kalan)); if ($r -le 0) { break }; $fs.Write($buf, 0, $r); $kalan -= $r }
                   $fs.Close()
                   Cevap $stream '200 OK' 'text/plain; charset=utf-8' (Yazi "Bilgisayara geldi: Masaustu\Kumanda\Gelen\$ad") }
      default    { Cevap $stream '404 Not Found' 'text/plain; charset=utf-8' (Yazi 'Bilinmeyen komut') }
    }
    $client.Close()
    if ($sonra) { & $sonra }
  } catch { try { $client.Close() } catch {} }
}
