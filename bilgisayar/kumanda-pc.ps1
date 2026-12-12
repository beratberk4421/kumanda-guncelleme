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

# Kamera: Windows'un kendi kamera sistemi (Windows.Media.Capture) ayrı bir iş parçacığında çalışır,
# böylece kamera takılsa bile ajan cevap vermeye devam eder. Son kare $kam.kare içinde tutulur.
$kam = [hashtable]::Synchronized(@{ son = [DateTime]::MinValue; kare = $null; hata = ''; w = 320 })
$kamRs = [runspacefactory]::CreateRunspace(); $kamRs.ApartmentState = 'MTA'; $kamRs.Open()
$kamRs.SessionStateProxy.SetVariable('kam', $kam)
$kamPs = [powershell]::Create(); $kamPs.Runspace = $kamRs
$kamPs.AddScript({
  Add-Type -AssemblyName System.Runtime.WindowsRuntime
  $m = [System.WindowsRuntimeSystemExtensions].GetMethods()
  $asTaskOp = ($m | Where-Object { $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' })[0]
  $asTaskAc = ($m | Where-Object { $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncAction' })[0]
  function Bekle($a) { $t = $asTaskAc.Invoke($null, @($a)); if (-not $t.Wait(8000)) { throw 'kamera cevap vermedi' } }
  [Windows.Media.Capture.MediaCapture, Windows.Media.Capture, ContentType = WindowsRuntime] | Out-Null
  [Windows.Storage.Streams.InMemoryRandomAccessStream, Windows.Storage.Streams, ContentType = WindowsRuntime] | Out-Null
  [Windows.Media.MediaProperties.ImageEncodingProperties, Windows.Media.MediaProperties, ContentType = WindowsRuntime] | Out-Null
  $mc = $null
  while ($true) {
    if (((Get-Date) - $kam.son).TotalSeconds -lt 20) {
      try {
        if (-not $mc) {
          $mc = New-Object Windows.Media.Capture.MediaCapture
          $set = New-Object Windows.Media.Capture.MediaCaptureInitializationSettings
          $set.StreamingCaptureMode = [Windows.Media.Capture.StreamingCaptureMode]::Video
          Bekle ($mc.InitializeAsync($set)); $kam.hata = ''
        }
        $st = New-Object Windows.Storage.Streams.InMemoryRandomAccessStream
        Bekle ($mc.CapturePhotoToStreamAsync([Windows.Media.MediaProperties.ImageEncodingProperties]::CreateJpeg(), $st))
        $ns = [System.IO.WindowsRuntimeStreamExtensions]::AsStreamForRead($st.GetInputStreamAt(0))
        $ms = New-Object System.IO.MemoryStream; $ns.CopyTo($ms); $ns.Dispose(); $st.Dispose()
        $ms.Position = 0; $img = [System.Drawing.Image]::FromStream($ms)
        $kam.kare = [KGoruntu]::Jpeg($img, $kam.w, 55); $img.Dispose(); $ms.Dispose()
      } catch { $kam.hata = "$_"; $kam.kare = $null; if ($mc) { try { $mc.Dispose() } catch {} }; $mc = $null; Start-Sleep -Milliseconds 1500 }
    } else {
      if ($mc) { try { $mc.Dispose() } catch {}; $mc = $null; $kam.kare = $null }
      Start-Sleep -Milliseconds 300
    }
  }
}) | Out-Null
$kamPs.BeginInvoke() | Out-Null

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
      'kamera'   { IzlenmeUyar 'kamera'; $w = 320; [int]::TryParse([string]$q['w'], [ref]$w) | Out-Null; if ($w -gt 0) { $kam.w = $w }
                   if (((Get-Date) - $kam.son).TotalSeconds -gt 20) { $kam.kare = $null }
                   $kam.son = Get-Date; $bas = Get-Date
                   while (-not $kam.kare -and ((Get-Date) - $bas).TotalSeconds -lt 6 -and -not $kam.hata) { Start-Sleep -Milliseconds 100 }
                   if ($kam.kare) { Cevap $stream '200 OK' 'image/jpeg' ([byte[]]$kam.kare) } else { Cevap $stream '503 Service Unavailable' 'text/plain; charset=utf-8' (Yazi ('Kamera acilamadi: ' + $kam.hata)) } }
      'kameradur'{ $kam.son = [DateTime]::MinValue; Cevap $stream '200 OK' 'text/plain; charset=utf-8' (Yazi 'Kamera kapandi') }
      'durum'    { Cevap $stream '200 OK' 'application/json; charset=utf-8' (Yazi (Durum)) }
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
