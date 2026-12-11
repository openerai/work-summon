# 워크 소환 - 열려 있는 폴더 창 묶음을 '워크'로 저장해 두고 한 번에 다시 띄운다.
#   WorkSummon.ps1                 창 열기
#   WorkSummon.ps1 -Summon "이름"   창 없이 그 워크를 바로 소환
#   WorkSummon.ps1 -Save "이름"     창 없이 지금 열린 폴더들을 그 이름으로 저장
# 화면: 어두운 바탕, Pretendard 글꼴, 알약형 버튼, 주황은 주 버튼 하나에만 쓴다.
param(
    [string]$Summon,
    [string]$Save,
    [string]$SmokeTest   # 개발용: 화면을 이 경로에 PNG로 저장하고 닫는다
)

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml, UIAutomationClient, UIAutomationTypes
Add-Type @"
using System; using System.Runtime.InteropServices;
public static class WsWin {
    [DllImport("user32.dll")] public static extern bool IsZoomed(IntPtr h);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr h);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern IntPtr FindWindowEx(IntPtr parent, IntPtr after, string cls, IntPtr title);
    [DllImport("user32.dll")] public static extern IntPtr SendMessageTimeout(IntPtr h, uint msg, IntPtr w, IntPtr l, uint flags, uint ms, out IntPtr result);
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint msg, IntPtr w, IntPtr l);
    [DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr h, int attr, ref int value, int size);
}
public class WsWorkRow { public string Name { get; set; } public string Meta { get; set; } }
public class WsFolderRow {
    public bool IsHeader { get; set; } public bool Missing { get; set; } public int Index { get; set; }
    public string Title { get; set; } public string Path { get; set; }
}
"@

$script:DataFile = Join-Path $PSScriptRoot 'works.json'
if ($env:WORKSUMMON_DATA) { $script:DataFile = $env:WORKSUMMON_DATA }   # 테스트용: 다른 목록 파일 쓰기
$script:Works = New-Object System.Collections.ArrayList
$script:Shell = New-Object -ComObject Shell.Application

# ---------- 저장소 ----------
function Import-Works {
    $script:Works.Clear()
    if (-not (Test-Path -LiteralPath $script:DataFile)) { return }
    $data = [IO.File]::ReadAllText($script:DataFile, [Text.Encoding]::UTF8) | ConvertFrom-Json
    foreach ($w in @($data.works)) {
        if ($null -eq $w) { continue }
        # 탭 묶음을 기록하기 전에 저장된 워크: 위치와 크기가 똑같던 창들을 한 창의 탭으로 본다
        $byRect = @{}
        foreach ($f in @($w.folders | Where-Object { $_ })) {
            if ($f.PSObject.Properties['group']) { continue }
            $g = $null
            if ($null -ne $f.left) {
                $rect = "$($f.left),$($f.top),$($f.width),$($f.height)"
                if (-not $byRect.ContainsKey($rect)) { $byRect[$rect] = $byRect.Count + 1 }
                $g = $byRect[$rect]
            }
            $f | Add-Member -NotePropertyName group -NotePropertyValue $g
        }
        [void]$script:Works.Add([pscustomobject]@{ name = [string]$w.name; folders = @($w.folders | Where-Object { $_ }) })
    }
}

function Export-Works {
    $json = [pscustomobject]@{ works = @($script:Works.ToArray()) } | ConvertTo-Json -Depth 6
    [IO.File]::WriteAllText($script:DataFile, $json, (New-Object Text.UTF8Encoding($false)))
}

function Get-Work([string]$name) {
    foreach ($w in $script:Works) { if ($w.name -eq $name) { return $w } }
    return $null
}

function Set-Work([string]$name, $folders) {
    $w = Get-Work $name
    if ($w) { $w.folders = @($folders) }
    else { [void]$script:Works.Add([pscustomobject]@{ name = $name; folders = @($folders) }) }
    Export-Works
}

# 워크의 폴더를 창 단위로 묶는다. 묶음 번호가 없는 폴더는 혼자 한 창.
# 각 항목: @{ f = 폴더; index = 워크 안에서의 순번 }
function Get-WorkGroups($work) {
    $groups = [ordered]@{}
    $i = -1
    foreach ($f in @($work.folders)) {
        $i++
        $key = if ($null -ne $f.group) { "g$($f.group)" } else { "s$i" }
        if (-not $groups.Contains($key)) { $groups[$key] = New-Object System.Collections.ArrayList }
        [void]$groups[$key].Add([pscustomobject]@{ f = $f; index = $i })
    }
    return $groups
}

# 테스트용: WORKSUMMON_LOG에 파일 경로를 주면 소환 과정을 적는다
function Write-WsLog([string]$text) {
    if ($env:WORKSUMMON_LOG) { Add-Content -LiteralPath $env:WORKSUMMON_LOG -Value ("{0:HH:mm:ss.fff} {1}" -f (Get-Date), $text) -Encoding UTF8 }
}

# ---------- 탐색기 창 ----------
function Get-ExplorerWindows {
    $list = @()
    foreach ($w in $script:Shell.Windows()) {
        try {
            if ($w.FullName -notlike '*explorer.exe') { continue }
            $path = $w.Document.Folder.Self.Path
            if (-not $path) { continue }
            # 탐색기는 빨리 띄우려고 보이지 않는 예비 창을 하나 들고 있다. 그건 열린 폴더가 아니다.
            $visible = [WsWin]::IsWindowVisible([IntPtr][long]$w.HWND)
            $list += [pscustomobject]@{ com = $w; hwnd = [long]$w.HWND; path = [string]$path; title = [string]$w.Document.Folder.Title; visible = $visible }
        } catch { }
    }
    return $list
}

