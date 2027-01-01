#Requires -Modules Pester

BeforeAll {
    # Dot-source the script; InvocationName '.' prevents Invoke-LicenseScanMain from running.
    . (Join-Path (Split-Path -Parent $PSScriptRoot) 'Invoke-LicenseScan.ps1')
}

Describe 'Get-SkuMonthlyPrice' {
    It 'returns the mapped price for a known SKU' {
        Get-SkuMonthlyPrice -PartNumber 'ENTERPRISEPACK' | Should -Be 26.00
    }
    It 'returns the mapped price for Copilot' {
        Get-SkuMonthlyPrice -PartNumber 'Microsoft_365_Copilot' | Should -Be 30.00
    }
    It 'returns the default price for an unknown SKU' {
        Get-SkuMonthlyPrice -PartNumber 'TOTALLY_MADE_UP_SKU' | Should -Be 20.00
    }
    It 'returns 0 for a known free SKU' {
        Get-SkuMonthlyPrice -PartNumber 'TEAMS_EXPLORATORY' | Should -Be 0
    }
}

Describe 'Get-NewestSignIn' {
    BeforeAll {
        $old = (Get-Date).AddDays(-400)
        $recent = (Get-Date).AddDays(-5)
        $newest = (Get-Date).AddDays(-1)
    }

    It 'returns nothing when the user has no sign-in timestamps at all' {
        Get-NewestSignIn -Interactive $null -NonInteractive $null -Successful $null | Should -BeNullOrEmpty
    }

    It 'does NOT call a mobile-only user dormant' {
        # robofski, r/PowerShell 2026-09-17: Outlook and Teams on a phone sign in non-interactively,
        # so a working user can have no interactive sign-in. Reading only the interactive timestamp
        # returned nothing here and flagged them for licence removal.
        Get-NewestSignIn -Interactive $null -NonInteractive $recent -Successful $null |
            Should -Be $recent
    }

    It 'takes the most recent timestamp whichever property it came from' {
        Get-NewestSignIn -Interactive $newest -NonInteractive $old -Successful $recent | Should -Be $newest
        Get-NewestSignIn -Interactive $old -NonInteractive $newest -Successful $recent | Should -Be $newest
        Get-NewestSignIn -Interactive $old -NonInteractive $recent -Successful $newest | Should -Be $newest
    }

    It 'still works on tenants where lastSuccessfulSignInDateTime was never backfilled' {
        # Microsoft only began populating that property in Dec 2023 and did not backfill it.
        Get-NewestSignIn -Interactive $recent -NonInteractive $old -Successful $null | Should -Be $recent
    }

    It 'errs toward active, which is the deliberate choice' {
        # Under-flagging costs a missed saving; over-flagging tells an admin to strip a licence
        # from someone still working.
        Get-NewestSignIn -Interactive $old -NonInteractive $newest -Successful $null | Should -Be $newest
    }

    It 'accepts the string timestamps Graph sometimes hands back' {
        $asText = (Get-Date).AddDays(-3).ToString('o')
        (Get-NewestSignIn -Interactive $asText -NonInteractive $old -Successful $null) |
            Should -BeOfType [datetime]
    }
}

Describe 'Test-UserDormant' {
    BeforeAll { $cutoff = (Get-Date).AddDays(-90) }

    It 'treats a never-active user (null) as dormant' {
        Test-UserDormant -LastActivity $null -Cutoff $cutoff | Should -BeTrue
    }
    It 'treats old activity as dormant' {
        Test-UserDormant -LastActivity (Get-Date).AddDays(-120) -Cutoff $cutoff | Should -BeTrue
    }
    It 'treats recent activity as active' {
        Test-UserDormant -LastActivity (Get-Date).AddDays(-10) -Cutoff $cutoff | Should -BeFalse
    }
}

