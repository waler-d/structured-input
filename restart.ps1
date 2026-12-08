# 结构化输入：重启（顺便把旧版 MindInput 的快捷方式迁移成新名字）
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$script = Join-Path $here 'structured_input.py'

# 1. 关掉正在运行的旧版 / 新版
Get-CimInstance Win32_Process -Filter "Name like 'python%'" -ErrorAction SilentlyContinue |
    Where-Object { $_.CommandLine -like '*mindinput.py*' -or $_.CommandLine -like '*structured_input.py*' } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
Start-Sleep -Milliseconds 600

# 2. 找 pythonw：优先沿用旧快捷方式里的
$ws = New-Object -ComObject WScript.Shell
$desk = [Environment]::GetFolderPath('Desktop')
$startup = [Environment]::GetFolderPath('Startup')
$pyw = $null
foreach ($old in @((Join-Path $desk 'MindInput.lnk'), (Join-Path $startup 'MindInput.lnk'), (Join-Path $desk '结构化输入.lnk'))) {
    if (Test-Path $old) { $t = $ws.CreateShortcut($old).TargetPath; if ($t -and (Test-Path $t)) { $pyw = $t; break } }
}
if (-not $pyw) { $c = Get-Command pythonw -ErrorAction SilentlyContinue; if ($c) { $pyw = $c.Source } }
if (-not $pyw) { $c = Get-Command python -ErrorAction SilentlyContinue; if ($c) { $pyw = $c.Source } }

function MakeLink($path) {
    $l = $ws.CreateShortcut($path)
    $l.TargetPath = $pyw
    $l.Arguments = "`"$script`""
    $l.WorkingDirectory = $here
    $l.Description = '结构化输入 Structured Input —— 思维导图式输入框'
    $ico = Join-Path $here 'icon.ico'
    $l.IconLocation = if (Test-Path $ico) { "$ico,0" } else { "$env:SystemRoot\System32\imageres.dll,76" }
    $l.Save()
}

# 3. 迁移快捷方式：MindInput.lnk → 结构化输入.lnk
if ($pyw) {
    $oldDesk = Join-Path $desk 'MindInput.lnk'
    $oldStart = Join-Path $startup 'MindInput.lnk'
    MakeLink (Join-Path $desk '结构化输入.lnk')
    if (Test-Path $oldStart) { MakeLink (Join-Path $startup '结构化输入.lnk'); Remove-Item $oldStart -ErrorAction SilentlyContinue }
    if (Test-Path $oldDesk) { Remove-Item $oldDesk -ErrorAction SilentlyContinue }
}

# 4. 启动
$lnk = Join-Path $desk '结构化输入.lnk'
if (Test-Path $lnk) { Start-Process $lnk }
elseif ($pyw) { Start-Process $pyw -ArgumentList "`"$script`"" -WorkingDirectory $here }
else { Start-Process pythonw -ArgumentList "`"$script`"" -WorkingDirectory $here }
