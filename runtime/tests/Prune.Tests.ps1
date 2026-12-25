# File ownership and prune, and the generation policy, as a home configuration.
# State redirected into the test drive; file targets under a test-only
# environment variable.
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '..\WinPkgs') -Force
    $env:WINPKGS_STATE_DIR = Join-Path $TestDrive 'state'
    $env:WINPKGS_PRUNE_HOME = Join-Path $TestDrive 'home'
    New-Item -ItemType Directory -Force -Path $env:WINPKGS_PRUNE_HOME | Out-Null

    $Root = Join-Path $TestDrive 'closure'
    New-Item -ItemType Directory -Force -Path (Join-Path $Root 'files') | Out-Null
    foreach ($n in 'a', 'b', 'c') { Set-Content -LiteralPath (Join-Path $Root "files\$n.txt") -Value $n -NoNewline }

    # A home document declaring the given files, with prune on and a generation policy.
    function Write-Doc([string[]]$Files, [int]$Keep = 10) {
        $resources = foreach ($n in $Files) {
            @{ type = 'winpkgs/file'; id = "%WINPKGS_PRUNE_HOME%/$n.txt"; scope = 'user'
               properties = @{ target = "%WINPKGS_PRUNE_HOME%/$n.txt"; source = "files/$n.txt" } }
        }
        $path = Join-Path $Root 'config.json'
        @{ version = 2; kind = 'home'; name = 'prune-test'
           settings = @{ prune = @{ winget = $false; files = $true }; generations = @{ keep = $Keep; deleteOlderThan = $null } }
           resources = @($resources) } | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $path -Encoding utf8
        return $path
    }
    function Target([string]$n) { Join-Path $env:WINPKGS_PRUNE_HOME "$n.txt" }
    function Owned { @((Read-WinPkgsState -Kind home)['owned']['files']) }
}

AfterAll {
    Remove-Item Env:\WINPKGS_STATE_DIR -ErrorAction SilentlyContinue
    Remove-Item Env:\WINPKGS_PRUNE_HOME -ErrorAction SilentlyContinue
}

Describe 'file ownership and prune' {
    It 'owns the files it creates, not one that already existed' {
        Set-Content -LiteralPath (Target 'c') -Value 'mine before winpkgs' -NoNewline
        $doc = Read-WinPkgsDocument -Path (Write-Doc @('a', 'b', 'c'))
        Invoke-WinPkgsApply -Document $doc -NoRestartExplorer
        Get-Content -LiteralPath (Target 'c') -Raw | Should -Be 'c'   # managed: overwritten
        $owned = Owned
        $owned | Should -Contain '%WINPKGS_PRUNE_HOME%/a.txt'
        $owned | Should -Contain '%WINPKGS_PRUNE_HOME%/b.txt'
        $owned | Should -Not -Contain '%WINPKGS_PRUNE_HOME%/c.txt' # not owned: pre-existing
    }

    It 'plans a remove for an owned file that leaves the document, and only that' {
        $doc = Read-WinPkgsDocument -Path (Write-Doc @('a'))
        $removes = @(Get-WinPkgsPlan -Document $doc | Where-Object Action -eq 'remove')
        $removes.Count | Should -Be 1
        $removes[0].Id | Should -Be '%WINPKGS_PRUNE_HOME%/b.txt'
        $removes[0].Detail | Should -Match 'no longer declared'
    }

    It 'deletes the pruned file, keeps the pre-existing one, and forgets the ownership' {
        $doc = Read-WinPkgsDocument -Path (Write-Doc @('a'))
        Invoke-WinPkgsApply -Document $doc -NoRestartExplorer
        Test-Path (Target 'b') | Should -BeFalse
        Test-Path (Target 'c') | Should -BeTrue
        Owned | Should -Not -Contain '%WINPKGS_PRUNE_HOME%/b.txt'
        @(Get-WinPkgsPlan -Document $doc | Where-Object Action -ne 'noop').Count | Should -Be 0
    }

    It 'going back to before the prune: the file returns and is owned again' {
        $before = @(Get-WinPkgsGeneration -Kind home)[-2]
        $kept = Read-WinPkgsDocument -Path (Join-Path $before.Path 'closure\config.json')
        Invoke-WinPkgsApply -Document $kept -Generation $before.Generation -NoRestartExplorer
        Get-Content -LiteralPath (Target 'b') -Raw | Should -Be 'b'
        Owned | Should -Contain '%WINPKGS_PRUNE_HOME%/b.txt'
    }

    It 'honours prune.files = false' {
        $path = Write-Doc @('a')
        $json = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json
        $json.settings.prune.files = $false
        $json | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $path -Encoding utf8
        $doc = Read-WinPkgsDocument -Path $path
        @(Get-WinPkgsPlan -Document $doc | Where-Object Action -eq 'remove').Count | Should -Be 0
    }
}