Describe 'Get-DormantLicenseRow' {
    BeforeAll {
        $skuMap = @{
            'sku-e3'   = 'ENTERPRISEPACK'
            'sku-free' = 'TEAMS_EXPLORATORY'
        }
        $cutoff = (Get-Date).AddDays(-90)

        function New-TestUser {
            param($Name, $Type = 'Member', $Enabled = $true, $Last = $null, $Skus = @('sku-e3'))
            [pscustomobject]@{
                DisplayName       = $Name
                UserPrincipalName = "$Name@contoso.com"
                UserType          = $Type
                AccountEnabled    = $Enabled
                LastActivity      = $Last
                AssignedLicenses  = @($Skus | ForEach-Object { [pscustomobject]@{ SkuId = $_ } })
            }
        }
    }

    It 'emits a row for a dormant member with a priced license' {
        $users = @(New-TestUser -Name 'dana' -Last $null)
        $rows = @(Get-DormantLicenseRow -Users $users -SkuMap $skuMap -Cutoff $cutoff)
        $rows.Count | Should -Be 1
        $rows[0].Sku | Should -Be 'ENTERPRISEPACK'
        $rows[0].AnnualCost | Should -Be 312.00
        $rows[0].Reason | Should -Be 'inactive'
        $rows[0].LastActivity | Should -Be 'never/unknown'
    }

    It 'skips active users' {
        $users = @(New-TestUser -Name 'active' -Last (Get-Date).AddDays(-5))
        (Get-DormantLicenseRow -Users $users -SkuMap $skuMap -Cutoff $cutoff) | Should -BeNullOrEmpty
    }

    It 'flags a disabled account even if recently active' {
        $users = @(New-TestUser -Name 'exemp' -Enabled $false -Last (Get-Date).AddDays(-1))
        $rows = @(Get-DormantLicenseRow -Users $users -SkuMap $skuMap -Cutoff $cutoff)
        $rows.Count | Should -Be 1
        $rows[0].Reason | Should -Be 'disabled'
    }

    It 'skips free SKUs even when the user is dormant' {
        $users = @(New-TestUser -Name 'freeonly' -Last $null -Skus @('sku-free'))
        (Get-DormantLicenseRow -Users $users -SkuMap $skuMap -Cutoff $cutoff) | Should -BeNullOrEmpty
    }

    It 'excludes guests by default but includes them with -IncludeGuests' {
        $users = @(New-TestUser -Name 'guest' -Type 'Guest' -Last $null)
        (Get-DormantLicenseRow -Users $users -SkuMap $skuMap -Cutoff $cutoff) | Should -BeNullOrEmpty
        @(Get-DormantLicenseRow -Users $users -SkuMap $skuMap -Cutoff $cutoff -IncludeGuests).Count | Should -Be 1  # @() so .Count works on Windows PowerShell 5.1
    }

    Context 'when no activity signal is available' {
        It 'flags only disabled accounts, not inactive enabled ones' {
            $users = @(
                New-TestUser -Name 'enabled-noactivity' -Last $null
                New-TestUser -Name 'disabled' -Enabled $false -Last $null
            )
            $rows = @(Get-DormantLicenseRow -Users $users -SkuMap $skuMap -Cutoff $cutoff -ActivitySignalAvailable $false)
            $rows.Count | Should -Be 1
            $rows[0].UserPrincipalName | Should -Be 'disabled@contoso.com'
            $rows[0].Reason | Should -Be 'disabled'
        }
    }

    It 'handles a null user set without error (tenant with 0 licensed users)' {
        { Get-DormantLicenseRow -Users $null -SkuMap $skuMap -Cutoff $cutoff } | Should -Not -Throw
        (Get-DormantLicenseRow -Users $null -SkuMap $skuMap -Cutoff $cutoff) | Should -BeNullOrEmpty
    }

    It 'handles an empty user set without error' {
        (Get-DormantLicenseRow -Users @() -SkuMap $skuMap -Cutoff $cutoff) | Should -BeNullOrEmpty
    }
}

Describe 'Get-ConcealedNamesHelpText' {
    It "uses Microsoft's exact checkbox wording and the admin center address" {
        $text = (Get-ConcealedNamesHelpText) -join "`n"
        $text | Should -Match 'Conceal user, group, and site names in all reports'
        $text | Should -Match 'https://admin.microsoft.com'
        $text | Should -Match 'Settings > Org settings > Services > Reports'
    }
    It 'gives numbered steps and says it can be turned back on' {
        $lines = @(Get-ConcealedNamesHelpText)
        @($lines | Where-Object { $_ -match '^\s+[123]\. ' }).Count | Should -Be 3
        ($lines -join ' ') | Should -Match 'turn it back on'
    }
}

