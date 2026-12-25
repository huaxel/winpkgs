# A user's flake in a folder with a space, driven only by the winpkgs command:
# first from a checkout, then by the command the first apply installed.
$ErrorActionPreference = 'Continue'; $PSNativeCommandUseErrorActionPreference = $false
New-Item -ItemType Directory -Force results | Out-Null
$results = (Resolve-Path results).Path
$summary = "$results\summary.txt"
$cfg = 'C:\my cfg'; $nix = 'C:\Program Files\nix test\nix.exe'
Copy-Item nix-bin 'C:\Program Files\nix test' -Recurse
function Say([string]$s) { "SUMMARY $s" | Tee-Object $summary -Append | Write-Host }
function Check([string]$what, [bool]$ok) { Say "$(if ($ok) { 'PASS' } else { 'FAIL' }) $what" }
function Run([string]$log, [scriptblock]$do) {
    $t = [Diagnostics.Stopwatch]::StartNew()
    & $do *> "$results\$log.log"; $c = $LASTEXITCODE
    Add-Content "$results\$log.log" "exit=$c secs=$([int]$t.Elapsed.TotalSeconds)"
    Write-Host "::group::$log"; Get-Content "$results\$log.log" | Write-Host; Write-Host '::endgroup::'
    return $c
}
function Quiet([string]$log) { [bool](Select-String -Path "$results\$log.log" -Pattern '0 to create, 0 to update, 0 to delete, 0 to remove') }

New-Item -ItemType Directory $cfg | Out-Null
function Write-Flake([string]$word, [string]$extra = '') {
    [IO.File]::WriteAllText("$cfg\word.txt", "café $word`n")
    [IO.File]::WriteAllText("$cfg\flake.nix", @"
{
  inputs.winpkgs.url = "github:huaxel/winpkgs/$env:WINPKGS_REV";
  outputs = { self, winpkgs }: {
    windowsConfigurations.ci = winpkgs.lib.windowsSystem {
      modules = [ {
        winpkgs.name = "ci";
        winpkgs.homes = [ self.windowsHomeConfigurations."$env:USERNAME@ci" ];
        windows.registry."HKLM\\SOFTWARE\\winpkgs-e2e".Word = "$word";
      } ];
    };
    windowsHomeConfigurations."$env:USERNAME@ci" = winpkgs.lib.homeConfiguration {
      modules = [ ({ pkgs, ... }: {
        winpkgs.name = "$env:USERNAME@ci";
        winpkgs.powershell.ensure = false;
        winpkgs.cli.flake = ''$cfg'';
        winpkgs.cli.nix = ''$nix'';
        winpkgs.groups = [ "Remote Desktop Users" ];
        home.file."e2e.txt".source = ./word.txt;
        $extra
      }) ];
    };
  };
}
"@)
    git -C $cfg add -A
}
git -C $cfg init -q
function Text { if (Test-Path "$HOME\e2e.txt") { [IO.File]::ReadAllText("$HOME\e2e.txt").Trim() } }

Write-Flake one
$cli = (Resolve-Path runtime/cli.ps1).Path
$first = @('-Flake', $cfg, '-Nix', $nix, '-System', 'ci', '-Home', "$env:USERNAME@ci")
Check 'first system switch, from a checkout' ((Run '1-system' { & pwsh -NoProfile -File $cli system switch @first }) -eq 0)
Check 'first home switch, from a checkout' ((Run '1-home' { & pwsh -NoProfile -File $cli home switch @first }) -eq 0)
Check 'file has the first content' ((Text) -ceq 'café one')
Check 'registry has the first value' ((Get-ItemProperty HKLM:\SOFTWARE\winpkgs-e2e -ErrorAction SilentlyContinue).Word -ceq 'one')
Check 'a lock file was written' (Test-Path "$cfg\flake.lock")

# From here on: the installed command, with no options.
$cmd = "$env:LOCALAPPDATA\winpkgs\bin\winpkgs.cmd"
Check 'the command is installed' (Test-Path $cmd)
Check 'plan afterwards exits 0' ((Run '2-plan' { & $cmd home plan }) -eq 0)
Check 'plan afterwards has nothing to do' (Quiet '2-plan')
Write-Flake two
Check 'home switch after a change' ((Run '3-home' { & $cmd home switch }) -eq 0)
Check 'system switch after a change' ((Run '3-system' { & $cmd system switch }) -eq 0)
Check 'file has the second content' ((Text) -ceq 'café two')
Check 'registry has the second value' ((Get-ItemProperty HKLM:\SOFTWARE\winpkgs-e2e -ErrorAction SilentlyContinue).Word -ceq 'two')
Check 'home rollback' ((Run '4-rollback' { & $cmd home rollback }) -eq 0)
Check 'file is back to the first content' ((Text) -ceq 'café one')
Check 'flake metadata' ((Run '5-metadata' { & $cmd flake metadata }) -eq 0)
Check 'flake update' ((Run '5-update' { & $cmd flake update }) -eq 0)
$null = Run '5-build' { & $cmd home build }
$built = Select-String -Path "$results\5-build.log" -Pattern '^[A-Z]:\\.*closure' | Select-Object -First 1
Check 'build leaves a closure and prints it' ([bool]$built -and (Test-Path "$($built.Line.Trim())\config.json"))

Write-Flake three 'programs.gh.enable = true;'
Check 'a config that needs a build is refused' ((Run '6-refused' { & $cmd home switch }) -ne 0)
Check '... naming the file' ([bool](Select-String -Path "$results\6-refused.log" -Pattern 'gh/config.yml' -SimpleMatch))
Check '... and changes nothing' ((Text) -ceq 'café one')
Write-Flake broken 'this is not nix'
Check 'a broken flake exits non-zero' ((Run '6-broken' { & $cmd home plan }) -ne 0)
if ($built) { Remove-Item -LiteralPath (Split-Path $built.Line.Trim()) -Recurse -Force }
Check 'no scratch directories left behind' (@(Get-ChildItem ([IO.Path]::GetTempPath()) -Filter 'winpkgs-*' -Directory).Count -eq 0)

Write-Flake four 'home.packages = [ pkgs.ripgrep ];'
Check 'WINGET home switch with a package' ((Run '7-winget' { & $cmd home switch }) -eq 0)
Check 'WINGET ripgrep is installed' ([bool](Get-ChildItem "$env:LOCALAPPDATA\Microsoft\WinGet" -Recurse -Filter rg.exe -ErrorAction SilentlyContinue))
exit 0
