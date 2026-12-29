@echo off
net session >nul 2>&1
if errorlevel 1 (
    powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)
set "SELF=%~f0"
powershell -NoProfile -ExecutionPolicy Bypass -Command "$t=[IO.File]::ReadAllText($env:SELF,[Text.Encoding]::GetEncoding(936)); iex ($t -split '#PS#\r?\n',2)[1]"
pause
exit /b
#PS#
$ts = "C:\Program Files\Tailscale\tailscale.exe"
if (-not (Test-Path $ts)) { Write-Host "找不到 $ts" -ForegroundColor Red; return }

function Get-Routes {
    $json = & $ts debug prefs | Out-String
    if ($LASTEXITCODE -ne 0) { throw "读取配置失败，请确认 Tailscale 已运行" }
    @(($json | ConvertFrom-Json).AdvertiseRoutes) |
        Where-Object { $_ -and $_ -ne '0.0.0.0/0' -and $_ -ne '::/0' }
}

function Set-Routes($list) {
    & $ts set "--advertise-routes=$(@($list) -join ',')"
    if ($LASTEXITCODE -eq 0) { Write-Host "设置成功。新增网段请到管理后台批准。" -ForegroundColor Green }
    else { Write-Host "设置失败，请检查上面的提示。" -ForegroundColor Red }
}

function Test-Contains($prefix, $ip) {
    $net, $len = $prefix -split '/'
    $a = [Net.IPAddress]::Parse($net).GetAddressBytes()
    $b = [Net.IPAddress]::Parse($ip).GetAddressBytes()
    for ($i = 0; $i -lt [int]$len; $i++) {
        $k = [int][math]::Floor($i / 8); $bit = 128 -shr ($i % 8)
        if (($a[$k] -band $bit) -ne ($b[$k] -band $bit)) { return $false }
    }
    return $true
}

# 从 VPN 网卡的路由中找内网网段
function Find-VpnRoutes($cur) {
    $skipName = 'Tailscale|VMware|VirtualBox|Hyper-V|vEthernet|WSL|sing|Loopback|Bluetooth'
    $phys = @(Get-NetAdapter -Physical -ErrorAction SilentlyContinue | ForEach-Object { $_.ifIndex })
    $skip = @($phys) + @(Get-NetAdapter -IncludeHidden -ErrorAction SilentlyContinue |
        Where-Object { "$($_.Name) $($_.InterfaceDescription)" -match $skipName } |
        ForEach-Object { $_.ifIndex })
    $ips = @(Get-NetIPAddress -AddressFamily IPv4)
    $own = @($ips | ForEach-Object { "$($_.IPAddress)/32" })
    $lan = @($ips | Where-Object { $phys -contains $_.InterfaceIndex -and $_.IPAddress -notlike '169.254.*' } |
        ForEach-Object { $_.IPAddress })

    Get-NetRoute -AddressFamily IPv4 | Where-Object {
        $p = $_.DestinationPrefix
        $skip -notcontains $_.InterfaceIndex -and
        $_.InterfaceAlias -notmatch $skipName -and
        $p -match '^(10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.)' -and
        $p -notmatch '\.255/32$' -and
        $own -notcontains $p -and
        $cur -notcontains $p -and
        -not ($lan | Where-Object { Test-Contains $p $_ })
    } | Sort-Object DestinationPrefix -Unique
}

while ($true) {
    try { $cur = @(Get-Routes) } catch { Write-Host $_ -ForegroundColor Red; return }

    Write-Host "`n===== 当前通告的网段 ====="
    if ($cur.Count) { for ($i = 0; $i -lt $cur.Count; $i++) { Write-Host "  $($i+1). $($cur[$i])" } }
    else { Write-Host "  （无）" }
    Write-Host "`n[S] 扫描VPN网段  [A] 手动添加  [C] 检查IP  [D] 删除  [Q] 退出"
    $op = (Read-Host "请选择").Trim()

    if ($op -eq 'q') { break }
    elseif ($op -eq 's') {
        $found = @(Find-VpnRoutes $cur)
        if (-not $found.Count) {
            Write-Host "没有发现新网段。请确认 VPN 已连接；全局模式的 VPN 需手动添加。" -ForegroundColor Yellow
            continue
        }
        for ($i = 0; $i -lt $found.Count; $i++) {
            Write-Host ("  {0}. {1,-20} [{2}]" -f ($i+1), $found[$i].DestinationPrefix, $found[$i].InterfaceAlias)
        }
        $text = (Read-Host "输入序号（逗号分隔），all 为全部，直接回车取消").Trim()
        if ($text -eq 'all') { $pick = @($found) }
        else {
            $pick = @($text -split '[,，\s]+' | Where-Object { $_ -match '^\d{1,4}$' -and [int]$_ -ge 1 -and [int]$_ -le $found.Count } |
                ForEach-Object { $found[[int]$_ - 1] })
        }
        if ($pick.Count) { Set-Routes @($cur + @($pick | ForEach-Object { $_.DestinationPrefix }) | Sort-Object -Unique) }
    }
    elseif ($op -eq 'c') {
        $text = (Read-Host "输入要检查的 IP（直接回车取消）").Trim()
        if (-not $text) { continue }
        $addr = $null
        if (-not [Net.IPAddress]::TryParse($text, [ref]$addr)) { Write-Host "IP 格式不对" -ForegroundColor Red; continue }
        $r = Find-NetRoute -RemoteIPAddress $text -ErrorAction SilentlyContinue |
            Where-Object { $_.DestinationPrefix } | Select-Object -First 1
        if (-not $r) { Write-Host "没有到该 IP 的路由" -ForegroundColor Red; continue }
        Write-Host "  网卡: $($r.InterfaceAlias)`n  匹配网段: $($r.DestinationPrefix)`n  下一跳: $($r.NextHop)"
        $len = [int]($r.DestinationPrefix -split '/')[1]
        if ($r.InterfaceAlias -match 'sing|clash|meta|wintun') {
            Write-Host "  被代理的 TUN 接管了。请在代理里排除该网段，或先退出代理再检查。" -ForegroundColor Yellow
        }
        elseif ($len -le 1) {
            Write-Host "  只匹配到默认路由，没有专门的路由。请检查 VPN 或虚拟机网络。" -ForegroundColor Yellow
        }
        elseif ($cur -contains $r.DestinationPrefix) {
            Write-Host "  该网段已在通告列表中。" -ForegroundColor Green
        }
        else {
            $yes = Read-Host "  添加 $($r.DestinationPrefix) 到通告列表？(y/N)"
            if ($yes -eq 'y') { Set-Routes @($cur + $r.DestinationPrefix | Sort-Object -Unique) }
        }
    }
    elseif ($op -eq 'a') {
        $text = Read-Host "输入网段或 IP，多个用逗号分隔（直接回车取消）"
        $add = @($text -split '[,，\s]+' | Where-Object { $_ } |
            ForEach-Object { if ($_ -match '/') { $_ } else { "$_/32" } })
        if ($add.Count) { Set-Routes @($cur + $add | Sort-Object -Unique) }
    }
    elseif ($op -eq 'd') {
        $n = 0
        $text = Read-Host "输入要删除的序号（直接回车取消）"
        if ([int]::TryParse($text, [ref]$n) -and $n -ge 1 -and $n -le $cur.Count) {
            Set-Routes @($cur | Where-Object { $_ -ne $cur[$n-1] })
        } elseif ($text) { Write-Host "序号无效" -ForegroundColor Red }
    }
}