Describe 'ConvertTo-SafeCsvValue' {
    It 'prefixes a quote to text that a spreadsheet would run as a formula' {
        foreach ($evil in '=HYPERLINK("http://x","y")', '+1+1', '-2+3', '@SUM(A1)', "`tcmd") {
            ConvertTo-SafeCsvValue -Value $evil | Should -Be ("'" + $evil)
        }
    }
    It 'leaves normal names, emails and numbers alone' {
        ConvertTo-SafeCsvValue -Value 'Dana Smith' | Should -Be 'Dana Smith'
        ConvertTo-SafeCsvValue -Value 'dana@contoso.com' | Should -Be 'dana@contoso.com'
        ConvertTo-SafeCsvValue -Value 432.0 | Should -Be 432.0
    }
    It 'passes through null and empty values' {
        ConvertTo-SafeCsvValue -Value $null | Should -BeNullOrEmpty
        ConvertTo-SafeCsvValue -Value '' | Should -Be ''
    }
}

Describe 'Test-SignInTimedOut' {
    It 'recognises Microsoft''s 2-minute device code timeout' {
        Test-SignInTimedOut -Message 'Authentication timed out after 120 seconds due to inactivity. Please try again.' | Should -BeTrue
    }
    It 'does not treat other sign-in errors as a timeout' {
        Test-SignInTimedOut -Message 'AADSTS50105: The signed in user is not assigned to a role for the application.' | Should -BeFalse
    }
    It 'handles an empty message' {
        Test-SignInTimedOut -Message '' | Should -BeFalse
    }
}

Describe 'Sign-in timeout handling' {
    It 'warns about the 2-minute limit and offers a new code' {
        $src = Get-Content (Join-Path (Split-Path -Parent $PSScriptRoot) 'Invoke-LicenseScan.ps1') -Raw
        $src | Should -Match 'enter it within 2 minutes'
        $src | Should -Match 'Press Enter for a new code'
    }
}

Describe 'Sign-in hygiene' {
    It 'keeps the Microsoft sign-in in memory only (process scope)' {
        $src = Get-Content -Raw (Join-Path (Split-Path -Parent $PSScriptRoot) 'Invoke-LicenseScan.ps1')
        $src | Should -Match 'Connect-MgGraph[^\r\n]*-ContextScope Process'
    }

    # Our own publisher-verified app, not Microsoft's Graph Command Line Tools (14d82eec...), so the
    # consent screen names us and carries the verified badge.
    It 'signs in with our own verified app' {
        $src = Get-Content -Raw (Join-Path (Split-Path -Parent $PSScriptRoot) 'Invoke-LicenseScan.ps1')
        $src | Should -Match "\`$script:SignInClientId = '931c3cab-1458-4cb8-b0cd-f2bd4be4482c'"
        $src | Should -Match 'Connect-MgGraph -ClientId \$script:SignInClientId '
        $src | Should -Not -Match '14d82eec'
    }
}

Describe 'Upsell text' {
    It 'never advertises paid features that are not built' {
        $src = Get-Content -Raw (Join-Path (Split-Path -Parent $PSScriptRoot) 'Invoke-LicenseScan.ps1')
        $src | Should -Not -Match '(?i)downgrade'
        $src | Should -Not -Match '(?i)service-level waste'
        $src | Should -Not -Match '(?i)guest/shared'
    }
}


