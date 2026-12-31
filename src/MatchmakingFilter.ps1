param(
    [Parameter(Mandatory)][string]$Selection,
    [Parameter(Mandatory)][string]$Locations,
    [Parameter(Mandatory)][string]$FirewallCode,
    [switch]$PlanOnly,
    [string]$Snapshot,
    $TestFeed
)

$ErrorActionPreference = 'Stop'
$data = $Locations | ConvertFrom-Json
$ranges = @()
$mode, $values = $Selection -split '=', 2
if ($Selection -ceq 'reset') {
    $mode = 'reset'
} elseif ($mode -ceq 'ip') {
    $hosts = [Bf6ServerPicker.AddressPlan]::ParseHosts($values)
    $planner = [Bf6ServerPicker.AddressPlan]::new()
    foreach ($address in $hosts) { $planner.Add($address, $true) }
    $ranges = $planner.BlockRanges()
} elseif ($mode -cin 'city','only') {
    $chosen = @($values.Split(',') | Sort-Object -Unique)
    if (!$chosen.Count -or @($chosen | Where-Object { $_ -cnotin $data.aws }).Count) {
        throw 'Choose locations from the list.'
    }
    $allowed = @{}
    $known = @{}
    foreach ($place in $data) {
        foreach ($key in (@($place.aws) + @($place.extra))) {
            if (!$key) { continue }
            $known[$key] = $true
            if ($place.aws -in $chosen) { $allowed[$key] = $true }
        }
    }
    if ($mode -eq 'city' -and $chosen.Count -eq $data.Count) { throw 'Disable the filter to allow all locations.' }
    $feed = if ($PlanOnly -and $TestFeed) { $TestFeed } else {
        $Snapshot | ConvertFrom-Json
    }
    $planner = [Bf6ServerPicker.AddressPlan]::new()
    $seen = @{}
    foreach ($entry in (@($feed.prefixes) + @($feed.ipv6_prefixes))) {
        if ($entry.service -and $entry.service -ne 'EC2') { continue }
        $group = [string]$entry.network_border_group
        $prefix = if ($entry.ip_prefix) { $entry.ip_prefix } else { $entry.ipv6_prefix }
        $permit = $allowed.ContainsKey($group) -or ($mode -eq 'city' -and !$known.ContainsKey($group))
        $planner.Add($prefix, $permit)
        if ($entry.ip_prefix) { $seen[$group] = $true }
    }
    foreach ($key in $chosen) {
        if (!$seen[$key]) { throw "No EC2 data for $key. The filter is unchanged." }
    }
    $ranges = $planner.BlockRanges($mode -eq 'city')
} else { throw 'Invalid filter mode.' }
if ($mode -ne 'reset' -and !$ranges.Count) { throw 'Could not calculate address ranges.' }
if ($PlanOnly) {
    [pscustomobject]@{ Mode = $mode; Ranges = $ranges }
    return
}

. ([scriptblock]::Create($FirewallCode))
$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
try {
    if (!([Security.Principal.WindowsPrincipal]$identity).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw 'Changing the filter requires administrator privileges.'
    }
} finally { $identity.Dispose() }
Import-Module -Name (Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\Modules\NetSecurity\NetSecurity.psd1') -ErrorAction Stop

$created = $false
$mutex = [Threading.Mutex]::new($true, 'Global\BF6ServerPicker83a5ce8a', [ref]$created)
if (!$created) {
    $mutex.Dispose()
    throw 'A filter update is already in progress. Wait for it to finish or close the other instance.'
}
try {
    $path = ''
    if ($mode -ne 'reset') {
        $previous = Get-PickerRules | Where-Object Enabled -eq 'True' | Select-Object -First 1
        $path = Find-GamePath
        if (!$path -and $previous) {
            $candidate = ($previous | Get-NetFirewallApplicationFilter).Program
            if ($candidate -and (Test-Path -LiteralPath $candidate -PathType Leaf)) { $path = $candidate }
        }
        if (!$path) {
            Add-Type -AssemblyName PresentationFramework
            $dialog = [Microsoft.Win32.OpenFileDialog]::new()
            $dialog.Title = 'Select the Battlefield 6 executable (bf6.exe)'
            $dialog.Filter = 'Battlefield 6 (bf6.exe)|bf6.exe'
            if (!$dialog.ShowDialog()) { return $false }
            $path = $dialog.FileName
        }
    }
    [void](Set-PickerRules -GamePath $path -Ranges $ranges -Selection $Selection)
    $true
} finally {
    $mutex.ReleaseMutex()
    $mutex.Dispose()
}
