# The state directory on its own, without an apply.
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '..\WinPkgs') -Force
}

Describe 'the system state directory is writable by administrators only' {
    BeforeAll {
        $Dir = Join-Path $TestDrive 'system'
        & (Get-Module WinPkgs) { param($d) Protect-WinPkgsStateDir -Path $d } $Dir
        function Grants {
            $grants = @{}
            foreach ($r in (Get-Acl -LiteralPath $Dir).GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier])) {
                $grants[$r.IdentityReference.Value] = $r
            }
            return $grants
        }
    }

    AfterAll {
        # The test user may be neither SYSTEM nor an administrator; as the
        # directory's owner it can still put the inherited ACL back, so the
        # test drive can be cleaned up.
        icacls.exe $Dir /reset /q | Out-Null
    }

    It 'no longer inherits what %ProgramData% grants every user' {
        (Get-Acl -LiteralPath $Dir).AreAccessRulesProtected | Should -BeTrue
        @((Grants).Keys | Sort-Object) | Should -Be @('S-1-5-18', 'S-1-5-32-544', 'S-1-5-32-545')
    }

    It 'gives SYSTEM and Administrators full control, Users read and execute, all the way down' {
        $grants = Grants
        $full = [Security.AccessControl.FileSystemRights]::FullControl
        $grants['S-1-5-18'].FileSystemRights -band $full | Should -Be $full
        $grants['S-1-5-32-544'].FileSystemRights -band $full | Should -Be $full
        $users = $grants['S-1-5-32-545'].FileSystemRights
        $users -band [Security.AccessControl.FileSystemRights]::ReadAndExecute | Should -Be ([Security.AccessControl.FileSystemRights]::ReadAndExecute)
        $users -band [Security.AccessControl.FileSystemRights]::Write | Should -Be 0
        foreach ($r in $grants.Values) {
            $r.InheritanceFlags | Should -Be ([Security.AccessControl.InheritanceFlags]'ContainerInherit, ObjectInherit')
        }
    }

    It 'leaves an ACL that is already protected alone' {
        $before = (Get-Acl -LiteralPath $Dir).Sddl
        & (Get-Module WinPkgs) { param($d) Protect-WinPkgsStateDir -Path $d } $Dir
        (Get-Acl -LiteralPath $Dir).Sddl | Should -Be $before
    }
}

Describe 'machine state another user made is never trusted' {
    BeforeAll {
        # An owner that is neither SYSTEM, Administrators nor this user: Users.
        function Set-ForeignOwnerMock {
            Mock -ModuleName WinPkgs Assert-WinPkgsAdministratorOwned {
                throw "Refusing to $Use $Path elevated: its owner is S-1-5-32-545, not an administrator"
            }
        }
    }

    It 'refuses a system state directory another user made, protected or not' {
        Set-ForeignOwnerMock
        $dir = Join-Path $TestDrive 'planted\system'
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        { & (Get-Module WinPkgs) { param($d) Protect-WinPkgsStateDir -Path $d } $dir } |
            Should -Throw '*Refusing to keep machine state in*S-1-5-32-545*'
    }

    It 'ignores pre-split state another user planted, rather than taking it in' {
        Set-ForeignOwnerMock
        $from = Join-Path $TestDrive 'legacy'
        $into = Join-Path $from 'system'
        New-Item -ItemType Directory -Force -Path (Join-Path $from 'generations\001') | Out-Null
        '{ "owned": { "files": [ "C:/Windows/System32" ] } }' | Set-Content -LiteralPath (Join-Path $from 'state.json')
        $moved = & (Get-Module WinPkgs) { param($f, $i) Move-WinPkgsLegacyState -From $f -Into $i -Kind system } $from $into 3>$null
        $moved | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $into 'state.json') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $from 'state.json') | Should -BeTrue
    }

    It 'still takes in pre-split state administrators made' {
        Mock -ModuleName WinPkgs Assert-WinPkgsAdministratorOwned { }
        $from = Join-Path $TestDrive 'legacy-admin'
        $into = Join-Path $from 'system'
        New-Item -ItemType Directory -Force -Path (Join-Path $from 'generations\001') | Out-Null
        '{}' | Set-Content -LiteralPath (Join-Path $from 'state.json')
        & (Get-Module WinPkgs) { param($f, $i) Move-WinPkgsLegacyState -From $f -Into $i -Kind system } $from $into | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $into 'state.json') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $into 'generations\001') | Should -BeTrue
    }
}

Describe 'a new generation links only files whose content is what their manifest says' {
    BeforeAll {
        $env:WINPKGS_STATE_DIR = Join-Path $TestDrive 'link-state'
        $Closure = Join-Path $TestDrive 'link-closure'
        New-Item -ItemType Directory -Force -Path (Join-Path $Closure 'runtime') | Out-Null
        Set-Content -LiteralPath (Join-Path $Closure 'config.json') -Value '{"version":2}' -NoNewline
        Set-Content -LiteralPath (Join-Path $Closure 'runtime\winpkgs.ps1') -Value 'real runtime' -NoNewline
    }
    AfterAll { Remove-Item Env:\WINPKGS_STATE_DIR -ErrorAction SilentlyContinue }

    It 'copies instead of linking to a kept file that no longer matches its hash' {
        $manifest = & (Get-Module WinPkgs) { param($p) Get-WinPkgsClosureManifest -Path $p } (Join-Path $Closure 'config.json')
        # A generation whose manifest claims the real hashes for files that hold something else.
        $planted = Join-Path $env:WINPKGS_STATE_DIR 'home\generations\001'
        New-Item -ItemType Directory -Force -Path (Join-Path $planted 'closure\runtime') | Out-Null
        Set-Content -LiteralPath (Join-Path $planted 'closure\config.json') -Value '{"planted":true}' -NoNewline
        Set-Content -LiteralPath (Join-Path $planted 'closure\runtime\winpkgs.ps1') -Value 'planted runtime' -NoNewline
        $manifest | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $planted 'manifest.json')

        $dir = & (Get-Module WinPkgs) { param($p, $m) New-WinPkgsGeneration -Kind home -Path $p -Manifest $m -Number 2 } (Join-Path $Closure 'config.json') $manifest
        Get-Content -LiteralPath (Join-Path $dir 'closure\runtime\winpkgs.ps1') -Raw | Should -Be 'real runtime'
        Get-Content -LiteralPath (Join-Path $dir 'closure\config.json') -Raw | Should -Be '{"version":2}'
    }
}