Describe 'Device-code sign-in reaches the screen' {
    # Found 2026-09-22 on Graph SDK 2.38.0: sign-in was IMPOSSIBLE in both commands.
    #
    # Connect-MgGraph -UseDeviceCode writes the code to the SUCCESS stream. Both commands call the
    # helper as `if (-not (Connect-ScanGraph))`, and those parentheses capture that stream - so the
    # code went into the return value instead of onto the screen. The user saw "a device code will
    # appear below", then nothing, then a 2-minute timeout.
    #
    # 71 tests were green throughout, because this is stream behaviour in an interactive host and
    # nothing here exercised it. These two assertions are crude, but they sit at the level the
    # mistake lives at.

    It 'sends the Connect-MgGraph output to the host so the code cannot be captured' {
        $src = Get-Content -Raw (Join-Path (Split-Path -Parent $PSScriptRoot) 'Invoke-LicenseScan.ps1')
        $src | Should -Match 'Connect-MgGraph[^\r\n]*-UseDeviceCode[\s\S]{0,120}?Out-Host'
    }

    It 'still calls the helper in a way that captures output, which is why Out-Host is required' {
        # If a future change stops capturing the return value, Out-Host can go - but then this test
        # should be deleted deliberately rather than silently passing on a stale assumption.
        foreach ($file in 'Invoke-LicenseScan.ps1', 'Invoke-OffboardingCheck.ps1') {
            $src = Get-Content -Raw (Join-Path (Split-Path -Parent $PSScriptRoot) $file)
            $src | Should -Match 'if \(-not \(Connect-ScanGraph\)\)'
        }
    }
}

Describe 'A personal Microsoft account is named as the cause' {
    # Hit 2026-09-23: signing in with a personal account returns "This API is not supported for MSA
    # accounts". The old handler told the user to check consented scopes - which were fine. That
    # sends someone to the consent screen to fix an account problem.
    It 'says which account to use instead, and does not mention permissions' {
        $out = Show-GraphReadFailure -Message 'This API is not supported for MSA accounts (no addressUrl for Microsoft.DirectoryServices,False).' 6>&1 |
            Out-String

        $out | Should -Match 'personal Microsoft account'
        $out | Should -Match 'work or school account'
        $out | Should -Not -Match 'User\.Read\.All'
    }

    It 'still gives the permissions hint for an ordinary Graph failure' {
        $out = Show-GraphReadFailure -Message 'Insufficient privileges to complete the operation.' 6>&1 | Out-String

        $out | Should -Match 'Graph read failed'
        $out | Should -Match 'User\.Read\.All'
        $out | Should -Not -Match 'personal Microsoft account'
    }

    It 'is shared by both commands rather than copied' {
        foreach ($file in 'Invoke-LicenseScan.ps1', 'Invoke-OffboardingCheck.ps1') {
            $src = Get-Content -Raw (Join-Path (Split-Path -Parent $PSScriptRoot) $file)
            $src | Should -Match 'Show-GraphReadFailure -Message'
        }
        # Defined once.
        $scan = Get-Content -Raw (Join-Path (Split-Path -Parent $PSScriptRoot) 'Invoke-LicenseScan.ps1')
        $offb = Get-Content -Raw (Join-Path (Split-Path -Parent $PSScriptRoot) 'Invoke-OffboardingCheck.ps1')
        $offb | Should -Not -Match 'function Show-GraphReadFailure'
        ([regex]::Matches($scan, 'function Show-GraphReadFailure')).Count | Should -Be 1
    }
}

