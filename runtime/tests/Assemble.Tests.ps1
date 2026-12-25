# runtime/assemble.ps1 against hand-written manifests. That it makes the closure
# `nix build` makes is the flake's `manifest` check; this is what that cannot
# say from Linux: Windows paths, and Windows PowerShell 5.1.
BeforeAll {
    $script:Assemble = [IO.Path]::Combine($PSScriptRoot, '..', 'assemble.ps1')
    $script:Runtime = Join-Path $TestDrive 'src-runtime'
    New-Item -ItemType Directory -Path $Runtime | Out-Null
    Set-Content -LiteralPath (Join-Path $Runtime 'winpkgs.ps1') -Value 'stub'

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

    It 'refuses a name that would leave files: <_>' -ForEach '..\x', '../x', '..', 'C:x', '' {
        { & $Assemble -Manifest (Write-Manifest @{ files = @(@{ name = $_; target = 't'; text = 't' }) }) -Out $Out } | Should -Throw '*Invalid file name*'
    }

    It 'leaves an existing directory alone' {
        New-Item -ItemType Directory -Path $Out | Out-Null
        { & $Assemble -Manifest (Write-Manifest) -Out $Out } | Should -Throw '*Already exists*'
        $Out | Should -Exist
    }
}
