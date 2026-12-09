# 结构化输入：打包发布（由 打包发布.bat 调用）
# 产出（都在「发布」文件夹里）：
#   structured-input\              干净的源码目录（不含你的设置、草稿、截图、记录），可以直接传到 GitHub
#   结构化输入-Windows-v版本.zip     exe 版，对方解压后双击 StructuredInput.exe 就能用
#   结构化输入-源码-v版本.zip        源码版，对方需要装 Python，再双击 一键安装.bat
$ErrorActionPreference = 'Continue'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
Set-Location $here
function Say($t, $c = 'White') { Write-Host $t -ForegroundColor $c }
function Fail($t) { Say "`n[失败] $t" Red; exit 1 }

$ver = '0'
$m = Select-String -Path (Join-Path $here 'structured_input.py') -Pattern '^VERSION = "([^"]+)"' | Select-Object -First 1
if ($m) { $ver = $m.Matches[0].Groups[1].Value }

Say "==============================" Cyan
Say "   结构化输入 打包发布  v$ver" Cyan
Say "==============================`n" Cyan

# 1. 找 Python
Say "[1/5] 查找 Python ..."
$pyExe = $null
foreach ($c in @(@('py', '-3'), @('python'), @('python3'))) {
    $exe = $c[0]; $pre = @($c | Select-Object -Skip 1)
    if (-not (Get-Command $exe -ErrorAction SilentlyContinue)) { continue }
    $out = @(& $exe @pre -c "import sys;print(sys.executable)" 2>$null)
    if ($LASTEXITCODE -eq 0 -and $out.Count -ge 1) { $pyExe = $out[0].Trim(); break }
}
if (-not $pyExe) { Fail "没找到 Python" }
Say "      $pyExe" Green

# 2. 打包工具
Say "`n[2/5] 安装 / 更新 PyInstaller 和 pywebview ..."
& $pyExe -m pip install --upgrade pyinstaller pywebview -i https://pypi.tuna.tsinghua.edu.cn/simple --timeout 30
if ($LASTEXITCODE -ne 0) { & $pyExe -m pip install --upgrade pyinstaller pywebview }
& $pyExe -c "import PyInstaller, webview, clr" 2>$null
if ($LASTEXITCODE -ne 0) { Fail "PyInstaller / pywebview 安装失败（看上面的报错）" }

# 3. 干净的源码目录（白名单复制，个人数据一律不带）
Say "`n[3/5] 整理干净的源码 ..."
$out = Join-Path $here '发布'
$src = Join-Path $out 'structured-input'
if (Test-Path $src) { Remove-Item $src -Recurse -Force }
New-Item -ItemType Directory -Force -Path $src | Out-Null
$files = @('structured_input.py', 'ui.html', 'icon.ico', 'install.ps1', 'restart.ps1', 'build_exe.ps1',
           'start.bat', '一键安装.bat', '重启.bat', '打包发布.bat', 'README.md', 'LICENSE', 'requirements.txt', '.gitignore')
foreach ($f in $files) {
    $p = Join-Path $here $f
    if (Test-Path $p) { Copy-Item $p $src } else { Say "      （缺少 $f，跳过）" Yellow }
}
if (Test-Path (Join-Path $here 'skill')) { Copy-Item (Join-Path $here 'skill') $src -Recurse }
Say "      $src" Green

# 4. PyInstaller（工作目录放在 TEMP，避免中文路径的坑）
Say "`n[4/5] 打包 exe（第一次大约 1~3 分钟）..."
$work = Join-Path $env:TEMP 'si_build'
$dist = Join-Path $work 'dist'
if (Test-Path $work) { Remove-Item $work -Recurse -Force -ErrorAction SilentlyContinue }
New-Item -ItemType Directory -Force -Path $work | Out-Null
& $pyExe -m PyInstaller --noconfirm --clean --windowed `
    --name StructuredInput `
    --icon (Join-Path $src 'icon.ico') `
    --add-data "$(Join-Path $src 'ui.html');." `
    --hidden-import clr `
    --collect-all webview --collect-all clr_loader --collect-all pythonnet `
    --distpath $dist --workpath (Join-Path $work 'build') --specpath $work `
    (Join-Path $src 'structured_input.py')
$exePath = Join-Path $dist 'StructuredInput\StructuredInput.exe'
if (-not (Test-Path $exePath)) { Fail "exe 没有生成（看上面的报错，把最后几十行发给 Claude）" }
Copy-Item (Join-Path $src 'README.md') (Join-Path $dist 'StructuredInput\使用说明.md')
Say "      $exePath" Green

# 5. 压缩
Say "`n[5/5] 压缩 ..."
$zipExe = Join-Path $out "结构化输入-Windows-v$ver.zip"
$zipSrc = Join-Path $out "结构化输入-源码-v$ver.zip"
foreach ($z in @($zipExe, $zipSrc)) { if (Test-Path $z) { Remove-Item $z -Force } }
# 用 Python 压缩：PowerShell 自带的压缩（Compress-Archive / .NET ZipFile）在 Windows PowerShell 5.1 下
# 生成的 zip 路径是反斜杠，Mac / 7-Zip / GitHub 解压会乱
$zipPy = @'
import os, sys, zipfile
def mk(zp, root, prefix):
    with zipfile.ZipFile(zp, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as z:
        for d, _, fs in os.walk(root):
            for f in fs:
                p = os.path.join(d, f)
                z.write(p, os.path.normpath(os.path.join(prefix, os.path.relpath(p, root))).replace(os.sep, "/"))
mk(sys.argv[1], sys.argv[2], "StructuredInput")
mk(sys.argv[3], sys.argv[4], "")
'@
$zipPyFile = Join-Path $work 'zip_release.py'
[System.IO.File]::WriteAllText($zipPyFile, $zipPy, (New-Object System.Text.UTF8Encoding $false))
& $pyExe $zipPyFile $zipExe (Join-Path $dist 'StructuredInput') $zipSrc $src
if (-not (Test-Path $zipExe)) { Fail "压缩失败" }
$exeDir = Join-Path $out 'StructuredInput'
if (Test-Path $exeDir) { Remove-Item $exeDir -Recurse -Force -ErrorAction SilentlyContinue }
Copy-Item (Join-Path $dist 'StructuredInput') $out -Recurse

Say "`n==============================" Cyan
Say " 打包完成！在「发布」文件夹里：" Cyan
Say "   结构化输入-Windows-v$ver.zip   ← 发给朋友，解压后双击 StructuredInput.exe"
Say "   结构化输入-源码-v$ver.zip      ← 给想看/改代码的人"
Say "   structured-input\             ← 传到 GitHub 的源码"
Say "   StructuredInput\              ← exe 解压后的样子，可以在这里试运行"
Say ""
Say " 试运行前，先在正在用的浮窗里 ⋯ → 退出（否则会提示“已经在运行”）。" Yellow
Say " 注意：试运行会在 StructuredInput\ 里生成设置和草稿，要发给别人请发 zip，不要发这个文件夹。" Yellow
Say "==============================" Cyan
Start-Process explorer.exe $out