Describe 'Tenant-wide sign-in guard' {
    # 2026-09-23: stop reading lastSignInDateTime where possible, because it logs FAILED attempts -
    # so password-spraying a dormant account keeps it looking active, licensed and unreviewed.
    # Raised by iRyan23 on r/entra. The guard exists because dropping a timestamp errs toward
    # flagging people who are still working, which is the expensive direction.
    BeforeAll {
        $script:old = [datetime]'2024-01-01'
        $script:recent = [datetime]'2026-09-01'
        # Defined here, not in the Describe body: Pester 5 runs Describe at discovery time, so a
        # function declared there is gone by the time an It block executes.
        function script:New-Acct {
            param($Upn, $Interactive, $NonInteractive, $Successful)
            [pscustomobject]@{
                Upn = $Upn; Interactive = $Interactive
                NonInteractive = $NonInteractive; Successful = $Successful
            }
        }
    }

    It 'ignores interactive attempts once the tenant proves it populates the successful timestamp' {
        $map = Get-TenantSignInMap -Accounts @(
            (New-Acct -Upn 'active@c.com' -Successful $recent),
            (New-Acct -Upn 'sprayed@c.com' -Interactive $recent -Successful $old)
        )

        $map['sprayed@c.com'] | Should -Be $old
    }

    It 'reports an account with only failed attempts as never active' {
        $map = Get-TenantSignInMap -Accounts @(
            (New-Acct -Upn 'real@c.com' -Successful $recent),
            (New-Acct -Upn 'sprayed@c.com' -Interactive $recent)
        )

        $map['sprayed@c.com'] | Should -BeNullOrEmpty
    }

    It 'still counts non-interactive activity, so mobile-only users are not dormant' {
        # robofski's bug must stay fixed - that direction costs someone their access.
        $map = Get-TenantSignInMap -Accounts @(
            (New-Acct -Upn 'desk@c.com' -Successful $old),
            (New-Acct -Upn 'phone@c.com' -NonInteractive $recent)
        )

        $map['phone@c.com'] | Should -Be $recent
    }

    It 'falls back to the interactive timestamp when no account has a successful one' {
        # THE GUARD: a tenant-wide blank means the property is not being populated here.
        $map = Get-TenantSignInMap -Accounts @(
            (New-Acct -Upn 'a@c.com' -Interactive $recent),
            (New-Acct -Upn 'b@c.com' -Interactive $old)
        )

        $map['a@c.com'] | Should -Be $recent
        $map['b@c.com'] | Should -Be $old
    }

    It 'treats one populated successful timestamp as proof for the whole tenant' {
        Test-TenantPopulatesSuccessfulSignIn -Accounts @(
            (New-Acct -Upn 'a@c.com' -Interactive $recent)
        ) | Should -BeFalse

        Test-TenantPopulatesSuccessfulSignIn -Accounts @(
            (New-Acct -Upn 'a@c.com' -Interactive $recent),
            (New-Acct -Upn 'b@c.com' -Successful $old)
        ) | Should -BeTrue
    }

    It 'falls back rather than assuming on an empty tenant' {
        Test-TenantPopulatesSuccessfulSignIn -Accounts @() | Should -BeFalse
    }

    It 'lower-cases keys and skips blank UPNs' {
        $map = Get-TenantSignInMap -Accounts @(
            (New-Acct -Upn 'Mixed@Case.com' -Successful $recent),
            (New-Acct -Upn '   ' -Successful $recent)
        )

        $map.Count | Should -Be 1
        $map['mixed@case.com'] | Should -Be $recent
    }
}

Describe 'What the scan says about the paid tool' {
    # 43 free installs, 0 paid sales (METRICS 2026-09-29). The old line was a generic feature list
    # shown to everyone. This one uses the number the scan just produced - and says plainly when
    # the paid tool would NOT pay for itself.
    It 'tells a small tenant not to buy it' {
        $lines = (Get-PaidToolNote -AnnualRecoverable 90 | ForEach-Object { $_.Text }) -join ' '

        $lines | Should -Match 'would not pay for itself'
        $lines | Should -Match 'keep the money'
        # The link is offered as free help, never straight to the product page.
        $lines | Should -Match ([regex]::Escape($script:NextStepUrl))
        $lines | Should -Match '\(free\)'
        $lines | Should -Not -Match 'license-auditor\.html'
    }

    It 'says nothing to sell when there is nothing recoverable' {
        $lines = (Get-PaidToolNote -AnnualRecoverable 0 | ForEach-Object { $_.Text }) -join ' '

        $lines | Should -Match 'nothing here worth paying for'
        $lines | Should -Not -Match 'license-auditor\.html'
    }

    It 'shows the tracked next-step link exactly once, whatever the scan found' {
        foreach ($amount in 0, 90, 148, 149, 4200) {
            $text = (Get-PaidToolNote -AnnualRecoverable $amount | ForEach-Object { $_.Text }) -join ' '
            ([regex]::Matches($text, [regex]::Escape($script:NextStepUrl))).Count | Should -Be 1
        }
    }

    It 'defines each link once, with a code that says nothing about the results' {
        $script:NextStepUrl | Should -Be 'https://server-bridge.com/scan-results.html?ct=la170_scan'
        $script:OffboardingNextStepUrl | Should -Be 'https://server-bridge.com/scan-results.html?ct=la170_offboarding'
        # Two-argument Join-Path: Windows PowerShell 5.1 has no -AdditionalChildPath.
        $src = Get-Content (Join-Path (Split-Path $PSScriptRoot -Parent) 'Invoke-LicenseScan.ps1') -Raw
        ([regex]::Matches($src, 'la170_scan')).Count | Should -Be 1
        ([regex]::Matches($src, 'la170_offboarding')).Count | Should -Be 1
    }

    It 'never promises savings, in any branch' {
        foreach ($amount in 0, 90, 148, 149, 4200) {
            $text = (Get-PaidToolNote -AnnualRecoverable $amount | ForEach-Object { $_.Text }) -join ' '
            $text | Should -Not -Match '(?i)\bsav(e|es|ing|ings)\b'
            $text | Should -Not -Match '(?i)guarantee'
            $text | Should -Not -Match '(?i)\bbest\b'
            $text | Should -Not -Match '#1'
        }
    }

    It 'treats the price itself as clearing the bar' {
        $atPrice = (Get-PaidToolNote -AnnualRecoverable 149 | ForEach-Object { $_.Text }) -join ' '
        $justUnder = (Get-PaidToolNote -AnnualRecoverable 148 | ForEach-Object { $_.Text }) -join ' '

        $atPrice | Should -Match 'paid PDF report'
        $justUnder | Should -Match 'would not pay for itself'
        $justUnder | Should -Not -Match 'paid PDF report'
    }

    It 'never claims a paid feature that is not built' {
        $lines = (Get-PaidToolNote -AnnualRecoverable 4200 | ForEach-Object { $_.Text }) -join ' '

        $lines | Should -Not -Match '(?i)white.?label'
        $lines | Should -Not -Match '(?i)downgrade'
    }
}