Describe 'generation policy' {
    BeforeAll {
        # A fresh state dir with twelve fake home generations, the odd ones old.
        $env:WINPKGS_STATE_DIR = Join-Path $TestDrive 'gc-state'
        # Not `$root`: variables are case-insensitive and the outer $Root is the closure.
        $gensDir = Join-Path (Get-WinPkgsStateDir -Kind home) 'generations'
        foreach ($i in 1..12) {
            $dir = Join-Path $gensDir ('{0:D3}' -f $i)
            New-Item -ItemType Directory -Force -Path (Join-Path $dir 'files') | Out-Null
            $started = if ($i % 2 -eq 1) { (Get-Date).AddDays(-40) } else { Get-Date }
            @{ number = $i; label = 'apply'; started = $started.ToString('o'); entries = @() } |
                ConvertTo-Json | Set-Content -LiteralPath (Join-Path $dir 'journal.json') -Encoding utf8
        }
        function Numbers { @(Get-WinPkgsGeneration -Kind home | ForEach-Object Generation) }
    }

    It 'a dry run removes nothing' {
        @(Invoke-WinPkgsGarbageCollect -Kind home -Keep 10 -DryRun).Count | Should -Be 2
        (Numbers).Count | Should -Be 12
    }

    It 'keeps the newest N regardless of age' {
        $removed = @(Invoke-WinPkgsGarbageCollect -Kind home -Keep 10)
        $removed.Generation | Should -Be @(1, 2)
        Numbers | Should -Be @(3..12)
    }

    It 'with -OlderThan, removes only the old ones beyond the kept set' {
        $removed = @(Invoke-WinPkgsGarbageCollect -Kind home -Keep 4 -OlderThan '30d')
        $removed.Generation | Should -Be @(3, 5, 7)      # 3..8 are candidates; odd ones are 40 days old
        Numbers | Should -Be @(4, 6, 8, 9, 10, 11, 12)
    }

    It 'parses durations' {
        & (Get-Module WinPkgs) { ConvertTo-WinPkgsTimeSpan '30d' } | Should -Be ([timespan]::FromDays(30))
        & (Get-Module WinPkgs) { ConvertTo-WinPkgsTimeSpan '12h' } | Should -Be ([timespan]::FromHours(12))
        & (Get-Module WinPkgs) { ConvertTo-WinPkgsTimeSpan '7' } | Should -Be ([timespan]::FromDays(7))
        { & (Get-Module WinPkgs) { ConvertTo-WinPkgsTimeSpan 'soon' } } | Should -Throw
    }

    It 'the apply applies the document policy' {
        $doc = Read-WinPkgsDocument -Path (Write-Doc @('a') 5)
        Invoke-WinPkgsApply -Document $doc -NoRestartExplorer
        (Numbers | Select-Object -Last 1) | Should -Be 13   # one more than the highest kept
        (Numbers).Count | Should -BeLessOrEqual 5
    }
}

