# 워크 소환 제거
# 이 폴더의 WorkSummon.ps1을 실행하는 바로가기만 지운다(설치 때 만든 것, 워크 전용 바로가기 포함).
# 프로그램 폴더와 저장해 둔 워크 목록(works.json)은 남겨 둔다. 완전히 지우려면 이 폴더를 지운다.
param(
    [string]$DesktopDir = [Environment]::GetFolderPath('Desktop'),
    [string]$StartMenuDir = [Environment]::GetFolderPath('Programs')
)
$ErrorActionPreference = 'Stop'

$script = Join-Path $PSScriptRoot 'WorkSummon.ps1'
$needle = "`"$script`""
$ws = New-Object -ComObject WScript.Shell
$removed = @()
foreach ($dir in @($DesktopDir, $StartMenuDir)) {
    if (-not $dir -or -not (Test-Path -LiteralPath $dir)) { continue }
    foreach ($file in Get-ChildItem -LiteralPath $dir -Filter '*.lnk' -File) {
        $lnk = $ws.CreateShortcut($file.FullName)
        if ($lnk.Arguments -and $lnk.Arguments.Contains($needle)) {
            Remove-Item -LiteralPath $file.FullName
            $removed += $file.FullName
        }
    }
}

Write-Host ''
if ($removed.Count -eq 0) {
    Write-Host '지울 바로가기가 없습니다.'
} else {
    Write-Host '바로가기를 지웠습니다.'
    $removed | ForEach-Object { Write-Host "  $_" }
}
Write-Host ''
Write-Host "프로그램 폴더는 남아 있습니다: $PSScriptRoot"
Write-Host '완전히 지우려면 이 폴더를 지웁니다(저장한 워크 목록도 함께 지워집니다).'
