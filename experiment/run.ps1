$ErrorActionPreference = 'Continue'; $PSNativeCommandUseErrorActionPreference = $false
New-Item -ItemType Directory -Force results | Out-Null
$nix = (Resolve-Path nix-bin/nix.exe).Path
$env:NIX_CONFIG = "experimental-features = nix-command flakes"
$work = 'C:\w'; New-Item -ItemType Directory -Force $work | Out-Null
foreach ($dir in 'C:\cfg', 'C:\my cfg', 'D:\cfg') {
    New-Item -ItemType Directory -Force "$dir\sub" | Out-Null
    [IO.File]::WriteAllText("$dir\flake.nix", '{ inputs.sys.url = "github:nix-systems/default/da67096a3b9bf56a91d16901293e51ba5b49a27e"; outputs = { self, sys }: { x."a b@c" = { v = builtins.readFile ./sub/f.txt; s = "${./sub}"; n = builtins.length (import sys); }; }; }')
    [IO.File]::WriteAllText("$dir\sub\f.txt", 'hi')
    git -C $dir init -q; git -C $dir add -A; git -C $dir -c user.name=t -c user.email=t@t commit -qm x
    [IO.File]::WriteAllText("$dir\sub\f.txt", 'dirty')
}
Set-Location $work
$refs = @()
foreach ($d in 'C:/cfg', 'C:/my cfg', 'C:/my%20cfg', 'D:/cfg') { $refs += "path:$d", "path:/$d", "path:///$d", "git+file:$d", "git+file:///$d", $d }
$i = 0
foreach ($r in $refs) {
    $i++
    [IO.File]::WriteAllText("$work\e.nix", "(builtins.getFlake ""$r"").x.""a b@c""")
    $out = & $nix eval --no-eval-cache --impure --store "file:///C:/w/bc$i`?compression=none" --json --file e.nix 2>&1 | ForEach-Object { "$_" }
    $c = $LASTEXITCODE
    $why = $out | Where-Object { $_ -match 'Exception:|error: .+|^\{' } | Select-Object -Last 1
    ("SUMMARY [$r] exit=$c :: $why" -replace '\x1b\[[0-9;]*m', '') | Tee-Object D:\a\winpkgs\winpkgs\results\summary.txt -Append
}
exit 0