Describe 'prune never deletes what the same apply declares' {
    # Declared files are written before owned ones are pruned, so a pruned
    # path that holds or lies inside a declared one must be kept and forgotten.
    BeforeAll {
        $env:WINPKGS_STATE_DIR = Join-Path $TestDrive 'nested-state'
        $env:WINPKGS_NESTED_HOME = Join-Path $TestDrive 'nested-home'
        $NRoot = Join-Path $TestDrive 'nested-closure'
        New-Item -ItemType Directory -Force -Path (Join-Path $NRoot 'files\nvim'), $env:WINPKGS_NESTED_HOME | Out-Null
        Set-Content -LiteralPath (Join-Path $NRoot 'files\nvim\init.lua') -Value 'tree' -NoNewline
        Set-Content -LiteralPath (Join-Path $NRoot 'files\init.lua') -Value 'single' -NoNewline

        function New-NestedDoc([hashtable[]]$Files) {
            $resources = foreach ($f in $Files) {
                @{ type = 'winpkgs/file'; id = $f.target; scope = 'user'; properties = @{ target = $f.target; source = $f.source } }
            }
            $path = Join-Path $NRoot 'config.json'
            @{ version = 2; kind = 'home'; name = 'nested'; settings = @{ prune = @{ files = $true } }; resources = @($resources) } |
                ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $path -Encoding utf8
            return Read-WinPkgsDocument -Path $path
        }
        # One run of the changes a plan finds, without keeping a generation.
        function Converge($Document) {
            $changes = @(Get-WinPkgsPlan -Document $Document | Where-Object Action -ne 'noop')
            if ($changes.Count -eq 0) { return @() }
            $run = @{ number = 1; label = 'apply'; started = ''; journal = (Join-Path $TestDrive 'nested-journal.json')
                backups = (Join-Path $TestDrive ('nested-backup-' + [guid]::NewGuid().ToString('N'))); entries = [System.Collections.Generic.List[object]]::new() }
            & (Get-Module WinPkgs) { param($d, $c, $r) Invoke-WinPkgsChanges -Kind home -Changes $c -Document $d -Run $r } $Document $changes $run | Out-Null
            return $changes
        }
        function Owned { @((Read-WinPkgsState -Kind home)['owned']['files']) }
        $InitLua = Join-Path $env:WINPKGS_NESTED_HOME 'nvim\init.lua'
    }
    BeforeEach {
        Remove-Item -LiteralPath $env:WINPKGS_STATE_DIR, (Join-Path $env:WINPKGS_NESTED_HOME 'nvim') -Recurse -Force -ErrorAction SilentlyContinue
    }
    AfterAll {
        Remove-Item Env:\WINPKGS_STATE_DIR, Env:\WINPKGS_NESTED_HOME -ErrorAction SilentlyContinue
    }

    It 'keeps a file now declared inside a directory it used to own' {
        Converge (New-NestedDoc @(@{ target = '%WINPKGS_NESTED_HOME%/nvim'; source = 'files/nvim' })) | Out-Null
        Owned | Should -Be @('%WINPKGS_NESTED_HOME%/nvim')

        $doc = New-NestedDoc @(@{ target = '%WINPKGS_NESTED_HOME%/nvim/init.lua'; source = 'files/init.lua' })
        $remove = @(Converge $doc | Where-Object Action -eq 'remove')
        $remove.Count | Should -Be 1
        $remove[0].Detail | Should -Match 'overlaps a declared file'
        Get-Content -LiteralPath $InitLua -Raw | Should -Be 'single'
        Owned | Should -Not -Contain '%WINPKGS_NESTED_HOME%/nvim'
        @(Get-WinPkgsPlan -Document $doc | Where-Object Action -ne 'noop').Count | Should -Be 0
    }

    It 'keeps a directory now declared around a file it used to own' {
        Converge (New-NestedDoc @(@{ target = '%WINPKGS_NESTED_HOME%/nvim/init.lua'; source = 'files/init.lua' })) | Out-Null
        $doc = New-NestedDoc @(@{ target = '%WINPKGS_NESTED_HOME%/nvim'; source = 'files/nvim' })
        Converge $doc | Out-Null
        Get-Content -LiteralPath $InitLua -Raw | Should -Be 'tree'
        @(Get-WinPkgsPlan -Document $doc | Where-Object Action -ne 'noop').Count | Should -Be 0
    }

    It 'treats a target spelled with other separators as the same file' {
        Converge (New-NestedDoc @(@{ target = '%WINPKGS_NESTED_HOME%/nvim'; source = 'files/nvim' })) | Out-Null
        $doc = New-NestedDoc @(@{ target = '%WINPKGS_NESTED_HOME%\nvim\'; source = 'files/nvim' })
        @(Get-WinPkgsPlan -Document $doc | Where-Object Action -eq 'remove').Count | Should -Be 0
    }

    It 'still deletes an owned file that nothing declared overlaps' {
        Converge (New-NestedDoc @(@{ target = '%WINPKGS_NESTED_HOME%/nvim'; source = 'files/nvim' })) | Out-Null
        Converge (New-NestedDoc @(@{ target = '%WINPKGS_NESTED_HOME%/nvim-other.lua'; source = 'files/init.lua' })) | Out-Null
        Test-Path -LiteralPath (Join-Path $env:WINPKGS_NESTED_HOME 'nvim') | Should -BeFalse
    }
}