# 창의 탭 줄에 보이는 탭 이름을 왼쪽부터 읽는다. 읽지 못하면 $null (탭이 없는 Windows 10 등).
function Get-TabStripNames([long]$hwnd) {
    try {
        $A = [System.Windows.Automation.AutomationElement]
        $scope = [System.Windows.Automation.TreeScope]::Descendants
        $root = $A::FromHandle([IntPtr]$hwnd)
        $strip = $root.FindFirst($scope, (New-Object System.Windows.Automation.PropertyCondition($A::ControlTypeProperty, [System.Windows.Automation.ControlType]::Tab)))
        if (-not $strip) { return $null }
        $items = $strip.FindAll($scope, (New-Object System.Windows.Automation.PropertyCondition($A::ControlTypeProperty, [System.Windows.Automation.ControlType]::TabItem)))
        return @($items | ForEach-Object { [string]$_.Current.Name })
    } catch { Write-WsLog "tab order read failed: $_"; return $null }
}

# 한 창의 탭들을 화면에 보이는 순서로 정렬한다.
# Shell.Application은 탭을 '연 순서'로 돌려주므로, 끌어서 옮긴 탭은 화면 순서와 다르다.
# 탭 줄의 이름과 폴더 제목을 맞춰 순서를 정하고, 맞추지 못한 탭은 원래 순서대로 뒤에 붙인다.
function Sort-TabsByScreen([long]$hwnd, $tabs) {
    $tabs = @($tabs)
    if ($tabs.Count -lt 2) { return $tabs }
    $names = Get-TabStripNames $hwnd
    if (-not $names) { return $tabs }
    $left = [System.Collections.ArrayList]@($tabs)
    $sorted = @()
    foreach ($n in $names) {
        for ($i = 0; $i -lt $left.Count; $i++) {
            if ($left[$i].title -eq $n) { $sorted += $left[$i]; $left.RemoveAt($i); break }
        }
    }
    Write-WsLog "tab order hwnd=$hwnd screen=[$($names -join ' | ')] unmatched=$($left.Count)"
    return @($sorted + @($left))
}

# 지금 열려 있는 폴더 창(탭 포함)을 저장용 목록으로. 탭은 화면에 보이는 순서대로 담는다.
function Get-OpenFolders {
    $out = @()
    $byWindow = [ordered]@{}   # 같은 창의 탭들은 HWND가 같다 -> 한 묶음
    foreach ($e in Get-ExplorerWindows) {
        if (-not $e.visible) { continue }
        $key = "h$($e.hwnd)"
        if (-not $byWindow.Contains($key)) { $byWindow[$key] = New-Object System.Collections.ArrayList }
        [void]$byWindow[$key].Add($e)
    }
    $group = 0
    foreach ($key in @($byWindow.Keys)) {
        $group++
        $tabs = @($byWindow[$key])
        foreach ($e in (Sort-TabsByScreen $tabs[0].hwnd $tabs)) {
            $w = $e.com
            $f = [ordered]@{ path = $e.path; title = $e.title; group = $group; left = $null; top = $null; width = $null; height = $null; max = $false }
            try {
                $f.max = [WsWin]::IsZoomed([IntPtr]$e.hwnd)
                if ($w.Left -gt -30000) {   # 최소화된 창은 좌표가 의미 없다
                    $f.left = [int]$w.Left; $f.top = [int]$w.Top; $f.width = [int]$w.Width; $f.height = [int]$w.Height
                }
            } catch { }
            $out += [pscustomobject]$f
        }
    }
    return $out
}

function Test-FolderExists($f) {
    if ($f.path.StartsWith('::')) { return $true }   # 홈, 내 PC 같은 가상 폴더
    return (Test-Path -LiteralPath $f.path)
}

function Get-OpenTarget($f) {
    if ($f.path.StartsWith('::')) { return "shell:$($f.path)" }
    return $f.path
}

# 탐색기 창에 새 탭을 하나 만들고 그 탭을 돌려준다. 실패하면 $null.
# (탐색기에는 탭을 여는 공식 API가 없어서, Ctrl+T와 같은 내부 명령을 창에 직접 보낸다)
function Add-ExplorerTab([long]$hwnd) {
    $count = @(Get-ExplorerWindows | Where-Object { $_.hwnd -eq $hwnd }).Count
    # 방금 뜬 창은 탭 영역이 아직 안 만들어졌을 수 있어 잠깐 기다린다
    $tabHost = [IntPtr]::Zero
    $hostDeadline = (Get-Date).AddSeconds(3)
    while ($tabHost -eq [IntPtr]::Zero -and (Get-Date) -lt $hostDeadline) {
        $tabHost = [WsWin]::FindWindowEx([IntPtr]$hwnd, [IntPtr]::Zero, 'ShellTabWindowClass', [IntPtr]::Zero)
        if ($tabHost -eq [IntPtr]::Zero) { Start-Sleep -Milliseconds 150 }
    }
    if ($tabHost -eq [IntPtr]::Zero) { return $null }
    foreach ($try in 1..2) {   # 창이 막 떠서 명령을 놓치는 경우가 있어 한 번 더 시도한다
        $r = [IntPtr]::Zero   # 창이 응답하지 않아도 2초 넘게 붙잡히지 않는다
        [void][WsWin]::SendMessageTimeout($tabHost, 0x0111, [IntPtr]0xA21B, [IntPtr]::Zero, 2, 2000, [ref]$r)
        $deadline = (Get-Date).AddSeconds(3)
        while ((Get-Date) -lt $deadline) {
            Start-Sleep -Milliseconds 100
            $tabs = @(Get-ExplorerWindows | Where-Object { $_.hwnd -eq $hwnd })
            if ($tabs.Count -gt $count) { return $tabs[-1] }
        }
    }
    return $null
}

