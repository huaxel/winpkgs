# runtime/assemble.ps1 against hand-written manifests. That it makes the closure
# `nix build` makes is the flake's `manifest` check; this is what that cannot
# say from Linux: Windows paths, and Windows PowerShell 5.1.
BeforeAll {
    $script:Assemble = [IO.Path]::Combine($PSScriptRoot, '..', 'assemble.ps1')
    $script:Runtime = Join-Path $TestDrive 'src-runtime'
    New-Item -ItemType Directory -Path $Runtime | Out-Null
    Set-Content -LiteralPath (Join-Path $Runtime 'winpkgs.ps1') -Value 'stub'

    # A store folder holding one path, whose archive is these strings.
    function Write-Store([object[]]$Strings) {
        $store = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path (Join-Path $store 'nar') -Force | Out-Null
        $stream = New-Object IO.MemoryStream
        $writer = New-Object IO.BinaryWriter $stream
        foreach ($s in $Strings) {
            [byte[]]$bytes = @()
            if ($s -is [byte[]]) { $bytes = $s } elseif ($s) { $bytes = [Text.Encoding]::UTF8.GetBytes($s) }
            $writer.Write([uint64]$bytes.Length); $writer.Write($bytes, 0, $bytes.Length)
            for ($i = $bytes.Length; $i % 8; $i++) { $writer.Write([byte]0) }
        }
        [IO.File]::WriteAllBytes([IO.Path]::Combine($store, 'nar', 'x.nar'), $stream.ToArray())
        Set-Content -LiteralPath (Join-Path $store "$Hash.narinfo") -Value "StorePath: /nix/store/$Hash-src", 'URL: nar/x.nar'
        return $store
    }
    $script:Hash = 'l809cqj6r06vdhj744pszlzlf1jki7gv'
    function Get-Entry([string]$Name, [object[]]$Node) { @('entry', '(', 'name', $Name, 'node') + $Node + @(')') }
    $script:FileNode = @('(', 'type', 'regular', 'contents', 'hello', ')')

    function Write-Manifest([hashtable]$With = @{}) {
        $m = @{ version = 1; document = '{"version":2}'; runtime = $Runtime; files = @(); forbidden = @(); needsBuild = @() }
        foreach ($k in $With.Keys) { $m[$k] = $With[$k] }
        $path = Join-Path $TestDrive 'manifest.json'
        [IO.File]::WriteAllText($path, (ConvertTo-Json $m -Depth 6))
        return $path
    }
}

