# 结构化输入（Structured Input）一键安装脚本（由 一键安装.bat 调用）
$ErrorActionPreference = 'Continue'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
Set-Location $here
$script = Join-Path $here 'structured_input.py'
function Say($t, $c = 'White') { Write-Host $t -ForegroundColor $c }
function Fail($t) { Say "`n[失败] $t" Red; exit 1 }

Say "==============================" Cyan
Say "   结构化输入 一键安装" Cyan
Say "==============================`n" Cyan

# 1. 找 Python
Say "[1/5] 查找 Python ..."
$pyExe = $null; $ver = $null
foreach ($c in @(@('py', '-3'), @('python'), @('python3'))) {
    $exe = $c[0]; $pre = @($c | Select-Object -Skip 1)
    if (-not (Get-Command $exe -ErrorAction SilentlyContinue)) { continue }
    $out = @(& $exe @pre -c "import sys;print(sys.executable);print('%d.%d' % sys.version_info[:2])" 2>$null)
    if ($LASTEXITCODE -eq 0 -and $out.Count -ge 2) { $pyExe = $out[0].Trim(); $ver = [version]$out[1].Trim(); break }
}
if (-not $pyExe) { Fail "没找到可用的 Python。请从 https://www.python.org 安装（勾选 Add to PATH），再重新双击 一键安装.bat" }
Say "      找到 Python $ver ：$pyExe" Green
if ($ver -lt [version]'3.8' -or $ver -ge [version]'3.15') { Fail "Python $ver 不受支持，需要 3.8 ~ 3.14" }

# 2. 安装依赖
Say "`n[2/5] 安装 pywebview（先用清华镜像，失败再用官方源）..."
& $pyExe -m pip install --upgrade pywebview -i https://pypi.tuna.tsinghua.edu.cn/simple --timeout 30
if ($LASTEXITCODE -ne 0) {
    Say "      镜像失败，改用官方源 ..." Yellow
    & $pyExe -m pip install --upgrade pywebview
}
& $pyExe -c "import webview, clr; print('ok')" 2>$null | Out-Null
if ($LASTEXITCODE -ne 0) {
    & $pyExe -c "import webview, clr"
    Fail "pywebview 装好了但无法加载（上面是报错信息）。把这段报错发给 Claude。"
}
Say "      依赖安装完成" Green

# 3. 无窗口启动用的 pythonw
$pyw = Join-Path (Split-Path $pyExe) 'pythonw.exe'
if (-not (Test-Path $pyw)) { $pyw = $pyExe }

# 4. 快捷方式（顺便删掉旧版 MindInput 的）
Say "`n[3/5] 创建桌面快捷方式 ..."
$ws = New-Object -ComObject WScript.Shell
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
$desk = [Environment]::GetFolderPath('Desktop')
$startDir = [Environment]::GetFolderPath('Startup')
MakeLink (Join-Path $desk '结构化输入.lnk')
$oldDesk = Join-Path $desk 'MindInput.lnk'
if (Test-Path $oldDesk) { Remove-Item $oldDesk -ErrorAction SilentlyContinue }
Say "      桌面已有「结构化输入」图标" Green

Say "`n[4/5] 开机自动启动？"
$ans = Read-Host "      输入 Y 开启，直接回车跳过"
$startup = Join-Path $startDir '结构化输入.lnk'
$oldStart = Join-Path $startDir 'MindInput.lnk'
if (Test-Path $oldStart) { Remove-Item $oldStart -ErrorAction SilentlyContinue }
if ($ans -match '^[Yy]') { MakeLink $startup; Say "      已设置开机自启" Green }
elseif (Test-Path $startup) { Remove-Item $startup; Say "      已取消开机自启" Yellow }
else { Say "      跳过" }

# 5. 启动
Say "`n[5/5] 启动 结构化输入 ..."
Get-CimInstance Win32_Process -Filter "Name like 'python%'" -ErrorAction SilentlyContinue |
    Where-Object { $_.CommandLine -like '*mindinput.py*' -or $_.CommandLine -like '*structured_input.py*' } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
$log = Join-Path $here 'structured_input.log'
if (Test-Path $log) { Remove-Item $log -ErrorAction SilentlyContinue }
Start-Process -FilePath $pyw -ArgumentList "`"$script`"" -WorkingDirectory $here
Start-Sleep -Seconds 5
$txt = if (Test-Path $log) { Get-Content $log -Raw -Encoding UTF8 } else { '' }
if ($txt -match 'Traceback|Error|失败') {
    Say "`n启动时有报错（日志如下），把它发给 Claude：" Red
    Say $txt Yellow
} elseif ($txt -match '已启动') {
    Say "      运行中 ✓" Green
} else {
    Say "      已在后台启动（如果按热键没反应，双击 start.bat 看日志）" Yellow
}

Say "`n==============================" Cyan
Say " 安装完成！用法：" Cyan
Say "   到 Codex / Claude / Antigravity 里按  Ctrl+Alt+M  唤出"
Say "   截图后在导图里 Ctrl+V 贴图；按住空白处拖动可框选多个主题"
Say "   Ctrl+Enter 发送   Esc 收起   Ctrl+Alt+Shift+Q 退出"
Say "   以后从桌面的「结构化输入」图标启动"
Say "==============================" Cyan
