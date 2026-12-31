# Read-only tests. Firewall operations below use in-memory doubles.
$ErrorActionPreference = 'Stop'
$source = Join-Path (Split-Path -Parent $PSScriptRoot) 'src'
Add-Type -Path (Join-Path $source 'AddressPlan.cs')
. (Join-Path $source 'FirewallRules.ps1')
$locations = [IO.File]::ReadAllText((Join-Path $source 'locations.json'))
$aws = Get-Content -Raw -LiteralPath (Join-Path $source 'aws-ec2-ranges.json') | ConvertFrom-Json

function Get-Plan($choice, $feed = $aws) {
    & (Join-Path $source 'MatchmakingFilter.ps1') -Selection $choice -Locations $locations -FirewallCode 'unused' -PlanOnly -TestFeed $feed
}
function Test-AddressInRange([string]$Address,[string[]]$Ranges) {
    $bytes = [Net.IPAddress]::Parse($Address).GetAddressBytes()
    $key = [BitConverter]::ToString($bytes)
    foreach ($range in $Ranges) {
        $parts = $range.Split('-')
        $start = [Net.IPAddress]::Parse($parts[0]).GetAddressBytes()
        if ($start.Length -ne $bytes.Length) { continue }
        $end = [Net.IPAddress]::Parse($parts[-1]).GetAddressBytes()
        if ([string]::CompareOrdinal($key, [BitConverter]::ToString($start)) -ge 0 -and
            [string]::CompareOrdinal($key, [BitConverter]::ToString($end)) -le 0) { return $true }
    }
    $false
}

$fra = Get-Plan 'only=eu-central-1'
$pair = Get-Plan 'only=eu-central-1,eu-west-2'
$standard = Get-Plan 'city=eu-central-1,eu-west-2'
$single = Get-Plan 'city=eu-central-1'
$tokyo = Get-Plan 'city=ap-northeast-1'
$warsaw = Get-Plan 'city=eu-central-1-waw-1'
$places = @($locations | ConvertFrom-Json | ForEach-Object { $_ })
foreach ($place in $places) {
    foreach ($mode in 'city', 'only') {
        $result = Get-Plan "$mode=$($place.aws)"
        if ($result.Mode -ne $mode -or !$result.Ranges.Count) { throw "Empty plan for $mode $($place.aws)" }
    }
}
if ((Test-AddressInRange '15.220.48.1' $warsaw.Ranges) -or !(Test-AddressInRange '15.220.48.1' $single.Ranges)) { throw 'Warsaw and Frankfurt must be separate' }
if (Test-AddressInRange '8.8.8.8' $standard.Ranges) { throw 'Unexpected standard block' }
foreach ($group in 'eu-central-1','eu-west-2','ap-northeast-1') {
    foreach ($family in 'prefixes','ipv6_prefixes') {
        $entry = $aws.$family | Where-Object { $_.network_border_group -eq $group } | Select-Object -First 1
        $ip = ($entry.ip_prefix + $entry.ipv6_prefix).Split('/')[0]
        if ((Test-AddressInRange $ip $fra.Ranges) -ne ($group -ne 'eu-central-1')) { throw "Frankfurt $ip" }
        if ((Test-AddressInRange $ip $pair.Ranges) -ne ($group -eq 'ap-northeast-1')) { throw "Frankfurt and London $ip" }
    }
}
$manual = Get-Plan 'ip=192.0.2.9,192.0.2.10,2001:db8::1'
foreach ($ip in '192.0.2.9','192.0.2.10','2001:db8::1','127.0.0.1','::1') {
    if (Test-AddressInRange $ip $manual.Ranges) { throw "Unexpected block $ip" }
}
foreach ($ip in '192.0.2.8','192.0.2.11','2001:db8::','2001:db8::2','8.8.8.8') {
    if (!(Test-AddressInRange $ip $manual.Ranges)) { throw "Unexpected exception $ip" }
}
# Equivalent IPv6 spellings must not consume two of the 16 available slots.
$limit = @(1..15 | ForEach-Object { "192.0.2.$_" }) + '2001:db8::1'
$fullList = ($limit -join ',') + ',2001:0db8:0:0:0:0:0:1'
$fullPlan = Get-Plan "ip=$fullList"
foreach ($ip in $limit) {
    if (Test-AddressInRange $ip $fullPlan.Ranges) { throw "Blocked a selected host at the limit: $ip" }
}
if (!(Test-AddressInRange '192.0.2.16' $fullPlan.Ranges)) { throw 'Allowed a host outside the list' }

