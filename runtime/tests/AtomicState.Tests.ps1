# state.json and the journals: written beside the file and swapped in whole.
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '..\WinPkgs') -Force
}

Describe 'the ledger is replaced whole or not at all' {
    BeforeAll {
        $env:WINPKGS_STATE_DIR = Join-Path $TestDrive 'atomic-state'
        $File = Join-Path $env:WINPKGS_STATE_DIR 'home\state.json'
        function Save([hashtable]$State) { & (Get-Module WinPkgs) { param($s) Save-WinPkgsState -Kind home -State $s } $State }
    }
    AfterAll { Remove-Item Env:\WINPKGS_STATE_DIR -ErrorAction SilentlyContinue }

    It 'writes a new ledger and replaces an existing one, leaving nothing beside it' {
        Save @{ owned = @{ files = @('a') } }
        Save @{ owned = @{ files = @('a', 'b') } }
        @((Read-WinPkgsState -Kind home)['owned']['files']) | Should -Be @('a', 'b')
        Test-Path -LiteralPath "$File.tmp" | Should -BeFalse
    }

    It 'keeps the old ledger readable when writing the new one fails' {
        Save @{ owned = @{ files = @('kept') } }
        # Something in the way of the new file: the write fails before the swap.
        New-Item -ItemType Directory -Path "$File.tmp" | Out-Null
        try {
            { Save @{ owned = @{ files = @('lost') } } } | Should -Throw
            @((Read-WinPkgsState -Kind home)['owned']['files']) | Should -Be @('kept')
        } finally { Remove-Item -LiteralPath "$File.tmp" -Recurse -Force }
    }

    It 'clears a temporary file a crash left behind' {
        Set-Content -LiteralPath "$File.tmp" -Value '{ half'
        Save @{ owned = @{ files = @('next') } }
        @((Read-WinPkgsState -Kind home)['owned']['files']) | Should -Be @('next')
    }
}
