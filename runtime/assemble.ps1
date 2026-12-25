#Requires -Version 5.1
<#
.SYNOPSIS
    Assemble a closure from an evaluated manifest, without building anything.

.DESCRIPTION
    `nix build` of a configuration's toplevel copies files into place with a
    POSIX shell, which a Nix running natively on Windows does not have. This
    does the same from `config.system.build.manifest`, which takes evaluation
    alone:

      nix eval --json <flake>#<configuration>.config.system.build.manifest > m.json
      assemble.ps1 -Manifest m.json -Out closure
      closure\runtime\winpkgs.ps1 plan -Config closure\config.json

    What only a build can produce (a file some derivation makes, a font that is
    more than its archive, the WSL distro) is listed in the manifest, and refused here by
    name: a closure is assembled whole or not at all.

    Only the module's JSON reader is used, so this runs wherever PowerShell does.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Manifest,
    # The closure to create. Must not exist.
    [Parameter(Mandatory)][string]$Out,
    # Put before every source path: \\wsl.localhost\NixOS when the manifest was
    # evaluated in a distro and is assembled on Windows.
    [string]$SourceRoot = '',
    # The folder a manifest was evaluated into with
    # `nix eval --store file:///<folder>?compression=none`: sources are unpacked
    # from the archives there rather than read from a store on disk.
    [string]$Store,
    # A nix.exe to unpack a font's .tar.xz with. Without one it is `tar`, which
    # on Windows 10 does not know xz.
    [string]$Nix
)

$ErrorActionPreference = 'Stop'
. ([IO.Path]::Combine($PSScriptRoot, 'WinPkgs', 'Private', 'Json.ps1'))

function Get-EntryPath([string]$Name, [string]$Under = 'files') {
    # A single name under files (or fonts): nothing in a manifest may write
    # elsewhere.
    if (-not $Name -or $Name -in '.', '..' -or $Name -match '[\\/:]') { throw "Invalid file name in manifest: '$Name'" }
    return [IO.Path]::Combine($Out, $Under, $Name)
}

function Get-Text($Value, [string]$What) {
    # pwsh's JSON reader turns a string that is exactly an ISO date into a
    # DateTime. Its spelling is lost by then, so refuse rather than guess.
    if ($Value -isnot [string]) { throw "$What was not read back as text (got $($Value.GetType().Name))" }
    return $Value
}

# --- Nix archives: what a store folder keeps a path as. A sequence of strings,
# each a 64-bit length, the bytes, and zeros up to a multiple of eight.

function Read-ArchiveBytes([IO.BinaryReader]$Reader) {
    $length = $Reader.ReadUInt64()
    if ($length -gt [int]::MaxValue) { throw 'Archive entry too large' }
    $bytes = $Reader.ReadBytes([int]$length)
    if ($bytes.Length -ne $length) { throw 'Archive ends early' }
    $null = $Reader.ReadBytes((8 - $length % 8) % 8)
    return , $bytes
}

function Read-ArchiveString([IO.BinaryReader]$Reader) {
    return [Text.Encoding]::UTF8.GetString((Read-ArchiveBytes $Reader))
}

function Assert-ArchiveString([IO.BinaryReader]$Reader, [string]$Expected) {
    $got = Read-ArchiveString $Reader
    if ($got -cne $Expected) { throw "Malformed archive: expected '$Expected', got '$got'" }
}

function Expand-ArchiveNode([IO.BinaryReader]$Reader, [string]$Path) {
    foreach ($t in '(', 'type') { Assert-ArchiveString $Reader $t }
    $type = Read-ArchiveString $Reader
    switch -CaseSensitive ($type) {
        'regular' {
            $tag = Read-ArchiveString $Reader
            if ($tag -ceq 'executable') { Assert-ArchiveString $Reader ''; $tag = Read-ArchiveString $Reader }
            # An empty file may leave its contents out.
            if ($tag -ceq ')') { [IO.File]::WriteAllBytes($Path, [byte[]]@()); return }
            if ($tag -cne 'contents') { throw "Malformed archive: '$tag' in a file" }
            [IO.File]::WriteAllBytes($Path, (Read-ArchiveBytes $Reader))
            Assert-ArchiveString $Reader ')'
        }
        'directory' {
            $null = [IO.Directory]::CreateDirectory($Path)
            while (($tag = Read-ArchiveString $Reader) -cne ')') {
                if ($tag -cne 'entry') { throw "Malformed archive: '$tag' in a directory" }
                foreach ($t in '(', 'name') { Assert-ArchiveString $Reader $t }
                $name = Read-ArchiveString $Reader
                if (-not $name -or $name -in '.', '..' -or $name -match '[\\/:]') { throw "Archive has a file name Windows cannot: '$name'" }
                Assert-ArchiveString $Reader 'node'
                Expand-ArchiveNode $Reader ([IO.Path]::Combine($Path, $name))
                Assert-ArchiveString $Reader ')'
            }
        }
        default { throw "Cannot unpack a $type ($Path)" }
    }
}