Describe 'assemble.ps1' {
    BeforeEach { $script:Out = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N')) }

    It 'writes text exactly: no BOM, no added newline, non-ASCII as UTF-8' {
        $text = "caf$([char]0xe9)`nend"
        & $Assemble -Manifest (Write-Manifest @{ files = @(@{ name = '0-a'; target = 'a'; text = $text }) }) -Out $Out | Should -Be $Out
        $bytes = [IO.File]::ReadAllBytes([IO.Path]::Combine($Out, 'files', '0-a'))
        ($bytes -join ',') | Should -Be ('99,97,102,195,169,10,101,110,100')
        [IO.File]::ReadAllText((Join-Path $Out 'config.json')) | Should -Be '{"version":2}'
        Join-Path (Join-Path $Out 'runtime') 'winpkgs.ps1' | Should -Exist
    }

    It 'copies a source found under -SourceRoot' {
        Set-Content -LiteralPath (Join-Path $TestDrive 's.txt') -Value 's'
        $sep = [IO.Path]::DirectorySeparatorChar
        $m = Write-Manifest @{ runtime = "${sep}src-runtime"; files = @(@{ name = '0-s'; target = 's'; source = "${sep}s.txt" }) }
        & $Assemble -Manifest $m -Out $Out -SourceRoot (Get-Item -LiteralPath $TestDrive).FullName
        [IO.Path]::Combine($Out, 'files', '0-s') | Should -Exist
    }

    It 'unpacks sources from a store folder: binary, empty, executable and nested files' {
        $store = Write-Store (@('nix-archive-1', '(', 'type', 'directory') +
            (Get-Entry 'bin' @('(', 'type', 'regular', 'contents', [byte[]](0, 255, 13, 10, 26), ')')) +
            (Get-Entry 'empty' @('(', 'type', 'regular', ')')) +
            (Get-Entry 'run' (@('(', 'type', 'directory') + (Get-Entry 'x.ps1' @('(', 'type', 'regular', 'executable', '', 'contents', 'hello', ')')) + @(')'))) +
            @(')'))
        $m = Write-Manifest @{ runtime = "/nix/store/$Hash-src/run"; files = @(@{ name = '0-all'; target = 't'; source = "/nix/store/$Hash-src" }) }
        & $Assemble -Manifest $m -Out $Out -Store $store
        $all = [IO.Path]::Combine($Out, 'files', '0-all')
        ([IO.File]::ReadAllBytes((Join-Path $all 'bin')) -join ',') | Should -Be '0,255,13,10,26'
        (Get-Item -LiteralPath (Join-Path $all 'empty')).Length | Should -Be 0
        [IO.File]::ReadAllText([IO.Path]::Combine($Out, 'runtime', 'x.ps1')) | Should -Be 'hello'
    }

    It 'refuses an archive entry named <_>' -ForEach '..', '..\x', '../x', 'C:x' {
        $store = Write-Store (@('nix-archive-1', '(', 'type', 'directory') + (Get-Entry $_ $FileNode) + @(')'))
        { & $Assemble -Manifest (Write-Manifest @{ runtime = "/nix/store/$Hash-src" }) -Out $Out -Store $store } | Should -Throw '*file name Windows cannot*'
        $Out | Should -Not -Exist
    }

    It 'refuses a truncated archive, and a source the store lacks' {
        $store = Write-Store 'nix-archive-1', '(', 'type', 'directory'
        { & $Assemble -Manifest (Write-Manifest @{ runtime = "/nix/store/$Hash-src" }) -Out $Out -Store $store } | Should -Throw
        { & $Assemble -Manifest (Write-Manifest @{ runtime = "/nix/store/$('a' * 32)-src" }) -Out $Out -Store $store } | Should -Throw '*is not in*'
        $Out | Should -Not -Exist
    }

    It 'refuses what needs a build, by name, and creates nothing' {
        { & $Assemble -Manifest (Write-Manifest @{ needsBuild = @('font f') }) -Out $Out } | Should -Throw '*font f*'
        $Out | Should -Not -Exist
    }

    It 'refuses a forbidden reference and removes the half-made closure' {
        $m = Write-Manifest @{
            files     = @(@{ name = '0-a'; target = 'the-target'; text = 'see /nix/store/x' })
            forbidden = @(@{ needle = '/nix/store/'; why = 'the store'; hint = 'do not' })
        }
        { & $Assemble -Manifest $m -Out $Out } | Should -Throw '*the store*the-target*do not*'
        $Out | Should -Not -Exist
    }

    Context 'fonts' {
        BeforeAll {
            $script:FontTree = Join-Path $TestDrive 'font-src'
            foreach ($f in 'otf/A.otf', 'otf/deep/B.otf', 'ttf/C.TTF', 'extras/D.ttf', 'extras-not/E.ttc', 'web/F.woff2') {
                $path = Join-Path $FontTree $f
                New-Item -ItemType Directory -Path (Split-Path -Parent $path) -Force | Out-Null
                Set-Content -LiteralPath $path -Value $f
            }
            function Get-Assembled([hashtable]$Font) {
                $Font['name'] = 'f'
                & $Assemble -Manifest (Write-Manifest @{ fonts = @($Font) }) -Out $Out | Out-Null
                return (@(Get-ChildItem -LiteralPath ([IO.Path]::Combine($Out, 'fonts', 'f')) | ForEach-Object Name | Sort-Object) -join ' ')
            }
        }
        It 'takes every font file, flat' {
            Get-Assembled @{ source = $FontTree; files = @() } | Should -Be 'A.otf B.otf C.TTF D.ttf E.ttc'
        }
        It 'takes what the patterns name, within one directory' {
            Get-Assembled @{ source = $FontTree; files = @('otf/*.otf', 'web/*') } | Should -Be 'A.otf'
        }
        It 'leaves a removed directory out, and goes into another' {
            Get-Assembled @{ source = $FontTree; files = @(); without = 'extras' } | Should -Be 'A.otf B.otf C.TTF E.ttc'
            $script:Out = "$Out-2"
            Get-Assembled @{ source = $FontTree; files = @('*.otf'); directory = 'otf' } | Should -Be 'A.otf'
        }
        It 'unpacks an archive' {
            $archive = Join-Path $TestDrive 'an archive'
            & tar -cf $archive -C $FontTree otf
            Get-Assembled @{ archive = $archive; files = @() } | Should -Be 'A.otf B.otf'
        }
        It 'refuses a font without files, or with two of one name, and leaves nothing' {
            { Get-Assembled @{ source = $FontTree; files = @('none/*') } } | Should -Throw '*has no font files*'
            $twice = Join-Path $TestDrive 'twice'
            foreach ($d in 'a', 'b') { New-Item -ItemType Directory -Path (Join-Path $twice $d) -Force | Out-Null; Set-Content -LiteralPath (Join-Path (Join-Path $twice $d) 'X.ttf') -Value $d }
            { Get-Assembled @{ source = $twice; files = @() } } | Should -Throw '*two files named X.ttf*'
            Test-Path -LiteralPath $Out | Should -BeFalse
        }
    }

    It 'refuses a name that would leave files: <_>' -ForEach '..\x', '../x', '..', 'C:x', '' {
        { & $Assemble -Manifest (Write-Manifest @{ files = @(@{ name = $_; target = 't'; text = 't' }) }) -Out $Out } | Should -Throw '*Invalid file name*'
    }

    It 'leaves an existing directory alone' {
        New-Item -ItemType Directory -Path $Out | Out-Null
        { & $Assemble -Manifest (Write-Manifest) -Out $Out } | Should -Throw '*Already exists*'
        $Out | Should -Exist
    }
}
