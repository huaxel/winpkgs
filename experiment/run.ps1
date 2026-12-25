# Real Scoop, then real winget, through the winpkgs command with a native Nix.
$ErrorActionPreference = 'Continue'; $PSNativeCommandUseErrorActionPreference = $false
New-Item -ItemType Directory -Force results | Out-Null
$results = (Resolve-Path results).Path; $summary = "$results\summary.txt"
$script:cliEnabled = 'false'; $cfg = 'C:\cfg'; $nix = (Resolve-Path nix-bin/nix.exe).Path; $cli = (Resolve-Path runtime/cli.ps1).Path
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
  $script:inputs
  outputs = { self, winpkgs }: {
    windowsConfigurations.ci = winpkgs.lib.windowsSystem {
      modules = [ ({ pkgs, ... }: { winpkgs.name = "ci"; winpkgs.backend = "scoop"; environment.systemPackages = [ pkgs.just ]; }) ];
    };
    windowsHomeConfigurations."$env:USERNAME@ci" = winpkgs.lib.homeConfiguration {
      modules = [ ({ pkgs, ... }: {
        winpkgs.name = "$env:USERNAME@ci";
        winpkgs.powershell.ensure = false;
        winpkgs.cli.enable = $script:cliEnabled;
        $body
      }) ];
    };
  };
}
"@)
}