# 워크의 폴더를 전부 열고(탭 묶음은 한 창의 탭으로), 저장해 둔 위치와 크기로 되돌린다.
# 못 연 폴더 경로를 돌려준다.
function Invoke-Summon($work, [bool]$closeOthers) {
    if ($closeOthers) {
        # 창의 X를 누른 것과 같은 명령으로 닫는다. 탭을 하나씩 닫으면(COM Quit) 창이 숨은 채 남아서
        # 다음에 같은 폴더를 열 때 그 숨은 창이 재사용되고, 화면에 안 보인다.
        $closing = @{}
        foreach ($e in Get-ExplorerWindows) { if ($e.visible) { $closing[$e.hwnd] = $true } }
        foreach ($h in @($closing.Keys)) { [void][WsWin]::PostMessage([IntPtr]$h, 0x0112, [IntPtr]0xF060, [IntPtr]::Zero) }
        $closeDeadline = (Get-Date).AddSeconds(5)
        do { Start-Sleep -Milliseconds 200 } while (@($closing.Keys | Where-Object { [WsWin]::IsWindow([IntPtr]$_) }).Count -gt 0 -and (Get-Date) -lt $closeDeadline)
    }

    $missing = @()
    $seen = @{}
    $groups = Get-WorkGroups $work
    foreach ($key in @($groups.Keys)) {
        $members = @()
        foreach ($m in $groups[$key]) {
            if (Test-FolderExists $m.f) { $members += $m.f } else { $missing += $m.f.path }
        }
        if ($members.Count -eq 0) { continue }
        $first = $members[0]
        $before = @{}
        foreach ($e in Get-ExplorerWindows) { if ($e.visible) { $before[$e.hwnd] = $true } }
        try { $script:Shell.Open((Get-OpenTarget $first)) } catch { Write-WsLog "open failed: $($first.path) :: $_"; $missing += $first.path; continue }

        # 새로 뜬 창을 찾는다
        $win = $null
        $deadline = (Get-Date).AddSeconds(8)
        while (-not $win -and (Get-Date) -lt $deadline) {
            Start-Sleep -Milliseconds 200
            foreach ($e in Get-ExplorerWindows) {
                if (-not $before[$e.hwnd] -and $e.path -eq $first.path) { $win = $e; break }
            }
        }
        Write-WsLog "group $key first=$($first.path) window=$(if ($win) { $win.hwnd } else { 'not found' })"
        if (-not $win) { foreach ($e in Get-ExplorerWindows) { Write-WsLog "    seen hwnd=$($e.hwnd) visible=$($e.visible) before=$([bool]$before[$e.hwnd]) path=$($e.path)" } }
        if (-not $win) {   # 창을 못 잡았으면 나머지는 그냥 따로 연다
            foreach ($f in @($members | Select-Object -Skip 1)) { try { $script:Shell.Open((Get-OpenTarget $f)) } catch { $missing += $f.path } }
            continue
        }

        # 같은 자리에 저장된 창끼리는 조금씩 비켜 놓는다
        $rect = "$($first.left),$($first.top),$($first.width),$($first.height)"
        $n = [int]$seen[$rect]; $seen[$rect] = $n + 1
        $shift = 32 * ($n % 10)
        try {
            if ($null -ne $first.left -and $null -ne $first.width) {
                $win.com.Left = [int]$first.left + $shift; $win.com.Top = [int]$first.top + $shift
                $win.com.Width = [int]$first.width; $win.com.Height = [int]$first.height
            }
        } catch { }

        # 나머지는 이 창에 새 탭을 만들어 그 탭을 해당 폴더로 보낸다
        if ($members.Count -gt 1) { Start-Sleep -Milliseconds 400 }   # 창이 자리 잡을 시간
        foreach ($f in @($members | Select-Object -Skip 1)) {
            $tab = Add-ExplorerTab $win.hwnd
            $ok = $false
            if ($tab) { try { $tab.com.Navigate2((Get-OpenTarget $f)); $ok = $true } catch { Write-WsLog "navigate failed: $_" } }
            Write-WsLog "  tab $($f.path) -> $(if ($ok) { 'tab' } elseif ($tab) { 'navigate failed' } else { 'no tab' })"
            if (-not $ok) { try { $script:Shell.Open((Get-OpenTarget $f)) } catch { Write-WsLog "fallback open failed: $_"; $missing += $f.path } }
            Start-Sleep -Milliseconds 150
        }
        if ($first.max) { [void][WsWin]::ShowWindow([IntPtr]$win.hwnd, 3) }
    }
    return $missing
}

# 소환하고, 못 연 폴더 경로만 깔끔하게 돌려준다
function Invoke-SummonClean($work, [bool]$closeOthers) {
    return @(Invoke-Summon $work $closeOthers | Where-Object { $_ -is [string] -and $_ })
}

function New-WorkShortcut([string]$name) {
    $safe = ($name -replace '[\\/:*?"<>|]', '_')
    $lnkPath = Join-Path ([Environment]::GetFolderPath('Desktop')) "워크 - $safe.lnk"
    $ws = New-Object -ComObject WScript.Shell
    $lnk = $ws.CreateShortcut($lnkPath)
    $lnk.TargetPath = Join-Path $PSHOME 'powershell.exe'
    $lnk.Arguments = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$PSCommandPath`" -Summon `"$name`""
    $lnk.WorkingDirectory = $PSScriptRoot
    $lnk.WindowStyle = 7
    $ico = Join-Path $PSScriptRoot 'assets\work-summon.ico'
    $lnk.IconLocation = if (Test-Path -LiteralPath $ico) { "$ico,0" } else { "$env:SystemRoot\System32\shell32.dll,2" }
    $lnk.Save()
    return $lnkPath
}

