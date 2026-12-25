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
        programs.helix = { enable = true; settings.theme = "gruvbox"; extraConfig = "[editor]\nmouse = false\n"; };
        programs.bat = { enable = true; config.theme = "Nord"; };
        programs.k9s = { enable = true; settings.k9s.refreshRate = 7; };
        programs.tealdeer = { enable = true; settings.display.compact = true; };
        programs.vscode = { enable = true; profiles.default.userSettings = { "editor.fontSize" = 17; "telemetry.telemetryLevel" = "off"; }; };
'@
Write-Flake $body
Check 'home switch with generated settings, no WSL, no build' ((Run '1-switch' @('home', 'switch')) -eq 0)
foreach ($v in 'XDG_CONFIG_HOME', 'BAT_CONFIG_DIR', 'K9S_CONFIG_DIR', 'TEALDEER_CONFIG_DIR') { $x = [Environment]::GetEnvironmentVariable($v, 'User'); if ($x) { Set-Item "env:$v" $x }; Say "$v=$x" }
$env:Path = [Environment]::GetEnvironmentVariable("Path", "User") + ";$env:Path"; [Console]::OutputEncoding = [Text.Encoding]::UTF8
$global:LASTEXITCODE = 0
function Ask([string]$name, [scriptblock]$what, [string]$expect) {
    # Errors apart: PowerShell's quote the line they come from, and $expect with it.
    $ok = $true; $out = ''
    try { $out = (& $what 2>"$results\ask-$($name -replace ':').err" | Out-String); $ok = $? -and $LASTEXITCODE -eq 0 } catch { $ok = $false; $out = "threw: $($_.Exception.Message)"; $expect = "`0" }
    Set-Content "$results\ask-$($name -replace ':').log" $out
    Check "$name reads its settings" ($ok -and $out.Contains($expect))
}
Ask 'CONTROL (must fail)' { nosuchprogram 'OK>' } 'OK>'
$roam = $env:APPDATA
Ask 'bat: directory' { bat --config-dir } "$roam\bat"
Ask 'bat: theme from its config' { bat --diagnostic } 'Nord'
Ask 'k9s: file' { k9s info } "k9s\config.yaml"
Say "k9s info: $((Get-Content "$results\ask-k9s file.log" -ErrorAction SilentlyContinue) -join ' | ')"
Ask 'tealdeer: file' { tldr --show-paths } "$roam\tealdeer"
Ask 'helix: file' { hx --health } "$roam\helix\config.toml"
foreach ($v in 'BAT_CONFIG_DIR', 'K9S_CONFIG_DIR', 'TEALDEER_CONFIG_DIR') { $x = [Environment]::GetEnvironmentVariable($v, 'User'); Check "$v is ours after Scoop installed ($x)" ($x -like "$roam*") }
$code = Get-ChildItem "$env:LOCALAPPDATA\Programs\Microsoft VS Code", "$env:ProgramFiles\Microsoft VS Code" -Filter Code.exe -ErrorAction SilentlyContinue | Select-Object -First 1
Check "VS Code came from winget, and is not portable ($($code.FullName))" ([bool]$code -and -not (Test-Path (Join-Path $code.DirectoryName 'data')))
if ($code) {
    $p = Start-Process $code.FullName -PassThru; Start-Sleep 40
    Get-ChildItem "$roam\Code" -ErrorAction SilentlyContinue | ForEach-Object Name | Set-Content "$results\code-dir.txt"
    Check 'VS Code, started, uses the directory the settings are in' ((Test-Path "$roam\Code\logs") -and (Test-Path "$roam\Code\User\settings.json"))
    Get-Process Code -ErrorAction SilentlyContinue | Stop-Process -Force; Start-Sleep 3
}
Check 'VS Code settings are intact' ((Get-Content "$roam\Code\User\settings.json" -Raw | ConvertFrom-Json).'editor.fontSize' -eq 17)
$null = Run '2-plan' @('home', 'plan'); Check 'plan afterwards has nothing to do' (Quiet '2-plan')
Copy-Item "$env:APPDATA\gh\config.yml", "$env:APPDATA\jj\config.toml", "$env:APPDATA\starship.toml", "$env:APPDATA\fastfetch\config.jsonc" $results -ErrorAction SilentlyContinue
exit 0
