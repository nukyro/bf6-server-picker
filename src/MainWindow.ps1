param(
    [switch]$SelfTest,
    [Parameter(Mandatory)][string]$AppVersion,
    [string]$Layout,
    [string]$OcrCode,
    [string]$FirewallCode,
    [string]$Locations,
    [string]$ExecutablePath
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, System.Net.Http, System.Drawing
. ([scriptblock]::Create($OcrCode))
if ($FirewallCode) { . ([scriptblock]::Create($FirewallCode)) }
$window = [Windows.Markup.XamlReader]::Parse($Layout)
$window.Title = "BF6 Server Picker v$AppVersion"
$window.FindName('VersionLabel').Text = "v$AppVersion"
$icon = [Drawing.Icon]::ExtractAssociatedIcon($ExecutablePath)
if ($icon) {
    try {
        $window.Icon = [Windows.Interop.Imaging]::CreateBitmapSourceFromHIcon(
            $icon.Handle, [Windows.Int32Rect]::Empty, [Windows.Media.Imaging.BitmapSizeOptions]::FromEmptyOptions())
    } finally { $icon.Dispose() }
}

$ui = @{}
$names = @(
    'Refresh','AllServers','MeasuredServers','FavoriteServers','RegionChoices','RegionCount','HasSlots','Search',
    'Empty','Servers','MapFrame','MapImage','DetailSource','DetailName','DetailInfo',
    'GoToGame','ToggleFavorite','ActionStatus','FeedStatus','GameStatus','ApplyRegion','ResetRegion','RegionStatus',
    'Cities','WholeGroup','RegionTitle','SelectedList','ClearSelection','Strict','ModeHint','Probe','PingNote','CityScroll','Note','Message',
    'Places','IpPage','Hosts','HostStatus','Catalog','Led','LocationsTab','ServersTab','IpTab','CatalogSummary','ShowAll'
)
foreach ($name in $names) { $ui[$name] = $window.FindName($name) }

$state = @{
    Feed = @{}; Pending = @{}; Game = @{}; Favorites = @{}; Current = $null
    LastQuery = [datetime]::MinValue; LastScan = [datetime]::MinValue; LastGame = [datetime]::MinValue
    Worker = $null; Read = $null; Signature = $null; CurrentMap = ''
    RegionWorker = $null; ResetAllowed = $true
}
$cityNames = @{}
$locationData = $Locations | ConvertFrom-Json
foreach ($location in $locationData) { $cityNames[$location.portal] = $location.city }
$regionOptions = @($locationData | ForEach-Object group | Select-Object -Unique)
$savePath = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'BF6ServerPicker\servers.json'
$folderPath = [IO.Path]::GetDirectoryName($savePath)
# Settings store AWS identifiers independently of the display language.
$settingsPath = Join-Path $folderPath 'picker3.json'
$checks = @{}
$pings = @{}
$probes = @{}
$probeGroups = @{
    'eu-central-1-waw-1'='eu-central-1'; 'us-west-2-sea-1'='us-west-2'
    'us-east-1-chi-1'='us-east-2'; 'us-east-1-dfw-1'='us-east-2'; 'us-east-1-atl-1'='us-east-1'
}

function Start-Pings {
    if ($probes.Count) { return }
    foreach ($place in $locationData) {
        $key = $pings[$place.aws].Tag
        $pings[$place.aws].Text = '…'
        if (!$probes.ContainsKey($key)) { $probes[$key] = [Bf6ServerPicker.LatencyProbe]::MeasureAsync($key) }
    }
    $ui.Probe.IsEnabled = $false
}

function Complete-Pings {
    if (!$probes.Count) { return }
    foreach ($key in @($probes.Keys)) {
        $task = $probes[$key]
        if (!$task.IsCompleted) { continue }
        $label = if ($task.Status -eq 'RanToCompletion' -and $task.Result -gt 0) { "$($task.Result) ms" } else { '—' }
        foreach ($t in $pings.Values) { if ($t.Tag -eq $key) { $t.Text = $label } }
        $probes.Remove($key)
    }
    $ui.Probe.IsEnabled = !$probes.Count
}
$groups = @()
foreach ($group in $regionOptions) {
    $groups += [pscustomobject]@{ Name=$group; CountText=''; Places=@($locationData | Where-Object group -eq $group) }
}
$ui.RegionChoices.ItemsSource = $groups

function New-Text([string]$Label) {
    $t = [Windows.Controls.TextBlock]::new()
    $t.Text = $Label
    $t.VerticalAlignment = 'Center'
    $t.TextWrapping = 'Wrap'
    $t
}

function New-QuietButton([string]$Label, $Tag) {
    $b = [Windows.Controls.Button]::new()
    $b.Content = $Label
    $b.Style = $window.FindResource('Quiet')
    $b.Tag = $Tag
    $b.VerticalAlignment = 'Center'
    $b
}

foreach ($place in $locationData) {
    $row = [Windows.Controls.Border]::new()
    $row.BorderBrush = $window.FindResource('Line')
    $row.BorderThickness = [Windows.Thickness]::new(0,0,0,1)
    $row.MinHeight = 59
    $panel = [Windows.Controls.DockPanel]::new()
    $row.Child = $panel
    $only = New-QuietButton 'Only' $place.aws
    $only.ToolTip = "Select only $($place.city) and clear all other locations"
    [Windows.Controls.DockPanel]::SetDock($only,'Right')
    $only.Add_Click({
        param($sender,$eventArgs)
        foreach ($key in $checks.Keys) { $checks[$key].IsChecked = $key -eq $sender.Tag }
        Update-Selection
    })
    [void]$panel.Children.Add($only)
    $ping = New-Text '—'
    $ping.Tag = if ($probeGroups[$place.aws]) { $probeGroups[$place.aws] } else { $place.aws }
    $ping.ToolTip = "Latency to the $($ping.Tag) AWS endpoint. Your in-game ping may differ."
    $ping.FontFamily = 'Consolas'
    $ping.Foreground = $window.FindResource('Muted')
    $ping.TextAlignment = 'Right'
    $ping.Width = 58
    $ping.Margin = [Windows.Thickness]::new(0,0,14,0)
    $ping.IsHitTestVisible = $true
    $pings[$place.aws] = $ping
    [Windows.Controls.DockPanel]::SetDock($ping,'Right')
    [void]$panel.Children.Add($ping)
    $check = [Windows.Controls.CheckBox]::new()
    $check.Style = $window.FindResource('City')
    $check.Content = $place.city
    $check.Tag = $place
    $check.Add_Click({ Update-Selection })
    $checks[$place.aws] = $check
    [void]$panel.Children.Add($check)
    [void]$ui.Cities.Children.Add($row)
}

function Update-Group {
    $currentGroup = $ui.RegionChoices.SelectedItem
    if (!$currentGroup) { return }
    $ui.RegionTitle.Text = $currentGroup.Name
    $ui.PingNote.Text = switch ($currentGroup.Name) {
        'Europe' { 'Warsaw and Frankfurt share a ping test but use separate network ranges.' }
        'North America' { 'Chicago and Dallas share a test with Columbus. Atlanta shares one with Ashburn, and Seattle with Oregon.' }
        default { 'Ping measures latency to AWS. A dash means the endpoint did not respond.' }
    }
    foreach ($row in $ui.Cities.Children) {
        $row.Visibility = if ($row.Child.Children[2].Tag.group -eq $currentGroup.Name) { 'Visible' } else { 'Collapsed' }
    }
    $ui.WholeGroup.Content = if (@($currentGroup.Places | Where-Object { !$checks[$_.aws].IsChecked }).Count) {
        'Select all'
    } else { 'Deselect all' }
}

function Set-Indicator($text, $color) {
    $ui.RegionStatus.Text = $text
    $ui.RegionStatus.ToolTip = $text
    $ui.Led.Fill = $color
}

function Read-MatchmakingStatus {
    $state.Active = ''
    try {
        $rules = @(Get-PickerRules)
        $state.ResetAllowed = $rules.Count -gt 0
        $active = @($rules | Where-Object Enabled -eq 'True')
        if (!$active.Count) { Set-Indicator 'Filter off' '#797979'; return }
        $description = [string]$active[0].Description
        $batch = $active[0].Name.Split('-')[2]
        if (@($active | Where-Object { $_.Name.Split('-')[2] -ne $batch -or [string]$_.Description -ne $description }).Count) {
            throw 'Multiple sets of filter rules are active.'
        }
        if ($description -match '^BF6v3[ |]((?:only|city|ip)=[^ |]+)[ |](\d+)$') {
            if ([int]$Matches[2] -ne $active.Count) { throw 'The active rule set is incomplete.' }
            $state.Active = $Matches[1]
            $mode,$value = $state.Active -split '=',2
            $keys = $value.Split(',')
            if ($mode -eq 'ip') {
                Set-Indicator "IP filter · $($keys.Count)" '#AED8B7'
                $ui.RegionStatus.ToolTip = $keys -join ', '
                return
            }
            $allowed = @($locationData | Where-Object aws -in $keys)
        } else {
            $blocked = @($active | ForEach-Object { [regex]::Match($_.Name, $script:RulePattern).Groups[1].Value })
            $allowed = @($locationData | Where-Object aws -notin $blocked)
            $state.Active = 'city=' + ($allowed.aws -join ',')
            $mode = 'city'
        }
        $names = @($allowed | ForEach-Object group | Select-Object -Unique)
        $label = if ($allowed.Count -le 2) { $allowed.city -join ', ' }
            elseif ($names.Count -eq 1 -and $allowed.Count -eq @($locationData | Where-Object group -eq $names[0]).Count) { $names[0] }
            else { "$($allowed.Count) locations" }
        $prefix = if ($mode -eq 'only') { 'Strict filter' } else { 'Filter' }
        Set-Indicator "$prefix · $label" '#AED8B7'
        $ui.RegionStatus.ToolTip = "$prefix · " + ($allowed.city -join ', ')
    } catch {
        $state.ResetAllowed = $true
        Set-Indicator 'Check firewall rules' '#D8B38E'
    }
}

function Update-RegionButtons {
    $idle = !$state.RegionWorker
    $state.Plan = ''
    $selected = $state.Chosen
    $ui.Cities.IsEnabled = $idle
    $ui.SelectedList.IsEnabled = $idle
    $ui.Strict.IsEnabled = $idle
    $ui.WholeGroup.IsEnabled = $idle
    $ui.ClearSelection.IsEnabled = $idle -and $selected.Count -gt 0
    $ui.Hosts.IsEnabled = $idle
    $ui.ResetRegion.IsEnabled = $idle
    $ui.ResetRegion.Content = if ($state.ResetAllowed) { 'Disable filter' } else { 'Reset selection' }
    $ui.Note.Text = 'EA assigns the match. The filter stays active after you close the app.'
    if ($ui.IpTab.IsChecked) {
        $ui.ApplyRegion.Content = 'Apply IP filter'
        $ui.HostStatus.Text = 'Enter a server IP address.'
        if ($ui.Hosts.Text.Trim()) {
            try {
                $addresses = [Bf6ServerPicker.AddressPlan]::ParseHosts($ui.Hosts.Text)
                $state.Plan = 'ip=' + ($addresses -join ',')
                $ui.HostStatus.Text = "Addresses · $($addresses.Count)"
            } catch { $ui.HostStatus.Text = $_.Exception.GetBaseException().Message }
        }
        $ui.Message.Text = 'Allow only the listed IP addresses'
    } else {
        $ui.ApplyRegion.Content = 'Apply to BF6'
        $ui.Message.Text = 'Choose at least one location'
        if ($selected.Count) {
            $mode = if ($ui.Strict.IsChecked) { 'only' } else { 'city' }
            $summary = if ($selected.Count -le 2) { $selected.city -join ', ' } else { "$($selected.Count) locations selected" }
            $ui.Message.Text = $summary
            if ($selected.Count -lt $locationData.Count -or $ui.Strict.IsChecked) {
                $state.Plan = "$mode=" + ($selected.aws -join ',')
            } else { $ui.Message.Text = 'All locations selected. Disable the filter to remove restrictions.' }
        }
        if ($ui.ServersTab.IsChecked) {
            $ui.Note.Text = 'Join servers in BF6. Apply to BF6 only changes the location filter.'
        }
    }
    $ui.ApplyRegion.IsEnabled = $idle -and !!$state.Plan -and $state.Active -ne $state.Plan
    if (!$idle) {
        $ui.Message.Text = if ($state.Request -eq 'reset') { 'Disabling filter…' } else { 'Updating firewall rules…' }
    }
    elseif ($state.Notice) { $ui.Message.Text = $state.Notice }
    elseif ($state.Plan -and $state.Active -eq $state.Plan) { $ui.Message.Text = 'This filter is already active.' }
    elseif ($state.Active) { $ui.Note.Text = 'The previous filter is still active. Apply your changes or disable it.' }
}

function Update-Selection {
    $state.Notice = ''
    $state.Chosen = @($locationData | Where-Object { $checks[$_.aws].IsChecked })
    $count = $state.Chosen.Count
    foreach ($g in $groups) {
        $n = @($state.Chosen | Where-Object group -eq $g.Name).Count
        $g.CountText = if ($n) { "$n/$($g.Places.Count)" } else { '' }
    }
    $index = $ui.RegionChoices.SelectedIndex
    $ui.RegionChoices.Items.Refresh()
    if ($index -ge 0 -and $ui.RegionChoices.SelectedIndex -ne $index) { $ui.RegionChoices.SelectedIndex = $index }
    Update-Group
    $ui.RegionCount.Text = "SELECTED  $count"
    $ui.ClearSelection.IsEnabled = $count -gt 0
    $ui.ShowAll.IsEnabled = $count -gt 0
    $ui.ShowAll.IsChecked = $false
    $ui.SelectedList.Children.Clear()
    if (!$count) {
        $empty = New-Text 'Select cities from the list.'
        $empty.Foreground = $window.FindResource('Muted')
        [void]$ui.SelectedList.Children.Add($empty)
    }
    foreach ($place in $state.Chosen) {
        $row = [Windows.Controls.DockPanel]::new()
        $row.MinHeight = 33
        $remove = New-QuietButton '×' $place.aws
        $remove.FontSize = 17
        $remove.ToolTip = "Remove $($place.city)"
        $remove.Add_Click({
            param($sender,$eventArgs)
            $checks[$sender.Tag].IsChecked = $false
            Update-Selection
        })
        [Windows.Controls.DockPanel]::SetDock($remove,'Right')
        [void]$row.Children.Add($remove)
        [void]$row.Children.Add((New-Text $place.city))
        [void]$ui.SelectedList.Children.Add($row)
    }
    $ui.ModeHint.Text = if ($ui.Strict.IsChecked) {
        'Allow external UDP traffic only to EC2 networks in selected cities. This may interrupt matchmaking or voice chat.'
    } else {
        'Block known EC2 networks in unselected cities. Other addresses stay reachable.'
    }
    if (!$SelfTest -and !$state.Loading) {
        try {
            [void][IO.Directory]::CreateDirectory($folderPath)
            [IO.File]::WriteAllText($settingsPath, (@{cities=@($state.Chosen | ForEach-Object aws);strict=$ui.Strict.IsChecked} | ConvertTo-Json))
        } catch { $state.Notice = 'Could not save your selection.' }
    }
    Update-RegionButtons
    Render-Catalog
}

function Reset-Choice {
    foreach ($check in $checks.Values) { $check.IsChecked = $false }
    $ui.Hosts.Clear()
    $ui.Strict.IsChecked = $false
    Update-Selection
    $state.Notice = 'Filter off. Selection cleared.'
    Update-RegionButtons
}

function Start-RegionChange([string]$Selection) {
    if ($state.RegionWorker -or !$Selection -or $SelfTest) { return }
    try {
        $state.Request = $Selection
        if ($Selection -eq 'reset') {
            Read-MatchmakingStatus
            if (!$state.ResetAllowed) { Reset-Choice; return }
        }
        $options = @{
            FilePath = $ExecutablePath; ArgumentList = @('--filter',$Selection)
            WorkingDirectory = [Environment]::SystemDirectory; Verb = 'RunAs'; PassThru = $true; ErrorAction = 'Stop'
            WindowStyle = 'Hidden'
        }
        $state.RegionWorker = Start-Process @options
    } catch { $state.Notice = 'Update canceled. Changing the filter requires administrator approval.' }
    Update-RegionButtons
}

function Complete-RegionChange {
    if (!$state.RegionWorker) { return }
    try {
        if (!$state.RegionWorker.HasExited) { return }
        $code = $state.RegionWorker.ExitCode
    } catch { $code = 1 }
    $state.RegionWorker.Dispose()
    $state.RegionWorker = $null
    Read-MatchmakingStatus
    $state.Notice = switch ($code) {
        0 {
            if ($state.Request -eq 'reset') {
                if (!$state.ResetAllowed) { Reset-Choice; 'Filter disabled. Restart BF6 if it is running.' }
                else { 'Check the firewall rules and select Disable filter again.' }
            } elseif ($state.Active -eq $state.Request) { 'Filter active. Restart BF6 if it is running.' }
            else { 'Windows could not verify the filter status.' }
        }
        4 { 'Check that all Windows Firewall profiles are enabled and allow local rules.' }
        5 { 'Could not find bf6.exe. Select the game executable.' }
        2 { 'File selection canceled.' }
        default { 'Could not update the rules. Check the filter status.' }
    }
    Update-RegionButtons
}

# Older caches store localized display labels instead of stable city IDs.
# Leave unknown locations unassigned until the next successful Portal refresh.
function Get-StoredLocation([string]$Location) {
    if ($Location -in $cityNames.Values -or $Location -in $regionOptions) { return $Location }
    return '—'
}

if (!$SelfTest -and (Test-Path -LiteralPath $savePath)) {
    try {
        foreach ($favorite in ([IO.File]::ReadAllText($savePath) | ConvertFrom-Json)) {
            if ($favorite.Key -and $favorite.Name) {
                $favorite.Source = 'Saved server'
                $favorite.PingHint = 'No recent ping measurement.'
                $favorite.Location = Get-StoredLocation $favorite.Location
                $state.Favorites[$favorite.Key] = $favorite
            }
        }
    } catch { $ui.ActionStatus.Text = 'Could not load saved servers.' }
}

$cachePath = Join-Path $folderPath 'catalog.json'
$timer = [Windows.Threading.DispatcherTimer]::new()
$timer.Interval = [TimeSpan]::FromMilliseconds(450)

function Commit-Favorites {
    $folder = [IO.Path]::GetDirectoryName($savePath)
    [void][IO.Directory]::CreateDirectory($folder)
    $temporary = Join-Path $folder ([guid]::NewGuid().ToString('N') + '.tmp')
    try {
        [IO.File]::WriteAllText($temporary, (ConvertTo-Json -InputObject @($state.Favorites.Values) -Depth 3))
        if ([IO.File]::Exists($savePath)) { [IO.File]::Replace($temporary, $savePath, [NullString]::Value) }
        else { [IO.File]::Move($temporary, $savePath) }
    } finally {
        if ([IO.File]::Exists($temporary)) { [IO.File]::Delete($temporary) }
    }
}

function Show-Server($Item) {
    if ($state.Current -and $Item -and $state.Current.Key -eq $Item.Key) {
        $state.Current = $Item
    } else {
        $state.Current = $Item
        $ui.ActionStatus.Text = ''
    }
    $ui.GoToGame.IsEnabled = $null -ne $Item
    $ui.ToggleFavorite.IsEnabled = $null -ne $Item
    $ui.DetailSource.Text = if ($Item) { $Item.Source } else { '' }
    $ui.DetailName.Text = if ($Item) { $Item.Name } else { 'Select a server' }
    $ui.DetailInfo.Text = if ($Item) {
        (@($Item.Subtitle, $Item.Location, $Item.Players, $(if ($null -ne $Item.Ping) { "$($Item.Ping) ms · BF6 ping" })) |
            Where-Object { $_ -and $_ -ne '—' }) -join "`n"
    } else { 'Select a server to see the map, location and options for joining.' }
    $ui.ToggleFavorite.Content = if ($Item -and $state.Favorites.ContainsKey($Item.Key)) { 'Remove from favorites' } else { 'Add to favorites' }
    $image = if ($Item -and $Item.Image -match '^https://cdn\.gametools\.network/maps/bf6/[a-zA-Z0-9._/%-]+$') { $Item.Image } else { '' }
    if ($state.CurrentMap -eq $image) { return }
    $state.CurrentMap = $image
    $ui.MapFrame.Visibility = 'Collapsed'
    $ui.MapImage.Source = $null
    if (!$image) { return }
    try {
        $bitmap = [Windows.Media.Imaging.BitmapImage]::new()
        $bitmap.Add_DownloadCompleted({
            param($sender, $eventArgs)
            if ($ui.MapImage.Source -eq $sender) { $ui.MapFrame.Visibility = 'Visible' }
        })
        $bitmap.BeginInit()
        $bitmap.DecodePixelWidth = 480
        $bitmap.UriSource = [uri]$image
        $bitmap.EndInit()
        $ui.MapImage.Source = $bitmap
        if (!$bitmap.IsDownloading) { $ui.MapFrame.Visibility = 'Visible' }
    } catch { $ui.MapFrame.Visibility = 'Collapsed' }
}

function Get-SelectionList {
    $byName = @{}
    foreach ($server in $state.Feed.Values) {
        $code = Get-Bf6NameKey $server.Name
        if ($code) {
            if (!$byName.ContainsKey($code)) { $byName[$code] = [Collections.Generic.List[object]]::new() }
            $byName[$code].Add($server)
        }
        $server.Ping = $null
        $server.PingText = '—'
        $server.PingHint = 'Ping appears when this server is visible in the BF6 server browser.'
        $server.Source = 'Portal'
    }
    $combined = @{}
    foreach ($server in $state.Feed.Values) { $combined[$server.Key] = $server }
    foreach ($shot in $state.Game.Values) {
        $matchesByName = $byName[$shot.Code]
        if ($matchesByName -and $matchesByName.Count -eq 1) {
            $item = $matchesByName[0]
            $item.Ping = $shot.Ping
            $item.PingText = $shot.PingText
            $item.PingHint = $shot.PingHint
            $item.Source = 'BF6 · Portal'
        } else { $combined[$shot.Key] = $shot }
    }
    if ($ui.FavoriteServers.IsChecked) {
        foreach ($saved in $state.Favorites.Values) {
            if (!$combined.ContainsKey($saved.Key)) { $combined[$saved.Key] = $saved }
        }
    }
    $query = $ui.Search.Text.Trim()
    $selectedCities = @($state.Chosen | ForEach-Object city)
    $combined.Values | Where-Object {
        (!$ui.FavoriteServers.IsChecked -or $state.Favorites.ContainsKey($_.Key)) -and
        (!$ui.MeasuredServers.IsChecked -or $null -ne $_.Ping) -and
        (!$ui.HasSlots.IsChecked -or ($null -ne $_.FreeSlots -and $_.FreeSlots -gt 0)) -and
        ($ui.ShowAll.IsChecked -or !$selectedCities.Count -or $_.Location -in $selectedCities) -and
        (!$query -or ("$($_.Name) $($_.Subtitle)".IndexOf($query, [StringComparison]::OrdinalIgnoreCase) -ge 0))
    } | Sort-Object -Property @{ Expression = { if ($null -eq $_.Ping) { 100000 } else { $_.Ping } } },
        @{ Expression = 'PlayerCount'; Descending = $true }, Name
}

function Render-Catalog {
    $items = @(Get-SelectionList)
    $scope = if ($ui.ShowAll.IsChecked -or !$state.Chosen.Count) { 'All locations' }
        elseif ($state.Chosen.Count -le 2) { $state.Chosen.city -join ', ' }
        else { "$($state.Chosen.Count) locations" }
    $ui.CatalogSummary.Text = "$scope   /   $($items.Count)"
    $ui.CatalogSummary.ToolTip = $scope
    $signature = ($items | ForEach-Object { "$($_.Key)|$($_.PingText)|$($_.Players)|$($_.Subtitle)|$($_.Source)|$($_.Location)" }) -join "`n"
    if ($state.Signature -cne $signature) {
        $selected = if ($state.Current) { $state.Current.Key }
        $state.Signature = $signature
        $ui.Servers.ItemsSource = $items
        $same = $items | Where-Object Key -eq $selected | Select-Object -First 1
        $ui.Servers.SelectedItem = $same
        if (!$same -and $items.Count) { $ui.Servers.SelectedIndex = 0 }
        if (!$items.Count) { Show-Server $null }
    }
    if ($items.Count) {
        $ui.Empty.Visibility = 'Collapsed'
    } else {
        $ui.Empty.Visibility = 'Visible'
        $ui.Empty.Text = if ($ui.MeasuredServers.IsChecked) {
            'Open the server browser in BF6. Select All locations to include servers with no listed city.'
        } elseif ($ui.FavoriteServers.IsChecked) {
            'Add a server to your favorites or adjust the filters.'
        } elseif ($state.Pending.Count -and !$state.Feed.Count) {
            'Loading Portal servers…'
        } elseif ($state.Chosen.Count -and !$ui.ShowAll.IsChecked) {
            'No matches. Select All locations to include servers with no listed city.'
        } else { 'No servers match your filters.' }
    }
}

function Start-Feed {
    if ($state.Pending.Count) { return }
    $state.LastQuery = Get-Date
    $ui.Refresh.IsEnabled = $false
    $ui.FeedStatus.Text = 'Portal · Refreshing…'
    foreach ($region in 'all','eu','nam','sam','asia','oc','afr') {
        $state.Pending[$region] = [Bf6ServerPicker.LatencyProbe]::ServersAsync($region)
    }
    Render-Catalog
}

function Complete-Feed {
    if (!$state.Pending.Count -or @($state.Pending.Values | Where-Object { !$_.IsCompleted }).Count) { return }
    $new = @{}
    $received = 0
    foreach ($task in $state.Pending.Values) {
        if ($task.Status -ne 'RanToCompletion') { if ($task.IsFaulted) { [void]$task.Exception }; continue }
        try { $data = $task.Result | ConvertFrom-Json } catch { continue }
        if ($null -eq $data.servers) { continue }
        $received++
        foreach ($item in $data.servers) {
            if (!$item.serverId -or [string]::IsNullOrWhiteSpace($item.prefix)) { continue }
            $key = "portal:$($item.serverId)"
            $region = [string]$item.region
            $city = if ($item.regionId) { $cityNames[$item.regionId] }
            $new[$key] = [pscustomobject]@{
                Key = $key; Name = $item.prefix; Source = 'Portal'; Region = $region
                Location = $(if ($city) { $city } elseif ($region) { $region } else { '—' })
                Subtitle = (@($item.currentMap, $item.mode) | Where-Object { $_ }) -join ' · '
                Image = $item.url; Players = "$($item.playerAmount)/$($item.maxPlayers)"
                PlayerCount = [int]$item.playerAmount; FreeSlots = [int]$item.maxPlayers - [int]$item.playerAmount
                Ping = $null; PingText = '—'; PingHint = 'Ping appears when this server is visible in the BF6 server browser.'
            }
        }
    }
    $state.Pending.Clear()
    $ui.Refresh.IsEnabled = $true
    if ($received) {
        $state.Feed = $new
        if (!$SelfTest -and $new.Count) {
            try {
                [void][IO.Directory]::CreateDirectory($folderPath)
                [IO.File]::WriteAllText($cachePath, (ConvertTo-Json -InputObject @($new.Values) -Depth 3 -Compress))
            } catch { }
        }
        $partial = if ($received -lt 7) { ' · Partial results' } else { '' }
        $ui.FeedStatus.Text = "Portal · $($new.Count) servers$partial"
    } else {
        if (!$SelfTest -and !$state.Feed.Count -and [IO.File]::Exists($cachePath)) {
            try {
                foreach ($entry in ([IO.File]::ReadAllText($cachePath) | ConvertFrom-Json)) {
                    if ($entry.Key -like 'portal:*' -and $entry.Name) {
                        $entry.Location = Get-StoredLocation $entry.Location
                        $entry.Players = '—'
                        $entry.PlayerCount = $null
                        $entry.FreeSlots = $null
                        $entry.Image = ''
                        $state.Feed[$entry.Key] = $entry
                    }
                }
            } catch { }
        }
        $ui.FeedStatus.Text = if ($state.Feed.Count) { 'Portal unavailable · Showing saved results' } else { 'Portal unavailable · Select Refresh Portal to retry' }
    }
    Render-Catalog
}

function Add-GameReadings($Rows) {
    if (!$Rows.Count) { return }
    $now = Get-Date
    $state.LastGame = $now
    foreach ($group in ($Rows | Group-Object { Get-Bf6NameKey $_.Name })) {
        if ($group.Count -ne 1 -or $group.Name.Length -lt 4) { continue }
        $row = $group.Group[0]
        $key = 'bf6:' + $group.Name
        $players = if ($row.Players) { $row.Players } else { '—' }
        $current = $null
        $free = $null
        if ($players -match '^(\d+)[/／](\d+)$') {
            $current = [int]$Matches[1]
            $free = [int]$Matches[2] - $current
        }
        $state.Game[$key] = [pscustomobject]@{
            Key = $key; Code = $group.Name; Name = $row.Name; Source = 'BF6 browser'; Region = ''; Location = '—'
            Subtitle = $(if ($row.Subtitle) { $row.Subtitle } else { 'In-game server browser' }); Image = ''; Players = $players
            PlayerCount = $current; FreeSlots = $free; Seen = $now
            Ping = [int]$row.Milliseconds; PingText = "$($row.Milliseconds) ms"; PingHint = 'Read from the in-game server browser.'
        }
    }
    Render-Catalog
}

function Start-GameRead {
    if ($state.Read -or ![Bf6ServerPicker.GameCapture]::IsForegroundGame()) { return }
    if (((Get-Date) - $state.LastScan).TotalSeconds -lt 2.5) { return }
    $state.LastScan = Get-Date
    $state.Worker = [PowerShell]::Create()
    [void]$state.Worker.AddScript('Add-Type -AssemblyName PresentationFramework').AddStatement()
    [void]$state.Worker.AddScript($OcrCode, $false).AddStatement().AddScript({
        $ErrorActionPreference = 'Stop'
        $bytes = [Bf6ServerPicker.GameCapture]::CaptureForegroundGame()
        if (!$bytes) { return [pscustomobject]@{ Rows = @(); State = 'Capture unavailable · Try borderless mode' } }
        try {
            $rows = @(Get-Bf6VisibleServerRows (Read-Bf6Image $bytes))
            [pscustomobject]@{ Rows = $rows; State = 'Waiting for the BF6 server browser' }
        } catch { [pscustomobject]@{ Rows = @(); State = $_.Exception.Message } }
    }.ToString())
    $state.Read = $state.Worker.BeginInvoke()
}

function Complete-GameRead {
    if (!$state.Read -or !$state.Read.IsCompleted) { return }
    try {
        $result = $state.Worker.EndInvoke($state.Read) | Select-Object -First 1
        if ($result.Rows.Count) {
            Add-GameReadings $result.Rows
            $ui.GameStatus.Text = "BF6 · $($state.Game.Count) with ping · $(Get-Date -Format 'HH:mm')"
        } elseif (!$state.Game.Count) {
            $ui.GameStatus.Text = if ($result.State -like 'Capture unavailable*') { $result.State } else { 'Open the server browser in BF6' }
        }
    } catch {
        $ui.GameStatus.Text = 'Could not read the BF6 server browser'
    } finally {
        $state.Worker.Dispose()
        $state.Read = $null
        $state.Worker = $null
    }
}

$ui.Refresh.Add_Click({ Start-Feed })
$ui.Search.Add_TextChanged({ Render-Catalog })
$ui.RegionChoices.Add_SelectionChanged({ Update-Group; $ui.CityScroll.ScrollToTop() })
$ui.Probe.Add_Click({ Start-Pings })
$ui.WholeGroup.Add_Click({
    $places = $ui.RegionChoices.SelectedItem.Places
    $value = @($places | Where-Object { !$checks[$_.aws].IsChecked }).Count -gt 0
    foreach ($place in $places) { $checks[$place.aws].IsChecked = $value }
    Update-Selection
})
$ui.ClearSelection.Add_Click({
    foreach ($check in $checks.Values) { $check.IsChecked = $false }
    Update-Selection
})
$ui.Strict.Add_Click({ Update-Selection })
$ui.ApplyRegion.Add_Click({ Start-RegionChange $state.Plan })
$ui.ResetRegion.Add_Click({ Start-RegionChange 'reset' })
$ui.Hosts.Add_TextChanged({ $state.Notice = ''; Update-RegionButtons })
$ui.ShowAll.Add_Click({ Render-Catalog })
foreach ($control in @($ui.LocationsTab,$ui.ServersTab,$ui.IpTab)) {
    $control.Add_Checked({
        $ui.Places.Visibility = if ($ui.LocationsTab.IsChecked) { 'Visible' } else { 'Collapsed' }
        $ui.Catalog.Visibility = if ($ui.ServersTab.IsChecked) { 'Visible' } else { 'Collapsed' }
        $ui.IpPage.Visibility = if ($ui.IpTab.IsChecked) { 'Visible' } else { 'Collapsed' }
        $state.Notice = ''
        Update-RegionButtons
        if ($ui.ServersTab.IsChecked -and ((Get-Date) - $state.LastQuery).TotalSeconds -ge 45) { Start-Feed }
    })
}
foreach ($control in @($ui.AllServers,$ui.MeasuredServers,$ui.FavoriteServers,$ui.HasSlots)) {
    $control.Add_Checked({ Render-Catalog })
}
$ui.HasSlots.Add_Unchecked({ Render-Catalog })
$ui.Servers.Add_SelectionChanged({ Show-Server $ui.Servers.SelectedItem })
$ui.MapImage.Add_ImageFailed({ $ui.MapFrame.Visibility = 'Collapsed' })
$ui.GoToGame.Add_Click({
    if (!$state.Current) { return }
    try {
        [Windows.Clipboard]::SetText($state.Current.Name)
        $focused = [Bf6ServerPicker.GameCapture]::FocusGame()
        $ui.ActionStatus.Text = if ($focused) {
            'Name copied. Paste it into the server search box.'
        } else {
            'Name copied. Open the BF6 server browser and paste it into the search box.'
        }
    } catch { $ui.ActionStatus.Text = 'Could not copy the server name. Try again.' }
})
$ui.ToggleFavorite.Add_Click({
    $item = $state.Current
    if (!$item) { return }
    $previous = $state.Favorites[$item.Key]
    if ($previous) { $state.Favorites.Remove($item.Key) }
    else {
        $state.Favorites[$item.Key] = [pscustomobject]@{
            Key = $item.Key; Name = $item.Name; Source = 'Saved server'; Region = $item.Region
            Location = $item.Location; Subtitle = $item.Subtitle; Players = '—'; Image = $item.Image
            PlayerCount = $null; FreeSlots = $null; Ping = $null; PingText = '—'; PingHint = 'No recent ping measurement.'
        }
    }
    try { Commit-Favorites } catch {
        if ($previous) { $state.Favorites[$item.Key] = $previous } else { $state.Favorites.Remove($item.Key) }
        $ui.ActionStatus.Text = 'Could not save favorites.'
    }
    Render-Catalog
    Show-Server $state.Current
})
$timer.Add_Tick({
    Complete-Pings
    Complete-Feed
    Complete-GameRead
    Complete-RegionChange
    if ($ui.ServersTab.IsChecked) { Start-GameRead }
    if ($ui.ServersTab.IsChecked -and ((Get-Date) - $state.LastQuery).TotalSeconds -ge 45) { Start-Feed }
    $expired = @($state.Game.Values | Where-Object { ([datetime]::Now - $_.Seen).TotalMinutes -gt 3 })
    if ($expired.Count) {
        foreach ($server in $expired) { $state.Game.Remove($server.Key) }
        if (!$state.Game.Count) { $ui.GameStatus.Text = 'Open the BF6 server browser to refresh ping' }
        Render-Catalog
    }
})
$window.Add_Closed({
    $timer.Stop()
    if ($state.Worker) { $state.Worker.Stop(); $state.Worker.Dispose() }
    if ($state.RegionWorker) { $state.RegionWorker.Dispose() }
})
$window.Add_SourceInitialized({
    [Bf6ServerPicker.GameCapture]::UseDarkTitleBar([Windows.Interop.WindowInteropHelper]::new($window).Handle)
})

Show-Server $null
$state.Loading = $true
if ($SelfTest) { Set-Indicator 'Filter off' '#888888' } else { Read-MatchmakingStatus }
$keys = @()
if (!$SelfTest -and [IO.File]::Exists($settingsPath)) {
    try {
        $settings = [IO.File]::ReadAllText($settingsPath) | ConvertFrom-Json
        $keys = @($settings.cities)
        $ui.Strict.IsChecked = [bool]$settings.strict
    } catch { $keys = @() }
} elseif ($state.Active -match '^(only|city)=(.+)$') {
    $keys = $Matches[2].Split(',')
    $ui.Strict.IsChecked = $Matches[1] -eq 'only'
} elseif (!$SelfTest -and [IO.File]::Exists((Join-Path $folderPath 'region.txt'))) {
    $oldRegions = [IO.File]::ReadAllLines((Join-Path $folderPath 'region.txt'))
    $keys = @($locationData | Where-Object group -in $oldRegions | ForEach-Object aws)
}
foreach ($key in $keys) { if ($key -and $checks.ContainsKey($key)) { $checks[$key].IsChecked = $true } }
$first = $locationData | Where-Object { $checks[$_.aws].IsChecked } | Select-Object -First 1
$ui.RegionChoices.SelectedIndex = if ($first) { [array]::IndexOf($regionOptions,$first.group) } else { 0 }
Update-Selection
$state.Loading = $false
if ($state.Active -match '^ip=(.+)$') { $ui.Hosts.Text = $Matches[1]; $ui.IpTab.IsChecked = $true }
$ui.GameStatus.Text = 'Open the BF6 server browser to measure ping'
if ($SelfTest) {
    function Test-Click($b) {
        $b.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Primitives.ButtonBase]::ClickEvent))
    }
    if ($ui.ApplyRegion.IsEnabled) { throw 'Empty filter enabled.' }
    if ($locationData.Count -ne 24 -or $groups.Count -ne 7) { throw 'Unexpected location count.' }
    if ($ui.RegionTitle.Text -ne 'Europe' -or $ui.ApplyRegion.Content -ne 'Apply to BF6') { throw 'Unexpected location view.' }
    if (!(Test-Bf6BrowserTitle 'Browse Servers') -or !(Test-Bf6BrowserTitle 'Server Browser')) { throw 'Browser heading not recognized.' }
    Test-Click $ui.WholeGroup
    if ($state.Chosen.Count -ne 7) { throw 'Region selection failed.' }
    Test-Click $ui.Cities.Children[0].Child.Children[0]
    if ($state.Plan -ne 'city=eu-central-1') { throw 'Exclusive selection failed.' }
    $ui.RegionChoices.SelectedIndex = 1
    $checks['us-east-1'].IsChecked = $true
    $ui.Strict.IsChecked = $true
    Update-Selection
    if ($state.Plan -ne 'only=eu-central-1,us-east-1') { throw 'Multi-city selection failed.' }
    Test-Click $ui.SelectedList.Children[1].Children[0]
    if ($state.Plan -ne 'only=eu-central-1') { throw 'Removal failed.' }
    $ui.IpTab.IsChecked = $true
    $ui.Hosts.Text = 'bad'
    if ($ui.ApplyRegion.IsEnabled -or $ui.HostStatus.Text -notlike 'Enter a valid IPv4*') { throw 'IP validation failed.' }
    $ui.Hosts.Text = '192.0.2.1, 2001:db8::1'
    if ($state.Plan -ne 'ip=192.0.2.1,2001:db8::1') { throw 'Host mode failed.' }
    $ui.LocationsTab.IsChecked = $true
    $ui.RegionChoices.SelectedIndex = 0
    $ui.ServersTab.IsChecked = $true
    $deadline = [Diagnostics.Stopwatch]::StartNew()
    while ($state.Pending.Count -and $deadline.Elapsed.TotalSeconds -lt 12) {
        Complete-Feed
        Start-Sleep -Milliseconds 80
    }
    if (!$state.Feed.Count) { throw 'Portal catalog is empty.' }
    if (@($ui.Servers.Items | Where-Object Location -ne 'Frankfurt').Count) { throw 'City filter failed.' }
    $filtered = $ui.Servers.Items.Count
    $ui.ShowAll.IsChecked = $true
    Render-Catalog
    if ($ui.Servers.Items.Count -ne $state.Feed.Count) { throw 'Full catalog failed.' }
    $example = $state.Feed.Values | Where-Object { (Get-Bf6NameKey $_.Name).Length -ge 4 } | Select-Object -First 1
    if (!$example) { throw 'The catalog did not contain a usable server name.' }
    Add-GameReadings @([pscustomobject]@{Name=$example.Name; Milliseconds=37; Players=$example.Players})
    $ui.MeasuredServers.IsChecked = $true
    if ($ui.Servers.Items.Count -ne 1 -or $ui.Servers.Items[0].Ping -ne 37) { throw 'Game ping integration failed.' }
    $ui.LocationsTab.IsChecked = $true
    $ui.RegionChoices.SelectedIndex = 3
    $tokyoRow = @($ui.Cities.Children | Where-Object { $_.Child.Children[0].Tag -eq 'ap-northeast-1' })[0]
    Test-Click $tokyoRow.Child.Children[0]
    if ($state.Plan -ne 'only=ap-northeast-1' -or $ui.RegionTitle.Text -ne 'Asia') { throw 'Tokyo selection failed' }
    $state.ResetAllowed = $false
    Reset-Choice
    if ($state.Plan -or $state.Chosen.Count -or $ui.ApplyRegion.IsEnabled -or !$ui.ResetRegion.IsEnabled) { throw 'Reset failed' }
    if ($ui.ResetRegion.Content -ne 'Reset selection' -or $ui.RegionStatus.Text -ne 'Filter off') { throw 'Unexpected filter status.' }
    $window.Close()
    if ($window.Title -ne "BF6 Server Picker v$AppVersion" -or $window.FindName('VersionLabel').Text -ne "v$AppVersion") {
        throw 'Incorrect app version in window.'
    }
    [pscustomobject]@{ Version=$AppVersion; Servers=$state.Feed.Count; Frankfurt=$filtered; GameReadings=$state.Game.Count } | ConvertTo-Json -Compress
    return
}
$timer.Start()
Start-Pings
[void]$window.ShowDialog()
