# Generated settings files, written without a build, read by the programs they are for.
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


& powershell -NoProfile -ExecutionPolicy Bypass -File runtime\bootstrap.ps1 *> "$results\0-bootstrap.log"
$body = @'
        winpkgs.backend = "scoop";
        programs.git.enable = true;
        programs.btop = { enable = true; settings = { vim_keys = true; update_ms = 1234; }; };
        home.packages = [ pkgs.nerd-fonts.jetbrains-mono pkgs.inter pkgs.roboto pkgs.hack-font ];
'@
Write-Flake $body
function Families { Add-Type -AssemblyName System.Drawing; (New-Object System.Drawing.Text.InstalledFontCollection).Families.Name }
$before = & powershell -NoProfile -Command "Add-Type -AssemblyName System.Drawing; (New-Object System.Drawing.Text.InstalledFontCollection).Families.Name"
Check 'none of the fonts are there before' (@($before | Where-Object { $_ -match 'JetBrainsMono|^Inter|^Hack' }).Count -eq 0)
Check 'home switch with fonts, no WSL, no build' ((Run '1-switch' @('home', 'switch')) -eq 0)
$after = & powershell -NoProfile -Command "Add-Type -AssemblyName System.Drawing; (New-Object System.Drawing.Text.InstalledFontCollection).Families.Name"
$after | Set-Content "$results\families.txt"
foreach ($f in 'JetBrainsMono Nerd Font', 'Inter Variable', 'Hack') { Check "Windows lists the font $f" ($after -contains $f) }
$files = @(Get-ChildItem "$env:LOCALAPPDATA\Microsoft\Windows\Fonts" -ErrorAction SilentlyContinue)
Say "font files: $($files.Count)"
Check 'every file the packages have: 96 + 3 + 20 + 4' ($files.Count -eq 123)
$link = "$scoop\apps\btop\current\btop.conf"
Check 'btop has our settings beside its program' ((Get-Content $link -Raw -ErrorAction SilentlyContinue) -match 'update_ms = 1234')
$null = Run '2-plan' @('home', 'plan'); Check 'plan afterwards has nothing to do' (Quiet '2-plan')
Write-Flake ($body -replace '1234', '4321' -replace ' pkgs.hack-font', '')
Check 'change btop, drop a font' ((Run '3-switch' @('home', 'switch')) -eq 0)
Check 'btop sees the change through the link' ((Get-Content $link -Raw -ErrorAction SilentlyContinue) -match 'update_ms = 4321')
Check 'Hack is gone, the rest is not' (@(Get-ChildItem "$env:LOCALAPPDATA\Microsoft\Windows\Fonts").Count -eq 119)

# The repository's own example, refused until now for its font and gh's settings.
[IO.File]::WriteAllText("$cfg\flake.nix", "{ inputs.winpkgs.url = `"github:huaxel/winpkgs/$env:WINPKGS_REV`"; outputs = { winpkgs, ... }: { windowsHomeConfigurations.`"$env:USERNAME@ci`" = winpkgs.lib.homeConfiguration { modules = [ `"`${winpkgs}/example/home.nix`" ]; }; }; }")
$null = Run '4-example' @('home', 'plan'); Check 'the example home configuration plans' ([bool](Select-String -Path "$results\4-example.log" -Pattern 'to create') -and [bool](Select-String -Path "$results\4-example.log" -Pattern '^exit=0'))
exit 0