$script:Unpacked = @{}
function Expand-StorePath([string]$Source, [string]$Store = $script:Store) {
    # <store>/<hash>-<name>/<rest> -> <rest> in that path, unpacked once. The
    # store is not spelled out: this file is installed with the runtime, and a
    # build refuses files that name it.
    if ($Source -notmatch '^/.+?/([0-9a-z]{32})-[^/]+(/.*)?$') { throw "Not a store path: $Source" }
    $hash = $Matches[1]; $rest = $Matches[2]
    if (-not $script:Unpacked.ContainsKey($hash)) {
        $info = Join-Path $Store "$hash.narinfo"
        if (-not (Test-Path -LiteralPath $info -PathType Leaf)) { throw "$Source is not in $Store" }
        $url = @([IO.File]::ReadAllLines($info) | Where-Object { $_ -match '^URL: (nar/[0-9a-z]+\.nar)$' } | ForEach-Object { $_.Substring(5) })
        if ($url.Count -ne 1) { throw "$info names no uncompressed archive (evaluate with ?compression=none)" }
        $to = Join-Path $script:Scratch $hash
        $reader = New-Object IO.BinaryReader ([IO.File]::OpenRead((Join-Path $Store $url[0])))
        try {
            Assert-ArchiveString $reader 'nix-archive-1'
            Expand-ArchiveNode $reader $to
        } finally { $reader.Dispose() }
        $script:Unpacked[$hash] = $to
    }
    return $script:Unpacked[$hash] + $rest
}

function Get-Source([string]$Source) {
    $from = if ($Store) { Expand-StorePath $Source } else { $SourceRoot + $Source }
    if (-not (Test-Path -LiteralPath $from)) { throw "Source not found: $from" }
    return $from
}

function Copy-Source([string]$Source, [string]$Destination) {
    $from = Get-Source $Source
    Copy-Item -LiteralPath $from -Destination $Destination -Recurse -Force
}

function Expand-Archive([string]$Path, [string]$Name) {
    # A tar archive, whose hash evaluation has checked, to a directory.
    $to = Join-Path $script:Scratch "font-$Name"
    $null = New-Item -ItemType Directory -Path $to
    # Under a plain name: a store folder keeps it without its extension.
    $archive = Join-Path $script:Scratch "font-$Name.tar.xz"
    Copy-Item -LiteralPath $Path -Destination $archive
    if (-not $Nix) {
        & tar -xf $archive -C $to
        if ($LASTEXITCODE -ne 0) { throw "tar could not unpack the archive of font $Name (exit $LASTEXITCODE)" }
        return $to
    }
    $url = { param($p) 'file:///' + ((($p -replace '\\', '/').TrimStart('/') -split '/' | ForEach-Object { [Uri]::EscapeDataString($_) -replace '%3A', ':' }) -join '/') }
    $path = & $Nix eval --impure --raw --extra-experimental-features nix-command --store "$(& $url $to)?compression=none" --expr "`"`${builtins.fetchTarball ''$(& $url $archive)''}`""
    if ($LASTEXITCODE -ne 0) { throw "$Nix could not unpack the archive of font $Name (exit $LASTEXITCODE)" }
    return Expand-StorePath "$path" $to
}

