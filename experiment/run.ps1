# Real Scoop, then real winget, through the winpkgs command with a native Nix.
$ErrorActionPreference = 'Continue'; $PSNativeCommandUseErrorActionPreference = $false
New-Item -ItemType Directory -Force results | Out-Null
$results = (Resolve-Path results).Path; $summary = "$results\summary.txt"
$cfg = 'C:\cfg'; $nix = (Resolve-Path nix-bin/nix.exe).Path; $cli = (Resolve-Path runtime/cli.ps1).Path
$scoop = "$HOME\scoop"
function Say([string]$s) { "SUMMARY $s" | Tee-Object $summary -Append | Write-Host }
function Check([string]$what, [bool]$ok) { Say "$(if ($ok) { 'PASS' } else { 'FAIL' }) $what" }
function Run([string]$log, [string[]]$a) {
    $t = [Diagnostics.Stopwatch]::StartNew()
    & pwsh -NoProfile -File $cli @a -Flake $cfg -Nix $nix -System ci -Home "$env:USERNAME@ci" *> "$results\$log.log"; $c = $LASTEXITCODE
    Add-Content "$results\$log.log" "exit=$c secs=$([int]$t.Elapsed.TotalSeconds)"
    Write-Host "::group::$log"; Get-Content "$results\$log.log" | Write-Host; Write-Host '::endgroup::'
    return $c
}
function Quiet([string]$log) { [bool](Select-String -Path "$results\$log.log" -Pattern '0 to create, 0 to update, 0 to delete, 0 to remove') }
function Ver([string]$app) { $m = "$scoop\apps\$app\current\scoop-manifest.json"; if (Test-Path $m) { (Get-Content $m -Raw | ConvertFrom-Json).version } }
New-Item -ItemType Directory $cfg | Out-Null
function Write-Flake([string]$body) {
    [IO.File]::WriteAllText("$cfg\flake.nix", @"
{
  inputs.winpkgs.url = "github:huaxel/winpkgs/$env:WINPKGS_REV";
  outputs = { self, winpkgs }: {
    windowsHomeConfigurations."$env:USERNAME@ci" = winpkgs.lib.homeConfiguration {
      modules = [ ({ pkgs, ... }: {
        winpkgs.name = "$env:USERNAME@ci";
        winpkgs.powershell.ensure = false;
        winpkgs.cli.enable = false;
        $body
      }) ];
    };
  };
}
"@)
}
$one = 'home.file."marker.txt".text = "one"; scoop.buckets = [ "extras" ]; scoop.packages = [ "fd" { name = "jq"; version = "1.7.1"; } { name = "posh-git"; bucket = "extras"; } ];'
Write-Flake $one
Say "scoop preinstalled on runner: $(Test-Path $scoop)"
Check 'without Scoop: switch fails' ((Run '0-noscoop' @('home', 'switch')) -ne 0)
Check 'without Scoop: says so' ([bool](Select-String -Path "$results\0-noscoop.log" -Pattern 'Scoop is not installed' -SimpleMatch))
Check 'without Scoop: nothing was changed' (-not (Test-Path "$HOME\marker.txt"))

Invoke-RestMethod https://get.scoop.sh -OutFile results\install-scoop.ps1
& powershell -NoProfile -ExecutionPolicy Bypass -File results\install-scoop.ps1 -RunAsAdmin *> "$results\install-scoop.log"
Say "Scoop installed by its own installer: $(Test-Path "$scoop\apps\scoop\current\bin\scoop.ps1")"

Check 'switch installs bucket and packages' ((Run '1-switch' @('home', 'switch')) -eq 0)
Check 'bucket extras added' (Test-Path "$scoop\buckets\extras")
Say "versions: fd=$(Ver fd) jq=$(Ver jq) posh-git=$(Ver posh-git)"
Check 'jq is exactly the pinned 1.7.1' ((Ver jq) -eq '1.7.1')
Check 'jq runs' ((& "$scoop\shims\jq.exe" --version) -match '1\.7\.1')
Check 'fd runs' ((& "$scoop\shims\fd.exe" --version) -match '^fd ')
Check 'posh-git came from extras' ((Get-Content "$scoop\apps\posh-git\current\scoop-install.json" -Raw -ErrorAction SilentlyContinue | ConvertFrom-Json).bucket -eq 'extras')
$null = Run '2-plan' @('home', 'plan'); Check 'plan afterwards has nothing to do' (Quiet '2-plan')

& "$scoop\shims\scoop.ps1" install dust *> $null
Write-Flake 'home.file."marker.txt".text = "two"; scoop.packages = [ { name = "jq"; version = "1.8.1"; } ];'
Check 'switch: new pin, others dropped' ((Run '3-switch' @('home', 'switch')) -eq 0)
Check 'jq moved to 1.8.1' ((Ver jq) -eq '1.8.1')
Check 'fd and posh-git uninstalled' (-not (Test-Path "$scoop\apps\fd") -and -not (Test-Path "$scoop\apps\posh-git"))
Check 'bucket extras removed' (-not (Test-Path "$scoop\buckets\extras"))
Check 'dust, installed by hand, left alone' (Test-Path "$scoop\apps\dust\current")
$null = Run '4-plan' @('home', 'plan'); Check 'plan afterwards has nothing to do (2)' (Quiet '4-plan')

$rt = "$env:LOCALAPPDATA\winpkgs\home\generations"
$entry = Get-ChildItem $rt -Recurse -Filter winpkgs.ps1 | Select-Object -Last 1
& pwsh -NoProfile -File $entry.FullName rollback -Kind home *> "$results\5-rollback.log"; $c = $LASTEXITCODE
Check 'rollback exits 0' ($c -eq 0)
Check 'rollback: jq back to 1.7.1' ((Ver jq) -eq '1.7.1')
Check 'rollback: fd, posh-git and extras back' ((Ver fd) -and (Ver posh-git) -and (Test-Path "$scoop\buckets\extras"))

# winget, after the preparation every winpkgs machine gets.
& powershell -NoProfile -ExecutionPolicy Bypass -File runtime\bootstrap.ps1 *> "$results\6-bootstrap.log"; Say "bootstrap exit=$LASTEXITCODE"
Write-Flake 'home.packages = [ pkgs.ripgrep ];'
Check 'WINGET switch installs ripgrep' ((Run '7-winget' @('home', 'switch')) -eq 0)
Check 'WINGET rg.exe is there' ([bool](Get-ChildItem "$env:LOCALAPPDATA\Microsoft\WinGet" -Recurse -Filter rg.exe -ErrorAction SilentlyContinue))
$null = Run '8-plan' @('home', 'plan'); Check 'WINGET plan afterwards has nothing to do' (Quiet '8-plan')
Write-Flake ''
Check 'WINGET switch without it' ((Run '9-winget' @('home', 'switch')) -eq 0)
Check 'WINGET ripgrep is gone' (-not (Get-ChildItem "$env:LOCALAPPDATA\Microsoft\WinGet\Packages" -Recurse -Filter rg.exe -ErrorAction SilentlyContinue))
exit 0