# ---------- 화면 공통 ----------
# 바탕 #18181A / #28282B / #3B3B40 / #46464D, 선 #525259
# 글자 #FFFFFF / #EBEBEB / #CCCCCC / #A6A6A6 / #8C8C8C
# 주 버튼 #FF6820 (호버 #FF7A3D, 누름 #E55C19), 오류 #F96960
$script:StylesXaml = @'
<ResourceDictionary xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
                    xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml">
  <Style x:Key="FocusRing">
    <Setter Property="Control.Template">
      <Setter.Value>
        <ControlTemplate>
          <Rectangle Margin="-4" RadiusX="24" RadiusY="24" Stroke="#FF6820" StrokeThickness="2"/>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>

  <Style x:Key="Pill" TargetType="Button">
    <Setter Property="Foreground" Value="#FFFFFF"/>
    <Setter Property="FontWeight" Value="SemiBold"/>
    <Setter Property="FontSize" Value="14"/>
    <Setter Property="Height" Value="40"/>
    <Setter Property="Padding" Value="20,0"/>
    <Setter Property="Cursor" Value="Hand"/>
    <Setter Property="FocusVisualStyle" Value="{StaticResource FocusRing}"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="Button">
          <Border x:Name="bd" Background="#3B3B40" CornerRadius="20" Padding="{TemplateBinding Padding}">
            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="Background" Value="#46464D"/></Trigger>
            <Trigger Property="IsPressed" Value="True"><Setter TargetName="bd" Property="Background" Value="#333337"/></Trigger>
            <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.4"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>

  <Style x:Key="PillPrimary" TargetType="Button" BasedOn="{StaticResource Pill}">
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="Button">
          <Border x:Name="bd" Background="#FF6820" CornerRadius="20" Padding="{TemplateBinding Padding}">
            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="Background" Value="#FF7A3D"/></Trigger>
            <Trigger Property="IsPressed" Value="True"><Setter TargetName="bd" Property="Background" Value="#E55C19"/></Trigger>
            <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.4"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>

  <Style TargetType="ScrollBar">
    <Setter Property="Width" Value="8"/>
    <Setter Property="MinWidth" Value="8"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="ScrollBar">
          <Grid Background="Transparent">
            <Track x:Name="PART_Track" IsDirectionReversed="True">
              <Track.Thumb>
                <Thumb>
                  <Thumb.Template>
                    <ControlTemplate TargetType="Thumb">
                      <Border Background="#525259" CornerRadius="4"/>
                    </ControlTemplate>
                  </Thumb.Template>
                </Thumb>
              </Track.Thumb>
            </Track>
          </Grid>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>

  <Style x:Key="DarkList" TargetType="ListBox">
    <Setter Property="Background" Value="Transparent"/>
    <Setter Property="BorderThickness" Value="0"/>
    <Setter Property="Padding" Value="0"/>
    <Setter Property="Foreground" Value="#EBEBEB"/>
    <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
    <Setter Property="ScrollViewer.HorizontalScrollBarVisibility" Value="Disabled"/>
    <Setter Property="ScrollViewer.VerticalScrollBarVisibility" Value="Auto"/>
  </Style>

  <Style x:Key="RowItem" TargetType="ListBoxItem">
    <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
    <Setter Property="HorizontalContentAlignment" Value="Stretch"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="ListBoxItem">
          <Border x:Name="bd" Background="Transparent" CornerRadius="12" Padding="12,8" Margin="0,0,6,2">
            <ContentPresenter/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="Background" Value="#323236"/></Trigger>
            <Trigger Property="IsSelected" Value="True"><Setter TargetName="bd" Property="Background" Value="#3B3B40"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>

  <Style x:Key="FolderItem" TargetType="ListBoxItem" BasedOn="{StaticResource RowItem}">
    <Style.Triggers>
      <DataTrigger Binding="{Binding IsHeader}" Value="True">
        <Setter Property="IsHitTestVisible" Value="False"/>
        <Setter Property="Focusable" Value="False"/>
      </DataTrigger>
    </Style.Triggers>
  </Style>

  <Style x:Key="Check" TargetType="CheckBox">
    <Setter Property="Foreground" Value="#CCCCCC"/>
    <Setter Property="FontSize" Value="14"/>
    <Setter Property="Cursor" Value="Hand"/>
    <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="CheckBox">
          <StackPanel Orientation="Horizontal" Background="Transparent">
            <Border x:Name="box" Width="20" Height="20" CornerRadius="4" BorderThickness="2" BorderBrush="#525259" Background="Transparent" VerticalAlignment="Center">
              <Path x:Name="mark" Data="M 3,8 L 7,12 L 13,4" Stroke="#18181A" StrokeThickness="2" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round" Visibility="Collapsed"/>
            </Border>
            <ContentPresenter Margin="12,0,0,0" VerticalAlignment="Center"/>
          </StackPanel>
          <ControlTemplate.Triggers>
            <Trigger Property="IsChecked" Value="True">
              <Setter TargetName="mark" Property="Visibility" Value="Visible"/>
              <Setter TargetName="box" Property="Background" Value="#EBEBEB"/>
              <Setter TargetName="box" Property="BorderBrush" Value="#EBEBEB"/>
            </Trigger>
            <Trigger Property="IsMouseOver" Value="True"><Setter Property="Foreground" Value="#FFFFFF"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>

  <Style x:Key="Field" TargetType="TextBox">
    <Setter Property="Foreground" Value="#FFFFFF"/>
    <Setter Property="CaretBrush" Value="#FFFFFF"/>
    <Setter Property="SelectionBrush" Value="#757580"/>
    <Setter Property="FontSize" Value="16"/>
    <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="TextBox">
          <Border x:Name="bd" Background="#18181A" CornerRadius="12" BorderThickness="1" BorderBrush="#3B3B40" Padding="14,12">
            <ScrollViewer x:Name="PART_ContentHost"/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="bd" Property="BorderBrush" Value="#757580"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>
