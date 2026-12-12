# Kumanda PC kurulumu: bir kez çalıştır. Yönetici izni gerekmez.
# -Serbest: izlenme uyarısı ve uzaktan açma sınırı olmadan (kendi bilgisayarın için)
param([switch]$Serbest)
$dir = Join-Path $env:APPDATA 'Kumanda'
New-Item -ItemType Directory -Force -Path $dir | Out-Null
Copy-Item (Join-Path $PSScriptRoot 'kumanda-pc.ps1') $dir -Force
$sf = Join-Path $dir 'serbest.txt'
if ($Serbest) { Set-Content $sf 'kisitlamasiz' } elseif (Test-Path $sf) { Remove-Item $sf }
$tokFile = Join-Path $dir 'anahtar.txt'
if (-not (Test-Path $tokFile)) {
  $abc = '0123456789abcdefghijklmnopqrstuvwxyz'; $rb = New-Object byte[] 32
  [System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($rb)
  $tok = -join ($rb | ForEach-Object { $abc[$_ % 36] })
  Set-Content -Path $tokFile -Value $tok -NoNewline
}
$tok = (Get-Content $tokFile -Raw).Trim()

# Windows açılınca gizli başlasın (Başlangıç klasörü)
$startup = [Environment]::GetFolderPath('Startup')
$ws = New-Object -ComObject WScript.Shell
$lnk = $ws.CreateShortcut((Join-Path $startup 'Kumanda.lnk'))
$lnk.TargetPath = 'powershell.exe'
$lnk.Arguments = "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$dir\kumanda-pc.ps1`""
$lnk.WindowStyle = 7
$lnk.Save()

# Sağ tık > Gönder > "Kumanda (telefona)": dosyayı telefona gönderilecekler klasörüne kopyalar
$giden = Join-Path ([Environment]::GetFolderPath('Desktop')) 'Kumanda\Telefona'
New-Item -ItemType Directory -Force -Path $giden, (Join-Path ([Environment]::GetFolderPath('Desktop')) 'Kumanda\Gelen') | Out-Null
$st = $ws.CreateShortcut((Join-Path ([Environment]::GetFolderPath('SendTo')) 'Kumanda (telefona).lnk'))
$st.TargetPath = $giden; $st.Save()

# Güvenlik duvarı izni (yönetici değilse Windows bir kez sorar)
try { New-NetFirewallRule -DisplayName 'Kumanda 8765' -Direction Inbound -Protocol TCP -LocalPort 8765 -Profile Private -Action Allow -ErrorAction Stop | Out-Null } catch {}

# Şimdi başlat
Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { $_.CommandLine -like '*kumanda-pc.ps1*' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }
Start-Process powershell.exe -ArgumentList "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$dir\kumanda-pc.ps1`"" -WindowStyle Hidden

# Telefona girilecek bilgiler
$wifi = Get-NetAdapter -Physical | Where-Object { $_.Status -eq 'Up' } | Sort-Object { $_.Name -notmatch 'Wi-?Fi|Kablosuz|Wireless' } | Select-Object -First 1
$ip = (Get-NetIPAddress -InterfaceIndex $wifi.ifIndex -AddressFamily IPv4 | Select-Object -First 1).IPAddress
$out = @"
=== TELEFONDAKI KUMANDA UYGULAMASINA BUNLARI YAZ ===
Bilgisayar MAC : $($wifi.MacAddress)
Bilgisayar IP  : $ip
Bilgisayar anahtari : $tok
(Bag: $($wifi.Name))
"@
$out | Set-Content (Join-Path $dir 'telefona-yaz.txt')
Write-Host $out -ForegroundColor Green
Write-Host "Windows 'erisime izin ver' diye sorarsa IZIN VER'e bas." -ForegroundColor Yellow
