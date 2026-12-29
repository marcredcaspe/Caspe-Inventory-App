# Makes the permanent signing key for Caspe Inventory. Run once with .\make_key
# The password is typed here, on this laptop. It is never sent anywhere.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$jks = Join-Path $root 'android/app/caspe-release.jks'
$props = Join-Path $root 'android/key.properties'

function Stop-With($text) { Write-Host ''; Write-Host $text -ForegroundColor Red; exit 1 }

if ((Test-Path $jks) -or (Test-Path $props)) {
    Stop-With 'A signing key already exists, so nothing was changed. Making a new one would stop the tablet from ever updating.'
}

# keytool comes with Android Studio.
$places = @()
if ($env:JAVA_HOME) { $places += Join-Path $env:JAVA_HOME 'bin/keytool' }
foreach ($base in @($env:ProgramFiles, "$env:LOCALAPPDATA/Programs")) {
    if ($base) {
        $places += Join-Path $base 'Android/Android Studio/jbr/bin/keytool'
        $places += Join-Path $base 'Android Studio/jbr/bin/keytool'
    }
}
$keytool = $null
foreach ($p in $places) {
    foreach ($try in @("$p.exe", $p)) { if (-not $keytool -and (Test-Path $try -PathType Leaf)) { $keytool = $try } }
}
if (-not $keytool) {
    $found = Get-Command keytool -ErrorAction SilentlyContinue
    if ($found) { $keytool = $found.Source }
}
if (-not $keytool) { Stop-With 'keytool was not found. It comes with Android Studio. Check that Android Studio is installed.' }

function Read-Hidden($label) {
    $secure = Read-Host $label -AsSecureString
    return (New-Object System.Net.NetworkCredential('', $secure)).Password
}

Write-Host 'Choose a password for the signing key.'
Write-Host 'Use at least 8 letters and numbers, no spaces or symbols. Nothing shows while you type.'
while ($true) {
    $one = Read-Hidden 'Password'
    if ($one -cnotmatch '^[A-Za-z0-9]{8,}$') { Write-Host 'Use at least 8 letters and numbers only. Try again.' -ForegroundColor Yellow; continue }
    $two = Read-Hidden 'Type it again'
    if ($one -cne $two) { Write-Host 'The two did not match. Try again.' -ForegroundColor Yellow; continue }
    break
}

$ErrorActionPreference = 'Continue'
$env:CASPE_KEY_PASSWORD = $one
& $keytool -genkeypair -keystore $jks -storetype PKCS12 -alias caspe -keyalg RSA -keysize 2048 -validity 12000 `
    '-storepass:env' CASPE_KEY_PASSWORD '-keypass:env' CASPE_KEY_PASSWORD -dname 'CN=Caspe Inventory, C=PH' 2>&1 | Out-Null
$made = ($LASTEXITCODE -eq 0) -and (Test-Path $jks)
$list = if ($made) { & $keytool -list -v -keystore $jks -alias caspe '-storepass:env' CASPE_KEY_PASSWORD 2>&1 | Out-String } else { '' }
$env:CASPE_KEY_PASSWORD = $null
if (-not $made) { Stop-With 'The key could not be made. Nothing was saved.' }

$text = "storePassword=$one`nkeyAlias=caspe`nstoreFile=caspe-release.jks`n"
[IO.File]::WriteAllText($props, $text)
$one = $null; $two = $null; $text = $null

$print = if ($list -match 'SHA256:\s*([0-9A-F:]{95})') { $Matches[1] } else { '' }

# One folder with everything needed to sign updates from another computer.
$copy = Join-Path (Split-Path -Parent $root) 'KEY BACKUP (copy to USB and Google Drive)'
New-Item -ItemType Directory -Force -Path $copy | Out-Null
Copy-Item $jks $copy
Copy-Item $props $copy
$note = "Caspe Inventory signing key`r`n`r`n" +
    "Keep both files. key.properties holds the password.`r`n" +
    "On a new computer, put caspe-release.jks in android\app and key.properties in android.`r`n" +
    "Never send them to anyone or put them on GitHub.`r`n`r`n" +
    "App name for Google registration: com.caspe.caspe_inventory`r`nSHA-256 fingerprint: $print`r`n"
[IO.File]::WriteAllText((Join-Path $copy 'READ ME.txt'), $note)

Write-Host ''
Write-Host 'The permanent key is ready.' -ForegroundColor Green
Write-Host "SHA-256 fingerprint (safe to share): $print"
Write-Host ''
Write-Host 'Now copy this folder to a USB stick AND your Google Drive:'
Write-Host "  $copy"
Write-Host 'If you lose the key, the tablet can never be updated without erasing its data.'
if ($env:OS -eq 'Windows_NT') { Start-Process explorer.exe "`"$copy`"" }