$invalidChoices = @(
    'city=invalid', 'only=', 'ip=invalid', 'ip=127.0.0.1', 'ip=', 'ip=192.0.2.2:3000',
    'ip=192.0.2.2/24', 'ip=::1', 'ip=::', 'ip=0.0.0.0', 'ip=::ffff:192.0.2.9',
    'ip=224.0.0.1', 'ip=ff02::1', 'ip=192.0.2.1,invalid', "ip=$fullList,192.0.2.16"
)
foreach ($choice in $invalidChoices) {
    $rejected = $false
    try { [void](Get-Plan $choice) } catch { $rejected = $true }
    if (!$rejected) { throw "Accepted $choice" }
}
$tree = [Bf6ServerPicker.AddressPlan]::new()
$tree.Add('192.0.2.128/25',$false)
$tree.Add('192.0.2.0/24',$true)
if ((Test-AddressInRange '192.0.2.127' $tree.BlockRanges()) -or !(Test-AddressInRange '192.0.2.128' $tree.BlockRanges())) { throw 'Overlapping subnets' }

# Check Windows address syntax using unregistered, in-memory rule instances.
$com = New-Object -ComObject HNetCfg.FWRule
$com.Protocol = 17
foreach ($p in $fra,$pair,$manual,$tokyo,$warsaw) {
    for ($i=0; $i -lt $p.Ranges.Count; $i+=100) {
        $last = [math]::Min($i+99,$p.Ranges.Count-1)
        $com.RemoteAddresses = $p.Ranges[$i..$last] -join ','
    }
}

$fakeRules = @{}
function Assert-GamePath { 'C:\Game\bf6.exe' }
function Get-NetFirewallProfile { [pscustomobject]@{ Enabled='True' } }
function Get-NetFirewallRule { $fakeRules.Values }
function New-NetFirewallRule([string]$Name,$Group,$Description,$Program,$Direction,$Protocol,$Action,$Enabled,$RemoteAddress) {
    if ($Program -ne 'C:\Game\bf6.exe' -or $Direction -ne 'Outbound' -or $Protocol -ne 'UDP' -or $Action -ne 'Block' -or
        $Enabled -ne 'False' -or !$RemoteAddress.Count -or $RemoteAddress.Count -gt 100 -or $Group -ne $script:RuleGroup) { throw 'Wrong scope' }
    # Do not call the live NetSecurity provider, even for a disabled test rule.
    if ($Description.Contains('|')) { throw 'Illegal firewall separator' }
    $fakeRules[$Name] = [pscustomobject]@{ Name=$Name; Enabled=$Enabled; Action=$Action; Description=$Description }
}
function Enable-NetFirewallRule($Name) { $fakeRules[$Name].Enabled = 'True' }
function Disable-NetFirewallRule($Name) {
    $fakeRules[$Name].Enabled = 'False'
    if ($simulateFailure) { throw 'Injected failure' }
}
function Remove-NetFirewallRule($Name) { $fakeRules.Remove($Name) }

foreach ($command in 'New','Enable','Disable','Remove') {
    if ((Get-Command "$command-NetFirewallRule").CommandType -ne 'Function' -or (Get-Command "$command-NetFirewallRule").Source) { throw 'Missing test doubles' }
}
[void](Set-PickerRules -Ranges $tokyo.Ranges -Selection 'city=ap-northeast-1')
[void](Set-PickerRules -Selection 'reset')
[void](Set-PickerRules -Selection 'reset')
if ($fakeRules.Count) { throw 'Tokyo reset' }
$result = Set-PickerRules -Ranges $fra.Ranges -Selection 'only=eu-central-1'
if ($fakeRules.Count -ne $result.RuleCount -or !$result.RuleCount) { throw 'Apply failed' }
$before = @($fakeRules.Keys)
$simulateFailure = $true
try { [void](Set-PickerRules -Ranges $single.Ranges -Selection 'city=eu-central-1'); throw 'Expected failure' }
catch { if ($_.Exception.Message -ne 'Injected failure') { throw } }
if (@(Compare-Object $before @($fakeRules.Keys)).Count -or @($fakeRules.Values | Where-Object Enabled -ne 'True').Count) { throw 'Rollback failed' }
$simulateFailure = $false
[void](Set-PickerRules -Ranges $single.Ranges -Selection 'city=eu-central-1')
if ($fakeRules.Count -ne [Math]::Ceiling($single.Ranges.Count / 100)) { throw 'Missing groups' }
[void](Set-PickerRules -Selection 'reset')
if ($fakeRules.Count) { throw 'Reset failed' }
"OK: EC2 $($aws.createDate), $($places.Count) locations in both modes, Frankfurt $($fra.Ranges.Count) ranges, Frankfurt + London $($pair.Ranges.Count) ranges, IP limits, Windows syntax, staging, rollback and reset."
