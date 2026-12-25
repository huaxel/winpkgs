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

Stage version 2 @('--version')
Stage arithmetic 2 @('eval', '--expr', '1+1')
Stage nixpkgs 30 @('eval', '--impure', '--json', '--file', 'experiment/nixpkgs.nix')
Stage system 50 @('eval', '--impure', '--json', '--show-trace', '--file', 'experiment/system.nix')
Stage home 30 @('eval', '--impure', '--json', '--show-trace', '--file', 'experiment/home.nix')

foreach ($k in 'system', 'home') {
    if ($summary[$k] -notlike 'exit 0,*') { continue }
    $here = Get-Content "results/$k.out" -Raw | ConvertFrom-Json -AsHashtable
    $there = Get-Content "reference/$k.json" -Raw | ConvertFrom-Json -AsHashtable
    $summary["$k document same as Linux"] = $here.document -ceq $there.document
    $summary["$k needsBuild"] = $here.needsBuild -join '; '
}
if ($summary['system'] -like 'exit 0,*') {
    & pwsh -NoProfile -File runtime/assemble.ps1 -Manifest results/system.out -Out results/closure *> results/assemble.log
    $summary['assemble'] = "exit $LASTEXITCODE"
    if ($LASTEXITCODE -eq 0) {
        & pwsh -NoProfile -File results/closure/runtime/winpkgs.ps1 plan -Config results/closure/config.json *> results/plan.log
        $summary['plan'] = "exit $LASTEXITCODE"
    }
    Get-Content results/assemble.log, results/plan.log -ErrorAction SilentlyContinue
}
Write-Host '=== SUMMARY ==='
$summary.GetEnumerator() | ForEach-Object { "SUMMARY $($_.Key): $($_.Value)" } | Tee-Object results/summary.txt
exit 0
