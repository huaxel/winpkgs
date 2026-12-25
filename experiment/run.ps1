# Minimal reproduction of the store crash: which of these fail?
$ErrorActionPreference = 'Continue'; $PSNativeCommandUseErrorActionPreference = $false
New-Item -ItemType Directory -Force results | Out-Null
$nix = (Resolve-Path nix-bin/nix.exe).Path
$env:NIX_CONFIG = "experimental-features = nix-command flakes"
$ref = 'github:nix-systems/default/da67096a3b9bf56a91d16901293e51ba5b49a27e'
$bc = 'file:///' + ((Get-Location).Path -replace '\\', '/') + '/bc?compression=none'
$expr = "(builtins.getFlake ""$ref"").outPath"
$cases = [ordered]@{
    'flakeref-pure'        = @('eval', '--no-eval-cache', "$ref#lib", '--apply', 'x: 1')
    'metadata'             = @('flake', 'metadata', $ref)
    'getFlake-pure'        = @('eval', '--pure-eval', '--expr', $expr)
    'getFlake-impure'      = @('eval', '--impure', '--expr', $expr)
    'getFlake-dummy'       = @('eval', '--impure', '--store', 'dummy://?read-only=false', '--expr', $expr)
    'getFlake-folder'      = @('eval', '--impure', '--store', $bc, '--expr', $expr)
    'storeDir-exists-impure' = @('eval', '--impure', '--expr', 'builtins.pathExists builtins.storeDir')
}
foreach ($k in $cases.Keys) {
    $out = & $nix @($cases[$k]) 2>&1 | ForEach-Object { "$_" }
    $code = $LASTEXITCODE
    $why = $out | Where-Object { $_ -match 'Exception:|error:|^"|^true|^false|^1$' } | Select-Object -First 2
    "SUMMARY $k exit=$code :: $($why -join ' | ')" -replace '\x1b\[[0-9;]*m', '' | Tee-Object results/summary.txt -Append
}
exit 0