function Copy-Font($Font) {
    $name = [string]$Font['name']
    $to = Get-EntryPath $name 'fonts'
    $from = if ($Font['archive']) { Expand-Archive (Get-Source $Font['archive']) $name } else { Get-Source $Font['source'] }
    $from = (Resolve-Path -LiteralPath $from).ProviderPath.TrimEnd('\', '/')
    $skip = if ($Font['without']) { (Join-Path $from $Font['without']) + [IO.Path]::DirectorySeparatorChar }
    if ($Font['directory']) { $from = (Resolve-Path -LiteralPath (Join-Path $from $Font['directory'])).ProviderPath }
    # What the package installs, `*` staying within a directory as in a shell;
    # nothing named is everything.
    $wanted = @(@($Font['files']) | Where-Object { $_ } | ForEach-Object { '^' + ([regex]::Escape($_) -replace '\\\*', '[^/]*') + '$' })
    $null = New-Item -ItemType Directory -Path $to -Force
    $count = 0
    foreach ($file in Get-ChildItem -LiteralPath $from -Recurse -File -Force) {
        if ($file.Extension -notin '.ttf', '.otf', '.ttc') { continue }
        if ($skip -and $file.FullName.StartsWith([IO.Path]::GetFullPath($skip), [StringComparison]::Ordinal)) { continue }
        $relative = $file.FullName.Substring($from.Length + 1) -replace '\\', '/'
        if ($wanted.Count -and -not @($wanted | Where-Object { $relative -cmatch $_ }).Count) { continue }
        $target = Join-Path $to $file.Name
        if (Test-Path -LiteralPath $target) { throw "Font $name contains two files named $($file.Name)" }
        Copy-Item -LiteralPath $file.FullName -Destination $target
        $count++
    }
    if (-not $count) { throw "Font $name has no font files" }
}

$Manifest = (Resolve-Path -LiteralPath $Manifest).ProviderPath
$Out = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Out)
if (Test-Path -LiteralPath $Out) { throw "Already exists: $Out" }
if ($Store) {
    if ($SourceRoot) { throw 'Give -Store or -SourceRoot, not both' }
    $Store = (Resolve-Path -LiteralPath $Store).ProviderPath
}
$script:Scratch = Join-Path ([IO.Path]::GetTempPath()) ('winpkgs-' + [Guid]::NewGuid().ToString('N'))

$m = [IO.File]::ReadAllText($Manifest) | ConvertFrom-WinPkgsJson
if ($m['version'] -ne 1) { throw "Unsupported manifest version '$($m['version'])' (this script understands version 1)" }

$needsBuild = @($m['needsBuild'])
if ($needsBuild.Count) {
    throw ("This configuration needs a build and cannot be assembled from evaluation alone:`n" +
        (($needsBuild | ForEach-Object { "  $_" }) -join "`n"))
}

$utf8 = New-Object Text.UTF8Encoding $false
try {
    New-Item -ItemType Directory -Path ([IO.Path]::Combine($Out, 'files')) -Force | Out-Null
    New-Item -ItemType Directory -Path $script:Scratch | Out-Null
    # The document travels as a string so that it is written exactly as Nix
    # serialised it, not as this PowerShell would.
    [IO.File]::WriteAllText([IO.Path]::Combine($Out, 'config.json'), (Get-Text $m['document'] 'The document'), $utf8)
    Copy-Source -Source $m['runtime'] -Destination ([IO.Path]::Combine($Out, 'runtime'))

    foreach ($f in @($m['files'])) {
        $path = Get-EntryPath $f['name']
        if ($f.ContainsKey('text')) {
            [IO.File]::WriteAllText($path, (Get-Text $f['text'] $f['target']), $utf8)
        } else {
            Copy-Source -Source $f['source'] -Destination $path
        }
    }

    foreach ($font in @($m['fonts'] | Where-Object { $_ })) { Copy-Font $font }

    # The build's own refusal: a file naming something that is not on the
    # machine. Text files only, as `grep -I` has it; compared byte for byte.
    $latin1 = [Text.Encoding]::GetEncoding(28591)
    $problems = @()
    foreach ($rule in @($m['forbidden'])) {
        $needle = $latin1.GetString($utf8.GetBytes([string]$rule['needle']))
        $bad = @(foreach ($f in @($m['files'])) {
            $path = Get-EntryPath $f['name']
            $items = if (Test-Path -LiteralPath $path -PathType Container) { @(Get-ChildItem -LiteralPath $path -Recurse -File -Force) } else { @(Get-Item -LiteralPath $path -Force) }
            foreach ($item in $items) {
                $content = $latin1.GetString([IO.File]::ReadAllBytes($item.FullName))
                if ($content.IndexOf([char]0) -lt 0 -and $content.IndexOf($needle, [StringComparison]::Ordinal) -ge 0) { $f['target']; break }
            }
        })
        if ($bad.Count) { $problems += "These files reference $($rule['why']):`n" + (($bad | ForEach-Object { "  $_" }) -join "`n") + "`n$($rule['hint'])" }
    }
    if ($problems.Count) { throw ($problems -join "`n") }
} catch {
    if (Test-Path -LiteralPath $Out) { Remove-Item -LiteralPath $Out -Recurse -Force }
    throw
} finally {
    if (Test-Path -LiteralPath $script:Scratch) { Remove-Item -LiteralPath $script:Scratch -Recurse -Force }
}
Write-Output $Out
