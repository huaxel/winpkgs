# Every code block of "Without WSL" in docs/content/installation.md, as written.
$ErrorActionPreference = 'Continue'; $PSNativeCommandUseErrorActionPreference = $false
New-Item -ItemType Directory -Force results | Out-Null
$results = (Resolve-Path results).Path; $summary = "$results\summary.txt"
function Check([string]$what, [bool]$ok) { "SUMMARY $(if ($ok) { 'PASS' } else { 'FAIL' }) $what" | Tee-Object $summary -Append | Write-Host }
$text = [IO.File]::ReadAllText((Resolve-Path docs/content/installation.md).Path) -replace "`r", ''
$section = [regex]::Match($text, '(?s)\n## Without WSL \(experimental\)\n(.*?)\n## ').Groups[1].Value
$blocks = @([regex]::Matches($section, '(?s)```(powershell|nix)\n(.*?)```') | ForEach-Object { @{ kind = $_.Groups[1].Value; text = $_.Groups[2].Value } })
Check "the guide has its blocks: $($blocks.kind -join ' ')" (($blocks.kind -join ' ') -eq 'powershell nix powershell')
New-Item -ItemType Directory "$HOME\config" | Out-Null
[IO.File]::WriteAllText("$HOME\config\flake.nix", $blocks[1].text)
# One Windows PowerShell 5.1 session, as a person would have.
$session = "Set-ExecutionPolicy -Scope Process Default -Force`n" + $blocks[0].text + "`n'HASH ' + (Get-FileHash `$zip).Hash`n" + $blocks[2].text
[IO.File]::WriteAllText("$results\session.ps1", $session, (New-Object Text.UTF8Encoding $true))
Get-Content "$results\session.ps1" -Raw | & powershell -NoProfile -Command - *> "$results\session.log"
Get-Content "$results\session.log" | Write-Host
$sums = (Invoke-WebRequest https://github.com/huaxel/winpkgs/releases/download/nix-windows-20261224/SHA256SUMS).Content
if ($sums -is [byte[]]) { $sums = [Text.Encoding]::ASCII.GetString($sums) }
$hash = (Select-String -Path "$results\session.log" -Pattern '^HASH (\w{64})').Matches[0].Groups[1].Value
Check 'the download has the published hash' ([bool]$hash -and $sums -match "(?i)$hash  nix-windows-20261224-x86_64\.zip")
$log = Get-Content "$results\session.log" -Raw
Check 'plan listed, switch applied, no errors' ($log -match '\d+ to create' -and $log -match 'generation 1' -and $log -notmatch 'Exception|failed to')
Check 'JetBrains Mono installed' (@(Get-ChildItem "$env:LOCALAPPDATA\Microsoft\Windows\Fonts" -Filter 'JetBrains*' -ErrorAction SilentlyContinue).Count -gt 0)
# The next terminal: PATH as it is now registered, and only the command.
$env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User')
foreach ($p in 'rg', 'starship') { Check "$p runs" ([bool](Get-Command $p -ErrorAction SilentlyContinue) -and [bool](& $p --version)) }
& cmd /c "winpkgs home switch" *> "$results\2.log"; $c = $LASTEXITCODE; Get-Content "$results\2.log" | Write-Host
Check "winpkgs home switch, from cmd, with nothing named (exit $c)" ($c -eq 0 -and (Select-String -Path "$results\2.log" -Pattern 'already in desired state' -Quiet))
& cmd /c "winpkgs flake update winpkgs/scoop-main" *> "$results\3.log"; Check "winpkgs flake update (exit $LASTEXITCODE)" ($LASTEXITCODE -eq 0)
exit 0
