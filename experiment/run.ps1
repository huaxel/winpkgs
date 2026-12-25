# Flake to applied machine with no WSL: apply, re-apply, change, prune, roll back.
$ErrorActionPreference = 'Continue'; $PSNativeCommandUseErrorActionPreference = $false
New-Item -ItemType Directory -Force results | Out-Null
$root = (Get-Location).Path
$env:NIX_CONFIG = "experimental-features = nix-command flakes"; $env:WHO = $env:USERNAME
$store = 'file:///' + ($root -replace '\\', '/') + '/bc?compression=none'
function Say([string]$s) { "SUMMARY $s" | Tee-Object results/summary.txt -Append | Write-Host }
function Check([string]$what, [bool]$ok) { Say "$(if ($ok) { 'PASS' } else { 'FAIL' }) $what" }
function Rt([string]$log, [string]$entry, [string[]]$a) {
    & pwsh -NoProfile -File $entry @a *> "results/$log.log"; $c = $LASTEXITCODE
    Write-Host "::group::$log"; Get-Content "results/$log.log" | Write-Host; Write-Host '::endgroup::'; return $c
}
foreach ($v in '1', '2') {
    $env:V = $v
    & nix-bin/nix.exe eval --store $store --impure --json --file experiment/e2e.nix 1> "results/v$v.json" 2> "results/v$v.err"
    Check "v$v evaluates with nix.exe" ($LASTEXITCODE -eq 0)
    foreach ($k in 'system', 'home') {
        (Get-Content "results/v$v.json" -Raw | ConvertFrom-Json -AsHashtable)[$k] | ConvertTo-Json -Depth 30 | Set-Content "results/$k$v.json"
        & pwsh -NoProfile -File runtime/assemble.ps1 -Manifest "results/$k$v.json" -Out "c/$k$v" -Store bc *> "results/asm-$k$v.log"
        Check "$k v$v assembles" ($LASTEXITCODE -eq 0)
    }
}
$text = "$HOME\e2e\text.txt"; $tree = "$HOME\e2e-tree"
function State([string]$v, [string]$when) {
    $one = $v -eq '1'
    $want = if ($one) { 'one' } else { 'two' }
    Check "$when`: text file is '$want', UTF-8" ((Test-Path $text) -and [IO.File]::ReadAllText($text) -ceq "caf$([char]0xe9) $want`n")
    Check "$when`: directory $(if ($one) { 'present' } else { 'gone' })" ((Test-Path "$tree\a.txt") -eq $one)
    Check "$when`: variable is '$want'" ([Environment]::GetEnvironmentVariable('WINPKGS_E2E', 'User') -ceq $want)
    Check "$when`: HideFileExt" ((Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced').HideFileExt -eq [int](-not $one))
}
function Sys([string]$v, [string]$when) {
    Check "$when`: HKLM value is $v" ((Get-ItemProperty HKLM:\SOFTWARE\winpkgs-e2e -ErrorAction SilentlyContinue).Version -eq [int]$v)
    $in = [bool](Get-LocalGroupMember -SID S-1-5-32-555 -ErrorAction SilentlyContinue | Where-Object { $_.Name -like "*\$env:USERNAME" })
    Check "$when`: user in Remote Desktop Users = $($v -eq '1')" ($in -eq ($v -eq '1'))
}
foreach ($v in '1', '2') {
    foreach ($k in 'system', 'home') {
        $e = "c/$k$v/runtime/winpkgs.ps1"; $a = @('-Config', "c/$k$v/config.json")
        Check "$k v$v apply exits 0" ((Rt "apply-$k$v" $e (@('apply', '-NoRestartExplorer') + $a)) -eq 0)
        $null = Rt "replan-$k$v" $e (@('plan') + $a)
        Check "$k v$v plan afterwards has nothing to do" ([bool](Select-String -Path "results/replan-$k$v.log" -Pattern '0 to create, 0 to update, 0 to delete, 0 to remove|[Nn]othing to|already|up to date'))
    }
    Sys $v "v$v"; State $v "v$v"
}
foreach ($k in 'system', 'home') { Check "$k rollback exits 0" ((Rt "rollback-$k" "c/${k}2/runtime/winpkgs.ps1" @('rollback', '-Kind', $k, '-NoRestartExplorer')) -eq 0) }
Sys '1' 'rolled back'; State '1' 'rolled back'
Check 'WSL was not used: no distro installed' (-not ((& wsl.exe --list --quiet 2>$null) -replace "`0", '' | Where-Object { $_.Trim() -and $_ -notmatch 'no installed|Windows Subsystem|wsl' }))
exit 0
