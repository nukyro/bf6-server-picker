$script:RuleGroup = 'BF6 Server Picker 83a5ce8a'
$script:RulePattern = '^BF6Picker-83a5ce8a-[a-f0-9]{32}-([a-z0-9-]+)-[0-9]+$'

function Get-PickerRules {
    $rules = Get-NetFirewallRule -PolicyStore PersistentStore -Group $script:RuleGroup -ErrorAction SilentlyContinue -ErrorVariable queryErrors
    $failure = $queryErrors | Where-Object { $_.CategoryInfo.Category -ne 'ObjectNotFound' } | Select-Object -First 1
    if ($failure) { throw $failure }
    $rules | Where-Object { $_.Name -match $script:RulePattern }
}

function Assert-GamePath([string]$Path) {
    if ([string]::IsNullOrWhiteSpace($Path)) { throw 'Choose the path to bf6.exe.' }
    $file = Get-Item -LiteralPath $Path.Trim().Trim('"') -ErrorAction Stop
    if ($file -isnot [IO.FileInfo] -or $file.Name -ine 'bf6.exe' -or $file.FullName -notmatch '^[A-Za-z]:\\[^%]+$') {
        throw 'Select bf6.exe on a local drive.'
    }
    $file.FullName
}

function Find-GamePath {
    $running = Get-Process -Name 'bf6' -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($running -and $running.Path) { return $running.Path }

    $steam = Get-ItemPropertyValue 'HKCU:\Software\Valve\Steam' -Name SteamPath -ErrorAction SilentlyContinue
    if (!$steam) {
        $steam = Get-ItemPropertyValue 'HKLM:\SOFTWARE\WOW6432Node\Valve\Steam' -Name InstallPath -ErrorAction SilentlyContinue
    }
    $libraries = @($steam)
    if ($steam) {
        $vdf = Join-Path $steam 'steamapps\libraryfolders.vdf'
        if (Test-Path -LiteralPath $vdf) {
            $libraries += [regex]::Matches([IO.File]::ReadAllText($vdf), '"path"\s+"([^"\r\n]+)"') |
                ForEach-Object { $_.Groups[1].Value.Replace('\\', '\') }
        }
    }
    foreach ($library in ($libraries | Where-Object { $_ } | Select-Object -Unique)) {
        $manifest = Join-Path $library 'steamapps\appmanifest_2807960.acf'
        if (Test-Path -LiteralPath $manifest) {
            $installDir = [regex]::Match([IO.File]::ReadAllText($manifest), '"installdir"\s+"([^"\r\n]+)"').Groups[1].Value
            if ($installDir) {
                $candidate = Join-Path $library "steamapps\common\$installDir\bf6.exe"
                if (Test-Path -LiteralPath $candidate -PathType Leaf) { return $candidate }
            }
        }
        $candidate = Join-Path $library 'steamapps\common\Battlefield 6\bf6.exe'
        if (Test-Path -LiteralPath $candidate -PathType Leaf) { return $candidate }
    }
    $candidate = Join-Path $env:ProgramFiles 'EA Games\Battlefield 6\bf6.exe'
    if (Test-Path -LiteralPath $candidate -PathType Leaf) { return $candidate }
}

function Clear-PickerRules {
    # Never re-enable a rule during reset. Continue cleanup even if a single rule is locked.
    foreach ($rule in @(Get-PickerRules)) {
        try {
            Remove-NetFirewallRule -PolicyStore PersistentStore -Name $rule.Name -ErrorAction Stop
        } catch {
            Disable-NetFirewallRule -PolicyStore PersistentStore -Name $rule.Name -ErrorAction SilentlyContinue
        }
    }
    if (@(Get-PickerRules).Count) { throw 'Some rules remain. Select Disable filter again.' }
}

function Set-PickerRules([string]$GamePath, [string[]]$Ranges, [string]$Selection) {
    if ($Selection -eq 'reset') { Clear-PickerRules; return }
    if (!$Ranges.Count) { throw 'The address range list is empty.' }
    $GamePath = Assert-GamePath $GamePath
    $region = $Selection.Split('=')[0]
    if (@(Get-NetFirewallProfile -PolicyStore ActiveStore -ErrorAction Stop | Where-Object {
        $_.Enabled -eq 'False' -or $_.AllowLocalFirewallRules -eq 'False'
    }).Count) { throw 'A Windows firewall profile is disabled or does not allow local rules.' }
    $previous = @(Get-PickerRules)
    $enabledBefore = @($previous | Where-Object Enabled -eq 'True')
    $batch = [guid]::NewGuid().ToString('N')
    $new = [Collections.Generic.List[string]]::new()
    $count = [math]::Ceiling($Ranges.Count / 100)
    # Keep the on-disk rule format compatible with existing filters.
    $description = "BF6v3 $Selection $count"
    try {
        $addresses = $Ranges
        for ($offset = 0; $offset -lt $addresses.Count; $offset += 100) {
            $last = [Math]::Min($offset + 99, $addresses.Count - 1)
            $name = "BF6Picker-83a5ce8a-$batch-$region-$offset"
            $new.Add($name)
            New-NetFirewallRule -PolicyStore PersistentStore -Name $name -DisplayName "BF6 Server Picker · $region" `
                -Group $script:RuleGroup -Description $description -Program $GamePath -Direction Outbound -Protocol UDP -Action Block `
                -Enabled False -RemoteAddress $addresses[$offset..$last] -ErrorAction Stop | Out-Null
        }
        # Stage an entire replacement before changing the active rules.
        foreach ($name in $new) { Enable-NetFirewallRule -PolicyStore PersistentStore -Name $name -ErrorAction Stop }
        if ($new.Count) {
            $active = @(Get-NetFirewallRule -Group $script:RuleGroup -PolicyStore ActiveStore -ErrorAction Stop |
                Where-Object { $_.Name -in $new -and $_.Enabled -eq 'True' -and $_.Action -eq 'Block' })
            if ($active.Count -ne $new.Count) { throw 'Windows could not verify all new rules.' }
        }
        foreach ($rule in $enabledBefore) { Disable-NetFirewallRule -PolicyStore PersistentStore -Name $rule.Name -ErrorAction Stop }
    } catch {
        $failure = $_
        $rollbackErrors = @()
        foreach ($name in $new) {
            Remove-NetFirewallRule -PolicyStore PersistentStore -Name $name -ErrorAction SilentlyContinue -ErrorVariable +rollbackErrors
        }
        foreach ($rule in $enabledBefore) {
            Enable-NetFirewallRule -PolicyStore PersistentStore -Name $rule.Name -ErrorAction SilentlyContinue -ErrorVariable +rollbackErrors
        }
        $rollbackFailure = $rollbackErrors | Where-Object { $_.CategoryInfo.Category -ne 'ObjectNotFound' } | Select-Object -First 1
        if ($rollbackFailure) { throw "The rule update failed. Check the status and select Disable filter. $rollbackFailure" }
        throw $failure
    }

    foreach ($rule in $previous) {
        Remove-NetFirewallRule -PolicyStore PersistentStore -Name $rule.Name -ErrorAction Stop
    }
    [pscustomobject]@{ RuleCount = $new.Count }
}