</ResourceDictionary>
'@

$script:Styles = [Windows.Markup.XamlReader]::Parse($script:StylesXaml)

# Pretendard는 fonts 폴더의 파일을 직접 쓴다(설치 불필요). 없으면 맑은 고딕.
$fontDir = Join-Path $PSScriptRoot 'fonts'
if (Test-Path -LiteralPath (Join-Path $fontDir 'Pretendard-Regular.otf')) {
    $script:UiFont = New-Object Windows.Media.FontFamily((New-Object Uri("$fontDir\")), './#Pretendard, Malgun Gothic')
} else {
    $script:UiFont = New-Object Windows.Media.FontFamily('Malgun Gothic')
}

function New-WsWindow([string]$xaml) {
    $w = [Windows.Markup.XamlReader]::Parse($xaml)
    $w.Resources.MergedDictionaries.Add($script:Styles)
    $w.FontFamily = $script:UiFont
    return $w
}

function Save-Shot($element, [string]$path) {
    $rtb = New-Object Windows.Media.Imaging.RenderTargetBitmap([int]$element.ActualWidth, [int]$element.ActualHeight, 96, 96, [Windows.Media.PixelFormats]::Pbgra32)
    $rtb.Render($element)
    $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder
    $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($rtb))
    $fs = [IO.File]::Create($path)
    try { $enc.Save($fs) } finally { $fs.Close() }
}

$script:DialogXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent" ResizeMode="NoResize"
        ShowInTaskbar="False" SizeToContent="Height" Width="520" UseLayoutRounding="True">
  <Border x:Name="Card" Margin="40" Background="#28282B" CornerRadius="24" Padding="32">
    <Border.Effect>
      <DropShadowEffect Color="#000000" Opacity="0.6" BlurRadius="48" ShadowDepth="16" Direction="270"/>
    </Border.Effect>
    <StackPanel>
      <TextBlock x:Name="TxtTitle" FontSize="20" FontWeight="SemiBold" Foreground="#FFFFFF" TextWrapping="Wrap"/>
      <TextBlock x:Name="TxtMessage" FontSize="14" Foreground="#CCCCCC" TextWrapping="Wrap" LineHeight="21" Margin="0,12,0,0"/>
      <TextBox x:Name="TxtInput" Style="{DynamicResource Field}" Margin="0,24,0,0" Visibility="Collapsed"/>
      <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,32,0,0">
        <Button x:Name="BtnCancel" Content="취소" Style="{DynamicResource Pill}" MinWidth="96" Margin="0,0,8,0" IsCancel="True"/>
        <Button x:Name="BtnOk" Content="확인" Style="{DynamicResource PillPrimary}" MinWidth="96" IsDefault="True"/>
      </StackPanel>
    </StackPanel>
  </Border>
</Window>
'@

# 어두운 대화 상자. -Ask: 입력받은 글자(취소하면 빈 문자열), -Confirm: $true/$false, 둘 다 아니면 알림.
function Show-WsDialog {
    param([string]$Title, [string]$Message, [switch]$Ask, [switch]$Confirm, [string]$Default = '', [string]$OkText = '확인', [string]$ShotPath)
    $dlg = New-WsWindow $script:DialogXaml
    $dlg.FindName('TxtTitle').Text = $Title
    $msg = $dlg.FindName('TxtMessage'); $msg.Text = $Message
    if (-not $Message) { $msg.Visibility = 'Collapsed' }
    $field = $dlg.FindName('TxtInput')
    $ok = $dlg.FindName('BtnOk'); $ok.Content = $OkText
    $cancel = $dlg.FindName('BtnCancel')
    if ($Ask) { $field.Visibility = 'Visible'; $field.Text = $Default }
    if (-not $Ask -and -not $Confirm) { $cancel.Visibility = 'Collapsed' }
    if ($script:MainWindow -and $script:MainWindow.IsVisible) { $dlg.Owner = $script:MainWindow; $dlg.WindowStartupLocation = 'CenterOwner' }
    else { $dlg.WindowStartupLocation = 'CenterScreen'; $dlg.Topmost = $true }

    $script:DlgOk = $false
    $ok.Add_Click({ $script:DlgOk = $true; $dlg.Close() })
    $dlg.Add_MouseLeftButtonDown({ try { $dlg.DragMove() } catch { } })
    $dlg.Add_ContentRendered({
        if ($Ask) { [void]$field.Focus(); $field.SelectAll() } else { [void]$ok.Focus() }
        if ($ShotPath) { Save-Shot $dlg $ShotPath; $dlg.Close() }
    })
    [void]$dlg.ShowDialog()

    if ($Ask) { if ($script:DlgOk) { return $field.Text.Trim() } else { return '' } }
    if ($Confirm) { return $script:DlgOk }
    return $true
}

function Show-Missing($missing) {
    $missing = @($missing | Where-Object { $_ -is [string] -and $_ })
    Write-WsLog "missing: $($missing -join ' | ')"
    if ($missing.Count -eq 0) { return }
    [void](Show-WsDialog -Title "폴더 $(@($missing).Count)개를 열지 못했습니다" -Message ("네트워크 드라이브가 아직 연결되지 않았을 수 있습니다.`n`n" + (@($missing) -join "`n")))
}

# ---------- 명령줄 모드 ----------
Import-Works

if ($Save) {
    $folders = @(Get-OpenFolders)
    if ($folders.Count -eq 0) { Write-Output '열려 있는 폴더 창이 없습니다.'; exit 1 }
    Set-Work $Save $folders
    Write-Output "'$Save' 저장: 폴더 $($folders.Count)개"
    exit 0
}

if ($Summon) {
    $w = Get-Work $Summon
    if (-not $w) {
        [void](Show-WsDialog -Title '워크를 찾을 수 없습니다' -Message "'$Summon' 워크가 목록에 없습니다.")
        exit 1
    }
    Show-Missing (Invoke-SummonClean $w $false)
    exit 0
}

# ---------- 메인 창 ----------
$script:MainXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="워크 소환" Width="1200" Height="740" MinWidth="900" MinHeight="560"
        WindowStartupLocation="CenterScreen" Background="#18181A" Foreground="#EBEBEB" UseLayoutRounding="True">
  <Grid x:Name="Root" Background="#18181A">
    <Grid Margin="32,28,32,24">
      <Grid.RowDefinitions>
        <RowDefinition Height="Auto"/>
        <RowDefinition Height="*"/>
        <RowDefinition Height="Auto"/>
      </Grid.RowDefinitions>

      <StackPanel Grid.Row="0" Margin="0,0,0,24">
        <TextBlock Text="워크 소환" FontSize="24" FontWeight="SemiBold" Foreground="#FFFFFF"/>
        <TextBlock Text="작업하던 폴더 묶음을 저장해 두고, 한 번에 다시 엽니다." FontSize="14" Foreground="#A6A6A6" Margin="0,6,0,0"/>
      </StackPanel>

      <Grid Grid.Row="1">
        <Grid.ColumnDefinitions>
          <ColumnDefinition Width="300"/>
          <ColumnDefinition Width="16"/>
          <ColumnDefinition Width="*"/>
        </Grid.ColumnDefinitions>

        <Border Grid.Column="0" Background="#28282B" CornerRadius="24" Padding="24">
          <DockPanel>
            <TextBlock DockPanel.Dock="Top" Text="워크" FontSize="18" FontWeight="SemiBold" Margin="0,0,0,12"/>
            <Button DockPanel.Dock="Bottom" x:Name="BtnNew" Content="지금 열린 폴더들 저장" Style="{DynamicResource Pill}" Margin="0,16,0,0"/>
            <ListBox x:Name="LstWorks" Style="{DynamicResource DarkList}" ItemContainerStyle="{DynamicResource RowItem}" Margin="-12,0,-12,0">
              <ListBox.ItemTemplate>
                <DataTemplate>
                  <StackPanel>
                    <TextBlock Text="{Binding Name}" FontSize="14" FontWeight="SemiBold" Foreground="#EBEBEB" TextTrimming="CharacterEllipsis"/>
                    <TextBlock Text="{Binding Meta}" FontSize="12" Foreground="#8C8C8C" Margin="0,2,0,0"/>
                  </StackPanel>
                </DataTemplate>
              </ListBox.ItemTemplate>
            </ListBox>
          </DockPanel>
        </Border>

        <Border Grid.Column="2" Background="#28282B" CornerRadius="24" Padding="24">
          <DockPanel>
            <Grid DockPanel.Dock="Top" Margin="0,0,0,12">
              <Grid.ColumnDefinitions>
                <ColumnDefinition Width="*"/>
                <ColumnDefinition Width="Auto"/>
              </Grid.ColumnDefinitions>
              <StackPanel Grid.Column="0" VerticalAlignment="Center" Margin="0,0,16,0">
                <TextBlock x:Name="TxtName" FontSize="18" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
                <TextBlock x:Name="TxtMeta" FontSize="13" Foreground="#8C8C8C" Margin="0,2,0,0"/>
              </StackPanel>
              <Button Grid.Column="1" x:Name="BtnSummon" Content="소환" Style="{DynamicResource PillPrimary}" MinWidth="128"/>
            </Grid>
            <WrapPanel DockPanel.Dock="Bottom" Margin="0,16,0,-8">
              <Button x:Name="BtnUpdate" Content="지금 열린 폴더로 갱신" Style="{DynamicResource Pill}" Margin="0,0,8,8"/>
              <Button x:Name="BtnAdd" Content="폴더 추가" Style="{DynamicResource Pill}" Margin="0,0,8,8"/>
              <Button x:Name="BtnRemove" Content="폴더 빼기" Style="{DynamicResource Pill}" Margin="0,0,8,8"/>
              <Button x:Name="BtnLink" Content="바탕화면 바로가기" Style="{DynamicResource Pill}" Margin="0,0,8,8"/>
              <Button x:Name="BtnRename" Content="이름 변경" Style="{DynamicResource Pill}" Margin="0,0,8,8"/>
              <Button x:Name="BtnDelete" Content="워크 삭제" Style="{DynamicResource Pill}" Margin="0,0,8,8"/>
            </WrapPanel>
            <Grid>
              <ListBox x:Name="LstFolders" SelectionMode="Extended" Style="{DynamicResource DarkList}" ItemContainerStyle="{DynamicResource FolderItem}" Margin="-12,0,-12,0">
                <ListBox.ItemTemplate>
                  <DataTemplate>
                    <Grid>
                      <TextBlock x:Name="hdr" Text="{Binding Title}" FontSize="12" FontWeight="SemiBold" Foreground="#8C8C8C" Margin="0,8,0,0" Visibility="Collapsed"/>
                      <StackPanel x:Name="row">
                        <TextBlock x:Name="ttl" Text="{Binding Title}" FontSize="14" FontWeight="Medium" Foreground="#EBEBEB" TextTrimming="CharacterEllipsis"/>
                        <TextBlock Text="{Binding Path}" FontSize="12" Foreground="#8C8C8C" TextTrimming="CharacterEllipsis" Margin="0,2,0,0"/>
                      </StackPanel>
                    </Grid>
                    <DataTemplate.Triggers>
                      <DataTrigger Binding="{Binding IsHeader}" Value="True">
                        <Setter TargetName="hdr" Property="Visibility" Value="Visible"/>
                        <Setter TargetName="row" Property="Visibility" Value="Collapsed"/>
                      </DataTrigger>
                      <DataTrigger Binding="{Binding Missing}" Value="True">
                        <Setter TargetName="ttl" Property="Foreground" Value="#F96960"/>
                      </DataTrigger>
                    </DataTemplate.Triggers>
                  </DataTemplate>
                </ListBox.ItemTemplate>
              </ListBox>
              <TextBlock x:Name="TxtEmpty" FontSize="14" Foreground="#8C8C8C" TextWrapping="Wrap" TextAlignment="Center" LineHeight="21"
                         HorizontalAlignment="Center" VerticalAlignment="Center" MaxWidth="360" Visibility="Collapsed"
                         Text="저장된 워크가 없습니다.&#10;작업 폴더들을 열어 둔 상태에서 '지금 열린 폴더들 저장'을 누릅니다."/>
            </Grid>
          </DockPanel>
        </Border>
      </Grid>

      <Grid Grid.Row="2" Margin="0,20,0,0">
        <CheckBox x:Name="ChkClose" Content="소환할 때 지금 열린 폴더 창은 닫습니다" Style="{DynamicResource Check}" HorizontalAlignment="Left"/>
        <TextBlock x:Name="TxtStatus" FontSize="13" Foreground="#8C8C8C" HorizontalAlignment="Right" VerticalAlignment="Center"/>
      </Grid>
    </Grid>
  </Grid>
</Window>
'@

$win = New-WsWindow $script:MainXaml
$script:MainWindow = $win
$ui = @{}
foreach ($n in 'Root', 'LstWorks', 'LstFolders', 'TxtName', 'TxtMeta', 'TxtEmpty', 'TxtStatus', 'ChkClose',
               'BtnNew', 'BtnSummon', 'BtnUpdate', 'BtnAdd', 'BtnRemove', 'BtnLink', 'BtnRename', 'BtnDelete') { $ui[$n] = $win.FindName($n) }

# 제목 표시줄도 바탕색(#18181A)에 맞춘다
$win.Add_SourceInitialized({
    $h = (New-Object Windows.Interop.WindowInteropHelper($win)).Handle
    $on = 1; [void][WsWin]::DwmSetWindowAttribute($h, 20, [ref]$on, 4)
    $caption = 0x001A1818; [void][WsWin]::DwmSetWindowAttribute($h, 35, [ref]$caption, 4)
})

function Get-WorkMeta($w) {
    $folders = @($w.folders).Count
    $windows = @((Get-WorkGroups $w).Keys).Count
    return "폴더 ${folders}개 · 창 ${windows}개"
}

function Get-SelectedWork {
    $row = $ui.LstWorks.SelectedItem
    if (-not $row) { return $null }
    return Get-Work $row.Name
}

function Update-FolderList {
    $rows = New-Object System.Collections.ArrayList
    $w = Get-SelectedWork
    $has = [bool]$w
    foreach ($b in 'BtnSummon', 'BtnUpdate', 'BtnAdd', 'BtnRemove', 'BtnLink', 'BtnRename', 'BtnDelete') { $ui[$b].IsEnabled = $has }
    $ui.TxtEmpty.Visibility = if ($script:Works.Count -eq 0) { 'Visible' } else { 'Collapsed' }
    if (-not $w) {
        $ui.TxtName.Text = '폴더'; $ui.TxtMeta.Text = '워크를 고르면 담긴 폴더가 보입니다.'
        $ui.LstFolders.ItemsSource = $rows
        return
    }
    $groups = Get-WorkGroups $w
    $k = 0
    foreach ($key in @($groups.Keys)) {
        $k++
        $members = $groups[$key]
        $head = if ($members.Count -gt 1) { "창 $k · 탭 $($members.Count)개" } else { "창 $k" }
        [void]$rows.Add((New-Object WsFolderRow -Property @{ IsHeader = $true; Title = $head; Index = -1 }))
        foreach ($m in $members) {
            $gone = -not (Test-FolderExists $m.f)
            $path = if ($m.f.path.StartsWith('::')) { '가상 폴더' } else { [string]$m.f.path }
            if ($gone) { $path = "찾을 수 없음 · $path" }
            [void]$rows.Add((New-Object WsFolderRow -Property @{ Title = [string]$m.f.title; Path = $path; Missing = $gone; Index = $m.index }))
        }
    }
    $ui.TxtName.Text = $w.name
    $ui.TxtMeta.Text = Get-WorkMeta $w
    $ui.LstFolders.ItemsSource = $rows
}

function Update-WorkList([string]$select) {
    $rows = New-Object System.Collections.ArrayList
    $pick = $null
    foreach ($w in $script:Works) {
        $row = New-Object WsWorkRow -Property @{ Name = $w.name; Meta = (Get-WorkMeta $w) }
        [void]$rows.Add($row)
        if ($w.name -eq $select) { $pick = $row }
    }
    $ui.LstWorks.ItemsSource = $rows
    if ($pick) { $ui.LstWorks.SelectedItem = $pick }
    elseif ($rows.Count -gt 0) { $ui.LstWorks.SelectedIndex = 0 }
    Update-FolderList
}

function Start-SelectedSummon {
    $w = Get-SelectedWork
    if (-not $w) { return }
    $win.Cursor = [Windows.Input.Cursors]::Wait
    try { $missing = Invoke-SummonClean $w ([bool]$ui.ChkClose.IsChecked) } finally { $win.Cursor = $null }
    $opened = @($w.folders).Count - @($missing).Count
    $ui.TxtStatus.Text = "'$($w.name)' 소환 완료 · 폴더 ${opened}개"
    Show-Missing $missing
}

$ui.LstWorks.Add_SelectionChanged({ Update-FolderList })
$ui.LstWorks.Add_MouseDoubleClick({ Start-SelectedSummon })
$ui.BtnSummon.Add_Click({ Start-SelectedSummon })

$ui.BtnNew.Add_Click({
    $folders = @(Get-OpenFolders)
    if ($folders.Count -eq 0) { [void](Show-WsDialog -Title '열려 있는 폴더 창이 없습니다' -Message '저장할 폴더들을 먼저 탐색기로 열어 둡니다.'); return }
    $name = Show-WsDialog -Ask -Title '새 워크 저장' -Message "지금 열린 폴더 $($folders.Count)개를 저장합니다. 워크 이름을 입력합니다." -OkText '저장'
    if (-not $name) { return }
    if (Get-Work $name) {
        if (-not (Show-WsDialog -Confirm -Title '같은 이름의 워크가 있습니다' -Message "'$name' 워크를 지금 열린 폴더들로 덮어씁니다." -OkText '덮어쓰기')) { return }
    }
    Set-Work $name $folders
    Update-WorkList $name
    $ui.TxtStatus.Text = "'$name' 저장 완료 · 폴더 $($folders.Count)개"
})

$ui.BtnUpdate.Add_Click({
    $w = Get-SelectedWork
    if (-not $w) { return }
    $folders = @(Get-OpenFolders)
    if ($folders.Count -eq 0) { [void](Show-WsDialog -Title '열려 있는 폴더 창이 없습니다' -Message '저장할 폴더들을 먼저 탐색기로 열어 둡니다.'); return }
    if (-not (Show-WsDialog -Confirm -Title '워크 갱신' -Message "'$($w.name)'의 폴더 목록을 지금 열린 폴더 $($folders.Count)개로 바꿉니다." -OkText '갱신')) { return }
    Set-Work $w.name $folders
    Update-WorkList $w.name
    $ui.TxtStatus.Text = "'$($w.name)' 갱신 완료 · 폴더 $($folders.Count)개"
})

$ui.BtnAdd.Add_Click({
    $w = Get-SelectedWork
    if (-not $w) { return }
    Add-Type -AssemblyName System.Windows.Forms
    $dlg = New-Object Windows.Forms.FolderBrowserDialog
    $dlg.Description = "'$($w.name)'에 넣을 폴더"
    if ($dlg.ShowDialog() -ne 'OK') { return }
    $title = Split-Path $dlg.SelectedPath -Leaf
    if (-not $title) { $title = $dlg.SelectedPath }
    $new = [pscustomobject][ordered]@{ path = $dlg.SelectedPath; title = $title; group = $null; left = $null; top = $null; width = $null; height = $null; max = $false }
    Set-Work $w.name (@($w.folders) + $new)
    Update-WorkList $w.name
})

$ui.BtnRemove.Add_Click({
    $w = Get-SelectedWork
    if (-not $w) { return }
    $drop = @($ui.LstFolders.SelectedItems | ForEach-Object { $_.Index })
    if ($drop.Count -eq 0) { $ui.TxtStatus.Text = '뺄 폴더를 목록에서 먼저 고릅니다.'; return }
    $keep = @()
    $all = @($w.folders)
    for ($i = 0; $i -lt $all.Count; $i++) { if ($drop -notcontains $i) { $keep += $all[$i] } }
    Set-Work $w.name $keep
    Update-WorkList $w.name
})

$ui.BtnRename.Add_Click({
    $w = Get-SelectedWork
    if (-not $w) { return }
    $name = Show-WsDialog -Ask -Title '이름 변경' -Message '새 워크 이름을 입력합니다.' -Default $w.name -OkText '변경'
    if (-not $name -or $name -eq $w.name) { return }
    if (Get-Work $name) { [void](Show-WsDialog -Title '같은 이름의 워크가 있습니다' -Message "'$name'은 이미 쓰고 있는 이름입니다."); return }
    $w.name = $name
    Export-Works
    Update-WorkList $name
})

$ui.BtnDelete.Add_Click({
    $w = Get-SelectedWork
    if (-not $w) { return }
    if (-not (Show-WsDialog -Confirm -Title '워크 삭제' -Message "'$($w.name)' 워크를 목록에서 지웁니다. 폴더 자체는 지워지지 않습니다." -OkText '삭제')) { return }
    $script:Works.Remove($w)
    Export-Works
    Update-WorkList ''
})

$ui.BtnLink.Add_Click({
    $w = Get-SelectedWork
    if (-not $w) { return }
    $p = New-WorkShortcut $w.name
    $ui.TxtStatus.Text = "바탕화면에 '$([IO.Path]::GetFileNameWithoutExtension($p))' 바로가기를 만들었습니다."
})

Update-WorkList ''

if ($SmokeTest) {
    $win.Add_ContentRendered({
        Save-Shot $ui.Root $SmokeTest
        [void](Show-WsDialog -Ask -Title '새 워크 저장' -Message '지금 열린 폴더 14개를 저장합니다. 워크 이름을 입력합니다.' -Default '내 워크' -OkText '저장' -ShotPath ($SmokeTest -replace '\.png$', '.dialog.png'))
        $win.Close()
    })
}

[void]$win.ShowDialog()