Describe 'Licences nobody is paying for' {
    # Real tenant, 2026-10-23: a disabled Business Standard trial was priced as $168/year of waste.
    BeforeEach { $script:UnbilledParts = @{} }
    AfterEach { $script:UnbilledParts = @{} }

    It 'treats a disabled subscription as unbilled' {
        $skus = @([pscustomobject]@{ SkuId = 'a'; SkuPartNumber = 'O365_BUSINESS_PREMIUM'; CapabilityStatus = 'Suspended'; PrepaidUnits = [pscustomobject]@{ Enabled = 0 } })
        (Get-UnbilledSkuPart -SubscribedSkus $skus) | Should -Be @('O365_BUSINESS_PREMIUM')
    }

    It 'treats an all-trial subscription as unbilled, and a mixed one as billed' {
        $skus = @(
            [pscustomobject]@{ SkuId = 't'; SkuPartNumber = 'O365_BUSINESS_PREMIUM'; CapabilityStatus = 'Enabled'; PrepaidUnits = [pscustomobject]@{ Enabled = 25 } }
            [pscustomobject]@{ SkuId = 'm'; SkuPartNumber = 'ENTERPRISEPACK'; CapabilityStatus = 'Enabled'; PrepaidUnits = [pscustomobject]@{ Enabled = 35 } }
        )
        $subs = @(
            [pscustomobject]@{ skuId = 't'; isTrial = $true; status = 'Enabled'; totalLicenses = 25 }
            [pscustomobject]@{ skuId = 'm'; isTrial = $true; status = 'Enabled'; totalLicenses = 25 }
        )
        (Get-UnbilledSkuPart -SubscribedSkus $skus -DirectorySubscriptions $subs) | Should -Be @('O365_BUSINESS_PREMIUM')
    }

    It 'keeps a normal paid subscription billed' {
        $skus = @([pscustomobject]@{ SkuId = 'p'; SkuPartNumber = 'SPB'; CapabilityStatus = 'Enabled'; PrepaidUnits = [pscustomobject]@{ Enabled = 5 } })
        @(Get-UnbilledSkuPart -SubscribedSkus $skus).Count | Should -Be 0
    }

    It 'prices an unbilled SKU at zero and leaves the rest alone' {
        $script:UnbilledParts = @{ 'O365_BUSINESS_PREMIUM' = $true }
        Get-SkuMonthlyPrice -PartNumber 'O365_BUSINESS_PREMIUM' | Should -Be 0
        Get-SkuMonthlyPrice -PartNumber 'ENTERPRISEPACK' | Should -Be 26.00
    }
}