# As on a machine without git: whether Scoop can add a bucket then is the point.
$env:Path = ($env:Path -split ';' | Where-Object { $_ -and -not (Test-Path (Join-Path $_ 'git.exe')) }) -join ';'
Say "git on PATH before: $([bool](Get-Command git -ErrorAction SilentlyContinue))"
for ($try = 1; $try -le 5; $try++) {
    try { Invoke-RestMethod https://get.scoop.sh -OutFile results\install-scoop.ps1 -ErrorAction Stop; break } catch { Start-Sleep -Seconds 10 }
}
if (-not (Test-Path results\install-scoop.ps1)) { throw 'could not download the Scoop installer' }
& powershell -NoProfile -ExecutionPolicy Bypass -File results\install-scoop.ps1 -RunAsAdmin *> "$results\install-scoop.log"
function Has([string]$app) { Test-Path "$scoop\apps\$app\current" }
function Runs([string]$exe) { $null = & "$scoop\shims\$exe.exe" --version 2>&1; $LASTEXITCODE -eq 0 }

$pk = 'programs.git.enable = true; home.packages = [ pkgs.ripgrep pkgs.neovim pkgs.lazygit pkgs.yq-go (pkgs.winpkgs.viaWinget pkgs.fd) (pkgs.winpkgs.fromScoop "extras/posh-git") ];'
$lockBody = 'winpkgs.backend = "scoop"; ' + $pk + ' scoop.packages = [ "jq" ];'
Write-Flake $lockBody
& powershell -NoProfile -ExecutionPolicy Bypass -File runtime\bootstrap.ps1 *> "$results\0-bootstrap.log"
Check 'backend scoop: home switch' ((Run '1-switch' @('home', 'switch')) -eq 0)
$jqLocked = Ver jq
Check 'jq is in Scoop and locked from the bucket input' ([bool]$jqLocked -and (Test-Path "$scoop\buckets\winpkgs\bucket\jq.json") -and ((Get-Content "$scoop\buckets\winpkgs\bucket\jq.json" -Raw | ConvertFrom-Json).version -eq $jqLocked))
Check 'the locked manifest carries its hash' ([bool](Select-String -Path "$scoop\buckets\winpkgs\bucket\jq.json" -Pattern '"hash"' -Quiet))
Check 'git, ripgrep, neovim, lazygit, yq, posh-git are in Scoop' (@('git','ripgrep','neovim','lazygit','yq','posh-git' | Where-Object { -not (Has $_) }).Count -eq 0)
Check 'they run' ((Runs git) -and (Runs rg) -and (Runs nvim) -and (Runs lazygit) -and (Runs yq))
Check 'extras was added without being declared' (Test-Path "$scoop\buckets\extras")
Check 'fd went to winget, not Scoop' (-not (Has fd) -and [bool](Get-ChildItem "$env:LOCALAPPDATA\Microsoft\WinGet\Packages" -Recurse -Filter fd.exe -ErrorAction SilentlyContinue))
Check 'git config was written' (Test-Path "$env:APPDATA\git\config")
$null = Run '2-plan' @('home', 'plan'); Check 'plan afterwards has nothing to do' (Quiet '2-plan')

Write-Flake 'winpkgs.backend = "winget"; home.packages = [ pkgs.ripgrep ];'
Check 'switch the backend to winget' ((Run '3-switch' @('home', 'switch')) -eq 0)
Check 'ripgrep moved: gone from Scoop, there from winget' (-not (Has ripgrep) -and [bool](Get-ChildItem "$env:LOCALAPPDATA\Microsoft\WinGet\Packages" -Recurse -Filter rg.exe -ErrorAction SilentlyContinue))
Check 'the rest was uninstalled' (@('git','neovim','lazygit','yq','posh-git' | Where-Object { Has $_ }).Count -eq 0)

Check 'SYSTEM switch, --global' ((Run '4-system' @('system', 'switch')) -eq 0)
Check 'SYSTEM just is in the machine root' (Test-Path "$env:ProgramData\scoop\apps\just\current\just.exe")
$null = Run '5-plan' @('system', 'plan'); Check 'SYSTEM plan afterwards has nothing to do' (Quiet '5-plan')

Write-Flake ('winpkgs.backend = "scoop"; ' + $pk + ' scoop.packages = [ { name = "jq"; version = "1.7.1"; } ];')
Check 'pin jq to 1.7.1' ((Run '6-pin' @('home', 'switch')) -eq 0)
Check 'jq is pinned at 1.7.1, not the locked version' ((Ver jq) -eq '1.7.1' -and (Ver jq) -ne $jqLocked)
Check 'locked manifest gone while pinned' (-not (Test-Path "$scoop\buckets\winpkgs\bucket\jq.json"))
Write-Flake $lockBody
Check 'back to the locked configuration' ((Run '7-relock' @('home', 'switch')) -eq 0)
Check 'jq is back at the locked version' ((Ver jq) -eq $jqLocked)
Check 'locked manifest restored' (Test-Path "$scoop\buckets\winpkgs\bucket\jq.json")
$null = Run '8-plan' @('home', 'plan'); Check 'plan after relock has nothing to do' (Quiet '8-plan')

Write-Flake ('winpkgs.backend = "scoop"; ' + $pk + ' scoop.packages = [ { name = "jq"; version = "1.7.1"; } ];')
Check 'pin jq while the locked one is installed' ((Run '9-pin-locked' @('home', 'switch')) -eq 0)
Check 'jq went from locked to 1.7.1' ((Ver jq) -eq '1.7.1')

$script:cliEnabled = 'true'
$script:inputs = 'inputs.winpkgs.inputs.scoop-main.url = "github:ScoopInstaller/Main/9f6528bc8e2b4a1e3b50a24d3284463a6fd85b3b";'
Write-Flake $lockBody
Check 'an October lock of scoop-main' ((Run '10-old-lock' @('home', 'switch')) -eq 0)
Check "ripgrep is October's 15.2.0 ($(Ver ripgrep))" ((Ver ripgrep) -eq '15.2.0')
$env:Path = "$scoop\shims;$env:Path"
& pwsh -NoProfile -File "$scoop\apps\scoop\current\bin\scoop.ps1" update *> "$results\11-update.log"
& pwsh -NoProfile -File "$scoop\apps\scoop\current\bin\scoop.ps1" update --all *>> "$results\11-update.log"
$real = (Get-Content "$scoop\buckets\main\bucket\ripgrep.json" -Raw | ConvertFrom-Json).version
Check "scoop update --all leaves ripgrep at the lock ($(Ver ripgrep); the real bucket has $real)" ((Ver ripgrep) -eq '15.2.0' -and $real -ne '15.2.0')
$null = Run '12-plan' @('home', 'plan'); Check 'scoop update refreshed the buckets' ([bool](Select-String -Path "$results\11-update.log" -Pattern 'Scoop was updated successfully'))
Check 'plan after scoop update has nothing to do' (Quiet '12-plan')
$script:inputs = 'inputs.winpkgs.inputs.scoop-main.url = "github:ScoopInstaller/Main/01f07785a92ef880b7d706f962e21c2378e20407";'
Write-Flake $lockBody
Check 'move the lock forward' ((Run '13-new-lock' @('home', 'switch')) -eq 0)
Check "ripgrep followed the lock ($(Ver ripgrep))" ((Ver ripgrep) -eq '16.0.0' -and (Runs rg))
Check 'home rollback' ((Run '14-rollback' @('home', 'rollback')) -eq 0)
Check "rollback brought 15.2.0 back ($(Ver ripgrep))" ((Ver ripgrep) -eq '15.2.0' -and (Runs rg))
exit 0
