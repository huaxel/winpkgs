# Each stage runs whatever the one before did; the summary is the result.
$ErrorActionPreference = 'Continue'
$PSNativeCommandUseErrorActionPreference = $false
New-Item -ItemType Directory -Force results | Out-Null
$nix = (Resolve-Path nix-bin/nix.exe).Path
$env:NIX_CONFIG = "experimental-features = nix-command flakes"
$summary = [ordered]@{}

function Stage([string]$Name, [int]$Minutes, [string[]]$Arguments) {
    Write-Host "::group::$Name"
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $p = Start-Process -FilePath $nix -ArgumentList $Arguments -NoNewWindow -PassThru -RedirectStandardOutput "results/$Name.out" -RedirectStandardError "results/$Name.err"
    $null = $p.Handle   # or ExitCode is lost
    $code = if ($p.WaitForExit($Minutes * 60000)) { $p.WaitForExit(); $p.ExitCode } else { $p.Kill($true); 'timeout' }
    $script:summary[$Name] = "exit $code, $([int]$clock.Elapsed.TotalSeconds)s"
    Get-Content "results/$Name.out" -TotalCount 5 | ForEach-Object { $_.Substring(0, [Math]::Min(400, $_.Length)) }
    Get-Content "results/$Name.err" -Tail 40
    Write-Host '::endgroup::'
    return
}

# An in-memory store whose paths are spelled /nix/store: with the Windows store
# (C:\ProgramData\nix\store) mounting any flake input crashes.
$store = @('--store', 'dummy://?read-only=false')
Stage version 2 @('--version')
Stage nixpkgs 30 (@('eval', '--impure', '--json', '--file', 'experiment/nixpkgs.nix') + $store)
Stage system 50 (@('eval', '--impure', '--json', '--show-trace', '--file', 'experiment/system.nix') + $store)
Stage home 30 (@('eval', '--impure', '--json', '--show-trace', '--file', 'experiment/home.nix') + $store)

foreach ($k in 'system', 'home') {
    if ($summary[$k] -notlike 'exit 0,*') { continue }
    $summary["$k manifest identical to Linux"] = (Get-Content "results/$k.out" -Raw).TrimEnd() -ceq (Get-Content "reference/$k.json" -Raw).TrimEnd()
}
if ($summary['system'] -like 'exit 0,*') {
    # Nothing of an in-memory store is on disk, so the one source this manifest
    # has, the runtime, is taken from the checkout.
    $m = Get-Content results/system.out -Raw | ConvertFrom-Json -AsHashtable
    $m.runtime = (Resolve-Path runtime).Path
    $m | ConvertTo-Json -Depth 20 | Set-Content results/system-local.json
    & pwsh -NoProfile -File runtime/assemble.ps1 -Manifest results/system-local.json -Out results/closure *> results/assemble.log
    $summary['assemble'] = "exit $LASTEXITCODE"
    if ($LASTEXITCODE -eq 0) {
        & pwsh -NoProfile -File results/closure/runtime/winpkgs.ps1 plan -Config results/closure/config.json *> results/plan.log
        $summary['plan'] = "exit $LASTEXITCODE"
    }
}
Write-Host '=== SUMMARY ==='
$summary.GetEnumerator() | ForEach-Object { "SUMMARY $($_.Key): $($_.Value)" } | Tee-Object results/summary.txt
exit 0
