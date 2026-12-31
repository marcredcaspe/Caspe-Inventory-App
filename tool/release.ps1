# Publishes a new version of Caspe Inventory for the store tablet.
#   .\release "What changed, in a few words"
# It stops before publishing if the code has errors, a test fails, or the build fails.
param([Parameter(Position = 0)][string]$Notes = '', [switch]$Yes)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root
$pubspec = Join-Path $root 'pubspec.yaml'
$apk = Join-Path $root 'build/app/outputs/flutter-apk/app-release.apk'
$oldName = $null
# The version shown in Settings follows pubspec.yaml.
function Set-AppVersion([string]$v) {
    $file = Join-Path $root 'lib/core/version.dart'
    [IO.File]::WriteAllText($file, ([IO.File]::ReadAllText($file) -replace "appVersion = '[\d.]+'", "appVersion = '$v'"))
}
$old = $null

function Step($text) { Write-Host ''; Write-Host "== $text" -ForegroundColor Cyan }
function Stop-With($text) {
    # Put the version number back, so a failed try does not use one up.
    if ($script:old) { [IO.File]::WriteAllText($pubspec, $script:old); Set-AppVersion $script:oldName }
    Write-Host ''; Write-Host $text -ForegroundColor Red
    Write-Host 'Nothing was published. The tablet keeps the version it has.'
    exit 1
}
function Invoke-Tool($failText, $exe, [string[]]$with) {
    $ErrorActionPreference = 'Continue'   # tools write progress to the error stream
    & $exe @with | Out-Host
    if ($LASTEXITCODE -ne 0) { Stop-With $failText }
}

Step 'Checking the setup'
if (-not (Test-Path (Join-Path $root 'android/key.properties')) -or -not (Test-Path (Join-Path $root 'android/app/caspe-release.jks'))) {
    Stop-With 'The permanent signing key is missing. Run .\make_key first.'
}
if (-not (Get-Command gh -ErrorAction SilentlyContinue)) {
    Stop-With 'GitHub CLI is missing. Run: winget install GitHub.cli   Then open a new PowerShell window and run: gh auth login'
}
$ErrorActionPreference = 'Continue'
& gh auth status *> $null
$signedIn = $LASTEXITCODE -eq 0
$ErrorActionPreference = 'Stop'
if (-not $signedIn) { Stop-With 'You are not signed in to GitHub. Run: gh auth login' }

$config = [IO.File]::ReadAllText((Join-Path $root 'lib/core/update_info.dart'))
if ($config -notmatch "updateRepo = '([\w.-]+/[\w.-]+)'") { Stop-With 'The update repo name was not found in lib/core/update_info.dart.' }
$repo = $Matches[1]

$ErrorActionPreference = 'Continue'
$visibility = & gh repo view $repo --json visibility --jq .visibility 2> $null
$exists = $LASTEXITCODE -eq 0
$ErrorActionPreference = 'Stop'
if (-not $exists) {
    Write-Host "The update repo $repo does not exist yet."
    Write-Host 'It has to be PUBLIC so the tablet can download from it without a password.'
    Write-Host 'It will hold only the finished app file. No code, no key and no store data.'
    if ((Read-Host 'Create it now? (y/n)') -ne 'y') { Stop-With 'The repo was not created.' }
    Invoke-Tool 'The repo could not be created.' 'gh' @('repo', 'create', $repo, '--public', '--add-readme', '--description', 'Update files for the Caspe Inventory tablet app')
} elseif ("$visibility".Trim() -ne 'PUBLIC') {
    Stop-With "$repo is private, so the tablet cannot download from it. Make it public on GitHub, or pick another repo in lib/core/update_info.dart."
}

Step 'Choosing the version number'
$text = [IO.File]::ReadAllText($pubspec)
if ($text -notmatch '(?m)^version:\s*(\d+)\.(\d+)\.(\d+)\+(\d+)') { Stop-With 'pubspec.yaml needs a line such as "version: 1.1.0+2".' }
$name = [version]('{0}.{1}.{2}' -f $Matches[1], $Matches[2], $Matches[3])
$code = [int]$Matches[4]
# The number must be higher than what the tablet may already have.
$live = $null
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
try { $live = Invoke-RestMethod -Uri "https://github.com/$repo/releases/latest/download/latest.json" -TimeoutSec 20 } catch { }
if ($live -is [string]) { $live = $live | ConvertFrom-Json }
if ($live) {
    if ([int]$live.code -gt $code) { $code = [int]$live.code }
    if ([version]$live.name -gt $name) { $name = [version]$live.name }
}
$newName = '{0}.{1}.{2}' -f $name.Major, $name.Minor, ($name.Build + 1)
$newCode = $code + 1
if (-not $Notes) { $Notes = Read-Host 'What changed? (shown on the tablet)' }
$old = $text
$oldName = [regex]::Match($text, '(?m)^version:\s*([\d.]+)').Groups[1].Value
[IO.File]::WriteAllText($pubspec, ($text -replace '(?m)^version:[^\r\n]*', "version: $newName+$newCode"))
Set-AppVersion $newName
Write-Host "Version $newName (build $newCode)"

Step 'Checking the code'
Invoke-Tool 'The code has errors. Send the red lines to Claude.' 'flutter' @('analyze', '--no-fatal-infos', '--no-fatal-warnings')
Step 'Running the tests'
Invoke-Tool 'A test failed, so this version could get stock or money wrong. Send the output to Claude.' 'flutter' @('test')
Step 'Building the app (this can take several minutes)'
if (Test-Path $apk) { Remove-Item $apk }
Invoke-Tool 'The build failed. Send the last lines to Claude.' 'flutter' @('build', 'apk', '--release', '--target-platform', 'android-arm,android-arm64')
if (-not (Test-Path $apk)) { Stop-With 'The build finished but the app file was not found.' }

$out = Join-Path $root 'build/release'
if (Test-Path $out) { Remove-Item $out -Recurse -Force }
New-Item -ItemType Directory -Path $out | Out-Null
$file = Join-Path $out 'caspe-inventory.apk'
Copy-Item $apk $file
$info = [ordered]@{
    code = $newCode; name = $newName; notes = $Notes
    sha256 = (Get-FileHash $file -Algorithm SHA256).Hash.ToLowerInvariant()
    size = (Get-Item $file).Length
}
$json = Join-Path $out 'latest.json'
[IO.File]::WriteAllText($json, ($info | ConvertTo-Json))
$notesFile = Join-Path $out 'notes.txt'
[IO.File]::WriteAllText($notesFile, $Notes)

Step "Ready to publish $newName"
Write-Host "What changed: $Notes"
Write-Host ('Size: {0:N1} MB' -f ($info.size / 1MB))
if (-not $Yes -and (Read-Host 'Send this to the store tablet? (y/n)') -ne 'y') { Stop-With 'Cancelled.' }
Invoke-Tool 'The upload failed. Check the internet and try again.' 'gh' @('release', 'create', "v$newName", $file, $json, '--repo', $repo, '--title', "Version $newName", '--notes-file', $notesFile, '--latest')

$old = $null
Write-Host ''
Write-Host "Published version $newName." -ForegroundColor Green
Write-Host 'The tablet finds it the next time the app opens with internet, or within 3 hours if it is already open.'
Write-Host "First install on a new tablet: https://github.com/$repo/releases/latest/download/caspe-inventory.apk"
