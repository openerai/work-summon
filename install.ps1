# 워크 소환 설치
# 이 폴더에 있는 프로그램으로 바탕화면과 시작 메뉴에 [워크 소환] 바로가기를 만든다.
# 프로그램 파일은 옮기지 않는다. 이 폴더를 옮기거나 지우면 다시 설치해야 한다.
param(
    [string]$DesktopDir = [Environment]::GetFolderPath('Desktop'),
    [string]$StartMenuDir = [Environment]::GetFolderPath('Programs')
)
$ErrorActionPreference = 'Stop'

$root   = $PSScriptRoot
$script = Join-Path $root 'WorkSummon.ps1'
$icon   = Join-Path $root 'assets\work-summon.ico'
if (-not (Test-Path -LiteralPath $script)) { throw "WorkSummon.ps1을 찾을 수 없습니다: $script" }

# 인터넷에서 받은 ZIP을 풀면 파일마다 '차단' 표시가 붙는다. 그 표시를 풀어 준다.
Get-ChildItem -LiteralPath $root -Recurse -File | Unblock-File -ErrorAction SilentlyContinue

$ws = New-Object -ComObject WScript.Shell
$made = @()
foreach ($dir in @($DesktopDir, $StartMenuDir)) {
    if (-not $dir) { continue }
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir | Out-Null }
    $lnkPath = Join-Path $dir '워크 소환.lnk'
    $lnk = $ws.CreateShortcut($lnkPath)
    $lnk.TargetPath       = Join-Path $PSHOME 'powershell.exe'
    $lnk.Arguments        = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$script`""
    $lnk.WorkingDirectory = $root
    $lnk.WindowStyle      = 7
    $lnk.Description      = '열어 둔 폴더 창 묶음을 저장하고 다시 띄웁니다.'
    if (Test-Path -LiteralPath $icon) { $lnk.IconLocation = "$icon,0" }
    $lnk.Save()
    $made += $lnkPath
}

Write-Host ''
Write-Host '워크 소환을 설치했습니다.'
$made | ForEach-Object { Write-Host "  $_" }
Write-Host ''
Write-Host '바탕화면의 [워크 소환]을 더블클릭해 시작합니다.'
