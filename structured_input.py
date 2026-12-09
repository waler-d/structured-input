# -*- coding: utf-8 -*-
"""
结构化输入（Structured Input）v3 —— 给 Codex / Claude / Antigravity 用的「思维导图式」悬浮输入框

用法：在目标 AI 应用里按 Ctrl+Alt+M 唤出，浮窗盖在原输入框位置上；
像 WPS 思维导图一样整理（Enter 同级、Tab 子主题、Ctrl+V 贴截图、拖空白处框选），
Ctrl+Enter 自动转换成 AI 好理解的层级文本，截图作为附件、文字粘贴进原输入框并发送。

依赖：pip install pywebview      （Windows 10/11，自带 WebView2）
"""
import base64
import ctypes
import ctypes.wintypes as wt
import datetime
import json
import os
import re
import sys
import threading
import time
import traceback

import webview

VERSION = "3.1"
FROZEN = bool(getattr(sys, "frozen", False))           # 打包成 exe 运行时为 True
SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
APP_DIR = os.path.dirname(os.path.abspath(sys.executable)) if FROZEN else SCRIPT_DIR
RES_DIR = getattr(sys, "_MEIPASS", SCRIPT_DIR)          # ui.html 所在位置（exe 里在 _internal）


def _writable(d):
    try:
        p = os.path.join(d, ".write_test")
        with open(p, "w") as f:
            f.write("1")
        os.remove(p)
        return True
    except Exception:
        return False


# 用户数据（设置、草稿、截图、记录）放在程序旁边；放进了不可写的目录（如 Program Files）就改放 %APPDATA%
BASE = APP_DIR if _writable(APP_DIR) else os.path.join(os.environ.get("APPDATA") or APP_DIR, "StructuredInput")
os.makedirs(BASE, exist_ok=True)
CONFIG_PATH = os.path.join(BASE, "config.json")
DRAFT_PATH = os.path.join(BASE, "draft.json")
HISTORY_DIR = os.path.join(BASE, "history")
IMAGES_DIR = os.path.join(BASE, "images")
SAVED_DIR = os.path.join(BASE, "保存的导图")
UI_PATH = os.path.join(RES_DIR, "ui.html")
APP_NAME = "结构化输入"
TITLE = "StructuredInput-浮窗-7f3a"
RESTART_HINT = ("在浮窗右上角 ⋯ 里点「退出」，再重新打开 StructuredInput.exe" if FROZEN
                else "双击文件夹里的「重启.bat」")

DEFAULT_CONFIG = {
    "hotkey_toggle": "ctrl+alt+m",
    "hotkey_calibrate": "ctrl+alt+k",
    "hotkey_quit": "ctrl+alt+shift+q",
    "auto_send": True,          # 粘贴后自动按回车发送
    "stay_after_send": True,    # 发送后浮窗清空并继续停在输入框位置
    "auto_attach": False,       # 切到三个 AI 应用时自动出现（不用按热键）
    "restore_clipboard": True,  # 发送后恢复原来的剪贴板内容
    "image_mode": "paste",      # 截图怎么交给 AI：paste＝作为附件贴进输入框；path＝只在文字末尾写图片文件路径（适合能读本地文件的 Codex）
    "image_paste_delay": 0.8,   # 每贴一张图后等待的秒数（等 AI 应用接收附件）
    "image_send_wait": 1.5,     # 有截图时，按回车发送前额外等待的秒数（等附件上传完）
    "image_keep_days": 30,      # images 文件夹里不再使用的截图保留天数
    "image_max_side": 1280,     # 发送前把截图长边缩到这么多像素以内（省图片 token；0＝不缩放）
    "text_format": "compact",  # 发送格式：compact＝嵌套列表、最省 token（默认）；numbered＝1 / 1.1 / 1.1.1 全路径编号；markdown＝旧的 # / ## / - 格式
    "use_skill": False,         # 简洁格式：首行「【结构化输入】中心主题」+ 缩进列表，格式说明由 AI 端的 structured-input skill 提供
    "skill_marker": "【结构化输入】",   # 触发 skill 的标识（改了的话 skill 里也要改）
    "preamble": "",             # 文字最前面加的说明（默认不加：AI 本来就看得懂 Markdown 层级，省 token）
    "tags": ["目标", "背景", "现状", "约束", "问题", "验收"],
    "compact_max_height": 440,
    "apps": {
        # x_ratio：输入框中心在窗口宽度上的位置(0~1)；from_bottom：输入框中心离窗口底边的距离(逻辑像素)
        "claude":      {"name": "Claude",      "x_ratio": 0.56, "from_bottom": 80, "width_ratio": 0.62, "max_width": 760, "calibrated": False},
        "codex":       {"name": "Codex",       "x_ratio": 0.56, "from_bottom": 80, "width_ratio": 0.62, "max_width": 760, "calibrated": False},
        "antigravity": {"name": "Antigravity", "x_ratio": 0.85, "from_bottom": 75, "width_ratio": 0.28, "max_width": 560, "calibrated": False},
        "_default":    {"name": "当前窗口",     "x_ratio": 0.50, "from_bottom": 80, "width_ratio": 0.60, "max_width": 760, "calibrated": False},
    },
}

# ---------------------------------------------------------------- Win32
user32 = ctypes.WinDLL("user32", use_last_error=True)
kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)
try:
    dwmapi = ctypes.WinDLL("dwmapi")
except OSError:
    dwmapi = None

HWND, UINT, BOOL, DWORD, LONG = wt.HWND, wt.UINT, wt.BOOL, wt.DWORD, wt.LONG
ULONG_PTR = ctypes.c_size_t


class POINT(ctypes.Structure):
    _fields_ = [("x", LONG), ("y", LONG)]


class RECT(ctypes.Structure):
    _fields_ = [("left", LONG), ("top", LONG), ("right", LONG), ("bottom", LONG)]


class MOUSEINPUT(ctypes.Structure):
    _fields_ = [("dx", LONG), ("dy", LONG), ("mouseData", DWORD), ("dwFlags", DWORD),
                ("time", DWORD), ("dwExtraInfo", ULONG_PTR)]


class KEYBDINPUT(ctypes.Structure):
    _fields_ = [("wVk", wt.WORD), ("wScan", wt.WORD), ("dwFlags", DWORD),
                ("time", DWORD), ("dwExtraInfo", ULONG_PTR)]


class HARDWAREINPUT(ctypes.Structure):
    _fields_ = [("uMsg", DWORD), ("wParamL", wt.WORD), ("wParamH", wt.WORD)]


class _INPUTUNION(ctypes.Union):
    _fields_ = [("mi", MOUSEINPUT), ("ki", KEYBDINPUT), ("hi", HARDWAREINPUT)]


class INPUT(ctypes.Structure):
    _fields_ = [("type", DWORD), ("u", _INPUTUNION)]


def _sig(fn, res, *args):
    fn.restype = res
    fn.argtypes = list(args)
    return fn


_sig(user32.GetForegroundWindow, HWND)
_sig(user32.SetForegroundWindow, BOOL, HWND)
_sig(user32.BringWindowToTop, BOOL, HWND)
_sig(user32.GetWindowRect, BOOL, HWND, ctypes.POINTER(RECT))
_sig(user32.GetWindowThreadProcessId, DWORD, HWND, ctypes.POINTER(DWORD))
_sig(user32.IsWindow, BOOL, HWND)
_sig(user32.IsWindowVisible, BOOL, HWND)
_sig(user32.IsIconic, BOOL, HWND)
_sig(user32.ShowWindow, BOOL, HWND, ctypes.c_int)
_sig(user32.SetWindowPos, BOOL, HWND, HWND, ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.c_int, UINT)
_sig(user32.GetAncestor, HWND, HWND, UINT)
_sig(user32.WindowFromPoint, HWND, POINT)
_sig(user32.GetCursorPos, BOOL, ctypes.POINTER(POINT))
_sig(user32.SetCursorPos, BOOL, ctypes.c_int, ctypes.c_int)
_sig(user32.SendInput, UINT, UINT, ctypes.POINTER(INPUT), ctypes.c_int)
_sig(user32.GetAsyncKeyState, ctypes.c_short, ctypes.c_int)
_sig(user32.RegisterHotKey, BOOL, HWND, ctypes.c_int, UINT, UINT)
_sig(user32.UnregisterHotKey, BOOL, HWND, ctypes.c_int)
_sig(user32.GetMessageW, BOOL, ctypes.POINTER(wt.MSG), HWND, UINT, UINT)
_sig(user32.FindWindowW, HWND, wt.LPCWSTR, wt.LPCWSTR)
_sig(user32.GetWindowLongW, LONG, HWND, ctypes.c_int)
_sig(user32.SetWindowLongW, LONG, HWND, ctypes.c_int, LONG)
_sig(user32.AttachThreadInput, BOOL, DWORD, DWORD, BOOL)
_sig(user32.MessageBoxW, ctypes.c_int, HWND, wt.LPCWSTR, wt.LPCWSTR, UINT)
_sig(user32.OpenClipboard, BOOL, HWND)
_sig(user32.CloseClipboard, BOOL)
_sig(user32.EmptyClipboard, BOOL)
_sig(user32.GetClipboardData, ctypes.c_void_p, UINT)
_sig(user32.SetClipboardData, ctypes.c_void_p, UINT, ctypes.c_void_p)
_sig(user32.IsClipboardFormatAvailable, BOOL, UINT)
_sig(kernel32.GetCurrentThreadId, DWORD)
_sig(kernel32.OpenProcess, ctypes.c_void_p, DWORD, BOOL, DWORD)
_sig(kernel32.CloseHandle, BOOL, ctypes.c_void_p)
_sig(kernel32.QueryFullProcessImageNameW, BOOL, ctypes.c_void_p, DWORD, wt.LPWSTR, ctypes.POINTER(DWORD))
_sig(kernel32.GlobalAlloc, ctypes.c_void_p, UINT, ctypes.c_size_t)
_sig(kernel32.GlobalLock, ctypes.c_void_p, ctypes.c_void_p)
_sig(kernel32.GlobalUnlock, BOOL, ctypes.c_void_p)
_sig(kernel32.GlobalFree, ctypes.c_void_p, ctypes.c_void_p)
try:
    _sig(user32.GetDpiForWindow, UINT, HWND)
    HAS_DPI = True
except AttributeError:
    HAS_DPI = False

HWND_TOPMOST = HWND(-1)
SWP_NOSIZE, SWP_NOMOVE, SWP_NOACTIVATE, SWP_SHOWWINDOW, SWP_FRAMECHANGED = 0x1, 0x2, 0x10, 0x40, 0x20
SW_HIDE, SW_SHOWNOACTIVATE, SW_RESTORE = 0, 4, 9
GWL_EXSTYLE = -20
WS_EX_TOOLWINDOW, WS_EX_APPWINDOW = 0x80, 0x40000
INPUT_MOUSE, INPUT_KEYBOARD = 0, 1
KEYEVENTF_KEYUP = 0x2
MOUSEEVENTF_LEFTDOWN, MOUSEEVENTF_LEFTUP = 0x2, 0x4
VK_CONTROL, VK_SHIFT, VK_MENU, VK_RETURN, VK_LWIN, VK_RWIN = 0x11, 0x10, 0x12, 0x0D, 0x5B, 0x5C
WM_HOTKEY = 0x0312
MOD_ALT, MOD_CONTROL, MOD_SHIFT, MOD_WIN, MOD_NOREPEAT = 1, 2, 4, 8, 0x4000
CF_UNICODETEXT = 13
GA_ROOT = 2


LOG_PATH = os.path.join(BASE, "structured_input.log")


class _Tee:
    """同时写到控制台（如果有）和 structured_input.log"""

    def __init__(self, orig):
        self.orig = orig
        self.f = open(LOG_PATH, "a", encoding="utf-8", buffering=1)

    def write(self, s):
        try:
            self.f.write(s)
        except Exception:
            pass
        if self.orig:
            try:
                self.orig.write(s)
            except Exception:
                pass

    def flush(self):
        for x in (self.f, self.orig):
            try:
                x and x.flush()
            except Exception:
                pass


def log(*a):
    print(time.strftime("[%H:%M:%S]"), *a, flush=True)


def popup(text, title=APP_NAME, timeout_ms=0, icon=0x40):
    """弹个提示框；timeout_ms>0 时自动消失（不阻塞调用方）"""
    def _run():
        flags = icon | 0x40000 | 0x10000  # MB_TOPMOST | MB_SETFOREGROUND
        try:
            if timeout_ms:
                user32.MessageBoxTimeoutW(None, text, title, flags, 0, timeout_ms)
            else:
                user32.MessageBoxW(None, text, title, flags)
        except Exception:
            user32.MessageBoxW(None, text, title, flags)
    threading.Thread(target=_run, daemon=True).start()


def window_rect(hwnd):
    r = RECT()
    if not user32.GetWindowRect(hwnd, ctypes.byref(r)):
        return None
    return r.left, r.top, r.right, r.bottom


def window_pid(hwnd):
    pid = DWORD()
    user32.GetWindowThreadProcessId(hwnd, ctypes.byref(pid))
    return pid.value


def process_name(hwnd):
    h = kernel32.OpenProcess(0x1000, False, window_pid(hwnd))  # PROCESS_QUERY_LIMITED_INFORMATION
    if not h:
        return ""
    try:
        buf = ctypes.create_unicode_buffer(1024)
        size = DWORD(1024)
        if kernel32.QueryFullProcessImageNameW(h, 0, buf, ctypes.byref(size)):
            return os.path.basename(buf.value).lower()
        return ""
    finally:
        kernel32.CloseHandle(h)


def dpi_scale(hwnd):
    if HAS_DPI and hwnd:
        d = user32.GetDpiForWindow(hwnd)
        if d:
            return d / 96.0
    return 1.0


def key_input(vk, up=False):
    i = INPUT(type=INPUT_KEYBOARD)
    i.u.ki = KEYBDINPUT(vk, 0, KEYEVENTF_KEYUP if up else 0, 0, 0)
    return i


def send_inputs(*inputs):
    arr = (INPUT * len(inputs))(*inputs)
    user32.SendInput(len(inputs), arr, ctypes.sizeof(INPUT))


def press_combo(*vks):
    send_inputs(*[key_input(v) for v in vks], *[key_input(v, True) for v in reversed(vks)])


def click_at(x, y):
    old = POINT()
    user32.GetCursorPos(ctypes.byref(old))
    user32.SetCursorPos(int(x), int(y))
    time.sleep(0.03)
    a = INPUT(type=INPUT_MOUSE); a.u.mi = MOUSEINPUT(0, 0, 0, MOUSEEVENTF_LEFTDOWN, 0, 0)
    b = INPUT(type=INPUT_MOUSE); b.u.mi = MOUSEINPUT(0, 0, 0, MOUSEEVENTF_LEFTUP, 0, 0)
    send_inputs(a, b)
    time.sleep(0.05)
    user32.SetCursorPos(old.x, old.y)


def wait_modifiers_released(timeout=2.0):
    end = time.time() + timeout
    while time.time() < end:
        if not any(user32.GetAsyncKeyState(v) & 0x8000 for v in (VK_CONTROL, VK_SHIFT, VK_MENU, VK_LWIN, VK_RWIN)):
            return
        time.sleep(0.02)


def force_foreground(hwnd):
    if user32.IsIconic(hwnd):
        user32.ShowWindow(hwnd, SW_RESTORE)
    if user32.SetForegroundWindow(hwnd):
        return True
    fg = user32.GetForegroundWindow()
    t1 = user32.GetWindowThreadProcessId(fg, None) if fg else 0
    t2 = kernel32.GetCurrentThreadId()
    if t1 and t1 != t2:
        user32.AttachThreadInput(t2, t1, True)
    user32.BringWindowToTop(hwnd)
    ok = user32.SetForegroundWindow(hwnd)
    if t1 and t1 != t2:
        user32.AttachThreadInput(t2, t1, False)
    return bool(ok)


# ---------------------------------------------------------------- 剪贴板
def _open_clipboard():
    for _ in range(20):
        if user32.OpenClipboard(None):
            return True
        time.sleep(0.03)
    return False


def get_clipboard_text():
    if not user32.IsClipboardFormatAvailable(CF_UNICODETEXT) or not _open_clipboard():
        return None
    try:
        h = user32.GetClipboardData(CF_UNICODETEXT)
        if not h:
            return None
        p = kernel32.GlobalLock(h)
        try:
            return ctypes.wstring_at(p) if p else None
        finally:
            kernel32.GlobalUnlock(h)
    finally:
        user32.CloseClipboard()


def set_clipboard_text(text):
    data = ctypes.create_unicode_buffer(text)
    size = ctypes.sizeof(data)
    if not _open_clipboard():
        raise RuntimeError("剪贴板被其它程序占用")
    try:
        user32.EmptyClipboard()
        h = kernel32.GlobalAlloc(0x0002, size)  # GMEM_MOVEABLE
        p = kernel32.GlobalLock(h)
        ctypes.memmove(p, data, size)
        kernel32.GlobalUnlock(h)
        if not user32.SetClipboardData(CF_UNICODETEXT, h):
            kernel32.GlobalFree(h)
            raise RuntimeError("写入剪贴板失败")
    finally:
        user32.CloseClipboard()


# ---------------------------------------------------------------- 图片：存取 + 系统剪贴板（用 .NET WinForms，pywebview 已自带）
_IMG_ID = re.compile(r"^[A-Za-z0-9_-]{4,64}$")
_net_ok = None


def image_path(img_id):
    if not isinstance(img_id, str) or not _IMG_ID.match(img_id):
        return None
    return os.path.join(IMAGES_DIR, img_id + ".png")


_ASM_TOKEN = {
    "WindowsBase": "31bf3856ad364e35", "UIAutomationTypes": "31bf3856ad364e35",
    "UIAutomationClient": "31bf3856ad364e35", "System.Drawing": "b03f5f7f11d50a3a",
    "System.Windows.Forms": "b77a5c561934e089",
}


def add_ref(name):
    """加载 .NET 程序集。.NET Framework 下 WPF/UIA 程序集只用短名字常常找不到，
    依次尝试：短名字 → 完整强名称 → GAC / 框架目录里的 dll 路径"""
    import clr
    errors = []
    tries = [name]
    tok = _ASM_TOKEN.get(name)
    if tok:
        tries.append("%s, Version=4.0.0.0, Culture=neutral, PublicKeyToken=%s" % (name, tok))
    for t in tries:
        try:
            clr.AddReference(t)
            return
        except Exception as e:
            errors.append(str(e).splitlines()[0])
    win = os.environ.get("WINDIR", r"C:\Windows")
    paths = []
    if tok:
        for gac in ("GAC_MSIL", "GAC_64", "GAC_32"):
            paths.append(os.path.join(win, "Microsoft.NET", "assembly", gac, name, "v4.0_4.0.0.0__" + tok, name + ".dll"))
    for fw in ("Framework64", "Framework"):
        base = os.path.join(win, "Microsoft.NET", fw, "v4.0.30319")
        paths += [os.path.join(base, "WPF", name + ".dll"), os.path.join(base, name + ".dll")]
    for p in paths:
        if os.path.exists(p):
            try:
                clr.AddReference(p)              # pythonnet 支持直接给 dll 完整路径
                log("已从文件加载 %s：%s" % (name, p))
                return
            except Exception as e:
                errors.append(str(e).splitlines()[0])
            try:
                from System.Reflection import Assembly
                Assembly.LoadFrom(p)             # 载入后 pythonnet 会自动识别其中的命名空间
                log("已从文件加载 %s：%s" % (name, p))
                return
            except Exception as e:
                errors.append(str(e).splitlines()[0])
    raise RuntimeError("无法加载 %s：%s" % (name, " | ".join(errors)))


def _net():
    global _net_ok
    if _net_ok is None:
        try:
            add_ref("System.Windows.Forms")
            add_ref("System.Drawing")
            _net_ok = True
        except Exception as e:
            log("⚠ .NET 剪贴板不可用：", e)
            _net_ok = False
    return _net_ok


def run_sta(fn, timeout=8):
    """剪贴板的 OLE 操作必须在 STA 线程里做：临时开一个 .NET STA 线程执行 fn"""
    from System.Threading import Thread, ThreadStart, ApartmentState
    box = {}

    def wrap():
        try:
            box["r"] = fn()
        except Exception as e:  # noqa
            box["e"] = e
    t = Thread(ThreadStart(wrap))
    t.SetApartmentState(ApartmentState.STA)
    t.Start()
    end = time.time() + timeout
    while t.IsAlive:                     # 用 sleep 轮询（会释放 GIL），不用阻塞的 Join，避免和回调抢锁
        if time.time() > end:
            raise RuntimeError("剪贴板操作超时")
        time.sleep(0.01)
    if "e" in box:
        raise box["e"]
    return box.get("r")


def set_clipboard_image(path, max_side=0):
    """把 PNG 文件放进剪贴板（同时提供 PNG 和位图两种格式，Electron 应用优先读 PNG）。
    max_side>0 时先把长边缩到 max_side 像素以内，减少 AI 的图片 token"""
    if not _net():
        raise RuntimeError(".NET 不可用，无法把图片放进剪贴板")

    def f():
        from System.IO import File, MemoryStream
        from System.Drawing import Bitmap, Image, Graphics
        from System.Drawing.Drawing2D import InterpolationMode
        from System.Drawing.Imaging import ImageFormat
        from System.Windows.Forms import Clipboard, DataFormats, DataObject
        data = File.ReadAllBytes(path)
        src = Image.FromStream(MemoryStream(data))
        w, h = src.Width, src.Height
        if max_side and max(w, h) > max_side:
            k = float(max_side) / max(w, h)
            nw, nh = max(1, int(round(w * k))), max(1, int(round(h * k)))
            bmp = Bitmap(nw, nh)
            g = Graphics.FromImage(bmp)
            g.InterpolationMode = InterpolationMode.HighQualityBicubic
            g.DrawImage(src, 0, 0, nw, nh)
            g.Dispose()
            ms = MemoryStream()
            bmp.Save(ms, ImageFormat.Png)
            data = ms.ToArray()
            log("截图 %dx%d → %dx%d" % (w, h, nw, nh))
        else:
            bmp = Bitmap(src)
        obj = DataObject()
        obj.SetData(DataFormats.Bitmap, True, bmp)
        obj.SetData("PNG", False, MemoryStream(data))
        Clipboard.SetDataObject(obj, True, 10, 100)
    run_sta(f)


def get_clipboard_image():
    """读剪贴板里的图片，返回 dataURL；没有图片返回 None"""
    if not _net():
        return None

    def f():
        from System import Convert
        from System.IO import File, MemoryStream, Path
        from System.Drawing.Imaging import ImageFormat
        from System.Windows.Forms import Clipboard
        if Clipboard.ContainsData("PNG"):
            o = Clipboard.GetData("PNG")
            try:
                arr = o.ToArray() if o is not None else None
            except Exception:
                arr = None
            if arr is not None and len(arr) > 8:
                return "image/png", Convert.ToBase64String(arr)
        if Clipboard.ContainsImage():
            img = Clipboard.GetImage()
            ms = MemoryStream()
            img.Save(ms, ImageFormat.Png)
            return "image/png", Convert.ToBase64String(ms.ToArray())
        if Clipboard.ContainsFileDropList():          # 在资源管理器里复制的图片文件
            mimes = {".png": "image/png", ".jpg": "image/jpeg", ".jpeg": "image/jpeg", ".gif": "image/gif",
                     ".bmp": "image/bmp", ".webp": "image/webp"}
            for p in Clipboard.GetFileDropList():
                ext = str(Path.GetExtension(p)).lower()
                if ext in mimes:
                    return mimes[ext], Convert.ToBase64String(File.ReadAllBytes(p))
        return None
    r = run_sta(f)
    return ("data:%s;base64,%s" % r) if r else None


def gc_images(keep_days):
    """删掉草稿里已经不用、且超过 keep_days 天的截图"""
    try:
        names = os.listdir(IMAGES_DIR)
    except FileNotFoundError:
        return
    try:
        ref = set()
        if os.path.exists(DRAFT_PATH):
            with open(DRAFT_PATH, "r", encoding="utf-8") as f:
                ref = set(re.findall(r'"i"\s*:\s*"([A-Za-z0-9_-]+)"', f.read()))
        cutoff, n = time.time() - float(keep_days) * 86400, 0
        for name in names:
            p = os.path.join(IMAGES_DIR, name)
            if name.rsplit(".", 1)[0] not in ref and os.path.getmtime(p) < cutoff:
                os.remove(p)
                n += 1
        if n:
            log("清理了 %d 张过期截图" % n)
    except Exception as e:
        log("清理截图失败：", e)


# ---------------------------------------------------------------- 快捷方式（桌面 / 开机自启）
LINK_NAME = "结构化输入.lnk"


def special_folder(csidl):
    buf = ctypes.create_unicode_buffer(260)
    ctypes.windll.shell32.SHGetFolderPathW(None, csidl, None, 0, buf)
    return buf.value


def link_path(kind):
    return os.path.join(special_folder(0x10 if kind == "desktop" else 0x07), LINK_NAME)   # 桌面 / 启动


def launch_target():
    """快捷方式要启动的程序和参数：exe 直接启动自己；源码用 pythonw 运行脚本"""
    if FROZEN:
        return sys.executable, "", sys.executable + ",0"
    exe = sys.executable
    w = os.path.join(os.path.dirname(exe), "pythonw.exe")
    ico = os.path.join(SCRIPT_DIR, "icon.ico")
    icon = ico + ",0" if os.path.exists(ico) else \
        os.path.join(os.environ.get("WINDIR", r"C:\Windows"), "System32", "imageres.dll") + ",76"
    return (w if os.path.exists(w) else exe), '"%s"' % os.path.join(SCRIPT_DIR, "structured_input.py"), icon


def make_link(path):
    import subprocess
    target, args, icon = launch_target()
    q = lambda s: "'" + str(s).replace("'", "''") + "'"     # PowerShell 单引号字符串转义
    ps = ("$s=(New-Object -ComObject WScript.Shell).CreateShortcut(%s);$s.TargetPath=%s;$s.Arguments=%s;"
          "$s.WorkingDirectory=%s;$s.IconLocation=%s;$s.Description=%s;$s.Save()"
          % (q(path), q(target), q(args), q(APP_DIR), q(icon), q("结构化输入 Structured Input")))
    subprocess.run(["powershell", "-NoProfile", "-NonInteractive", "-Command", ps],
                   creationflags=0x08000000, timeout=20, check=True)            # CREATE_NO_WINDOW


# ---------------------------------------------------------------- 配置
def deep_merge(base, over):
    out = dict(base)
    for k, v in (over or {}).items():
        out[k] = deep_merge(base[k], v) if isinstance(v, dict) and isinstance(base.get(k), dict) else v
    return out


OLD_PREAMBLE = "（以下内容由思维导图转换：# 为中心主题，## 为分支，缩进列表表示从属关系，【】内为主题类型）"


def load_config():
    user = {}
    if os.path.exists(CONFIG_PATH):
        try:
            with open(CONFIG_PATH, "r", encoding="utf-8") as f:
                user = json.load(f)
        except Exception as e:
            log("config.json 读取失败，使用默认配置：", e)
    if user.get("preamble") == OLD_PREAMBLE:      # 旧版默认的说明前言 → 换成新默认（不加）
        user["preamble"] = ""
    cfg = deep_merge(DEFAULT_CONFIG, user)
    save_config(cfg)
    return cfg


def save_config(cfg):
    with open(CONFIG_PATH, "w", encoding="utf-8") as f:
        json.dump(cfg, f, ensure_ascii=False, indent=2)


def parse_hotkey(s):
    mods, vk = 0, 0
    names = {"space": 0x20, "`": 0xC0, "tab": 0x09, "enter": 0x0D, ";": 0xBA, "/": 0xBF, "\\": 0xDC}
    for part in s.lower().replace(" ", "").split("+"):
        if part in ("ctrl", "control"):
            mods |= MOD_CONTROL
        elif part == "alt":
            mods |= MOD_ALT
        elif part == "shift":
            mods |= MOD_SHIFT
        elif part == "win":
            mods |= MOD_WIN
        elif part in names:
            vk = names[part]
        elif len(part) == 1 and part.isalnum():
            vk = ord(part.upper())
        elif part.startswith("f") and part[1:].isdigit():
            vk = 0x6F + int(part[1:])
    return mods, vk


# ---------------------------------------------------------------- UI Automation：找到并实时跟踪 AI 应用的输入框
class Uia:
    """用 .NET 自带的 UI Automation（pywebview 已依赖 pythonnet，无需另装）读取输入框的真实位置"""

    def __init__(self):
        self.ok = False
        try:
            for name in ("WindowsBase", "UIAutomationTypes", "UIAutomationClient"):
                add_ref(name)
            from System.Windows.Automation import (AutomationElement, ControlType, TreeScope,
                                                   PropertyCondition, OrCondition, TreeWalker)
            from System.Windows import Point
            from System import IntPtr, Int64
            self.AE, self.CT, self.TS, self.PC, self.OC, self.TW = (
                AutomationElement, ControlType, TreeScope, PropertyCondition, OrCondition, TreeWalker)
            self.Point, self.IntPtr, self.Int64 = Point, IntPtr, Int64
            self.EDIT, self.DOC = ControlType.Edit.Id, ControlType.Document.Id
            self.ok = True
            log("UI Automation 可用 ✓（浮窗会跟随输入框的真实位置）")
        except Exception as e:
            log("⚠ UI Automation 不可用，改用比例定位：", str(e).splitlines()[0] if str(e) else repr(e))
            popup("没能启用「自动跟随输入框」功能，暂时按固定比例定位。\n\n请把文件夹里 structured_input.log 的内容发给 Claude。",
                  APP_NAME, timeout_ms=8000, icon=0x30)

    def rect(self, el):
        """返回 (left, top, right, bottom) 物理像素；元素失效返回 None"""
        try:
            c = el.Current
            if c.IsOffscreen:                 # 页面切换后旧输入框被藏起来了，当作丢失
                return None
            r = c.BoundingRectangle
            if r.IsEmpty or r.Width < 30 or r.Height < 12:
                return None
            return int(r.Left), int(r.Top), int(r.Left + r.Width), int(r.Top + r.Height)
        except Exception:
            return None

    def info(self, el):
        try:
            c = el.Current
            return "%s cls=%s name=%s" % (c.ControlType.ProgrammaticName, c.ClassName, (c.Name or "")[:20])
        except Exception:
            return "?"

    def _editable(self, el, pid, max_h):
        try:
            c = el.Current
            if c.ProcessId != pid:
                return False
            cid = c.ControlType.Id
            if cid != self.EDIT and not (cid == self.DOC and c.IsKeyboardFocusable):
                return False
            r = self.rect(el)
            return bool(r) and (r[3] - r[1]) <= max_h
        except Exception:
            return False

    def editable_up(self, el, pid, max_h, depth=10):
        """从元素往上找最近的“可输入框”"""
        walker = self.TW.ControlViewWalker
        cur = el
        for _ in range(depth):
            if cur is None:
                return None
            try:
                if cur.Current.ProcessId != pid:
                    return None
            except Exception:
                return None
            if self._editable(cur, pid, max_h):
                return cur
            try:
                cur = walker.GetParent(cur)
            except Exception:
                return None
        return None

    def focused(self):
        try:
            return self.AE.FocusedElement
        except Exception:
            return None

    def at_point(self, x, y):
        try:
            return self.AE.FromPoint(self.Point(float(x), float(y)))
        except Exception:
            return None

    def search(self, hwnd, pid, max_h):
        """在整个窗口里找最靠下的输入框（较慢，只在后台线程用）"""
        try:
            root = self.AE.FromHandle(self.IntPtr(self.Int64(int(hwnd))))
            cond = self.OC(self.PC(self.AE.ControlTypeProperty, self.CT.Edit),
                           self.PC(self.AE.ControlTypeProperty, self.CT.Document))
            best, best_b = None, -1
            for el in root.FindAll(self.TS.Descendants, cond):
                if not self._editable(el, pid, max_h):
                    continue
                try:
                    if el.Current.IsOffscreen:
                        continue
                except Exception:
                    pass
                r = self.rect(el)
                if r and r[2] - r[0] >= 160 and r[3] > best_b:
                    best, best_b = el, r[3]
            return best
        except Exception as e:
            log("UIA 搜索失败：", e)
            return None

    def set_focus(self, el):
        try:
            el.SetFocus()
            return True
        except Exception as e:
            log("UIA 聚焦输入框失败：", e)
            return False


# ---------------------------------------------------------------- 主程序
VK_LBUTTON = 0x01


class App:
    def __init__(self):
        self.cfg = load_config()
        self.window = None
        self.me = None
        self.lock = threading.RLock()
        self.active = False
        self.target = None
        self.target_pid = 0
        self.app_key = "_default"
        self.mode = "compact"       # compact：贴在输入框上、高度随内容 | big：向上展开
        self.content_h = 0          # 紧凑模式下内容需要的高度（物理像素）
        self.sending = False
        self.shown = False
        self.last_rect = None
        self.dismissed = None
        self.running = True
        self.ever_shown = False
        self.uia = None
        self.input_el = None        # 目标应用输入框（UIA 元素）
        self.input_rect = None      # 输入框位置 (l, t, r, b)，实时更新
        self.input_lost = 0
        self.searching = False
        self.last_search = 0
        self.free = None            # 用户拖动后的位置：(dx, dy, w, h)，相对目标窗口左上角
        self.dragging = False

    # ---------- 目标识别 ----------
    def app_key_for(self, hwnd):
        exe = process_name(hwnd)
        for key in self.cfg["apps"]:
            if key != "_default" and key in exe:
                return key
        return "_default"

    def profile(self):
        return self.cfg["apps"].get(self.app_key) or self.cfg["apps"]["_default"]

    def get_me(self):
        if not self.me:
            h = user32.FindWindowW(None, TITLE)
            if not h:
                try:
                    h = int(self.window.native.Handle.ToInt64())
                except Exception:
                    h = None
            if h:
                self.me = h
                log("浮窗句柄：", h)
        return self.me

    def style_me(self):
        h = self.get_me()
        if not h:
            return
        ex = user32.GetWindowLongW(h, GWL_EXSTYLE)
        user32.SetWindowLongW(h, GWL_EXSTYLE, (ex | WS_EX_TOOLWINDOW) & ~WS_EX_APPWINDOW)
        if dwmapi:
            pref = ctypes.c_int(2)
            dwmapi.DwmSetWindowAttribute(h, 33, ctypes.byref(pref), 4)

    # ---------- 输入框定位 ----------
    def max_input_h(self):
        r = window_rect(self.target)
        return (r[3] - r[1]) * 0.5 if r else 600

    def locate_fast(self, use_focus):
        """快速定位：①当前焦点所在的输入框 ②校准点下面的输入框"""
        u = self.uia
        if not (u and u.ok and self.target):
            return None
        pid, mh = self.target_pid, self.max_input_h()
        if use_focus:
            for attempt in range(2):          # Electron 首次被查询时才开启无障碍树，第一次可能拿不到
                el = u.focused()
                hit = u.editable_up(el, pid, mh) if el is not None else None
                if hit is not None:
                    log("定位：焦点输入框", u.info(hit), u.rect(hit))
                    return hit
                time.sleep(0.25)
        p = self.profile()
        if p.get("calibrated") and not self.shown:
            L, T, R, B = window_rect(self.target)
            s = dpi_scale(self.target)
            el = u.at_point(L + (R - L) * p["x_ratio"], B - p["from_bottom"] * s)
            hit = u.editable_up(el, pid, mh) if el is not None else None
            if hit is not None:
                log("定位：校准点输入框", u.info(hit), u.rect(hit))
                return hit
        return None

    def search_async(self):
        if self.searching or time.time() - self.last_search < 3 or not (self.uia and self.uia.ok):
            return
        self.searching, self.last_search = True, time.time()
        tgt, pid = self.target, self.target_pid

        def run():
            try:
                el = self.uia.search(tgt, pid, self.max_input_h())
                with self.lock:
                    if el is not None and self.target == tgt:
                        self.input_el, self.input_rect, self.input_lost = el, self.uia.rect(el), 0
                        log("定位：搜索到输入框", self.uia.info(el), self.input_rect)
                        if self.active:
                            self.place(force=True)
                    elif el is None:
                        log("没搜到输入框，暂用比例位置（可按 %s 校准）" % self.cfg["hotkey_calibrate"])
            finally:
                self.searching = False
        threading.Thread(target=run, daemon=True).start()

    def poll_input(self):
        """后台线程：每 0.15 秒读一次输入框位置，输入框动了浮窗就跟着动"""
        while self.running:
            try:
                el = self.input_el
                if self.active and el is not None and not self.dragging:
                    r = self.uia.rect(el)
                    with self.lock:
                        if r:
                            self.input_rect, self.input_lost = r, 0
                        else:
                            self.input_lost += 1
                            if self.input_lost >= 4:      # 输入框不见了（换了页面等），重新找
                                self.input_el, self.input_rect = None, None
                                hit = self.locate_fast(use_focus=False) if not self.shown else None
                                if hit is not None:
                                    self.input_el, self.input_rect = hit, self.uia.rect(hit)
                                else:
                                    self.search_async()
                elif self.active and el is None and self.uia and self.uia.ok and not self.dragging:
                    self.search_async()
            except Exception:
                traceback.print_exc()
            time.sleep(0.15)

    # ---------- 位置计算 ----------
    def compute_rect(self):
        r = window_rect(self.target)
        if not r:
            return None
        L, T, R, B = r
        W, H = R - L, B - T
        s = dpi_scale(self.target)
        m = int(8 * s)
        top_min = T + int(44 * s)
        if self.free:                                   # 用户拖过：保持相对目标窗口的位置
            dx, dy, w, h = self.free
            x, y = L + dx, T + dy
            x = max(L - w + 80, min(x, R - 80))
            y = max(T, min(y, B - 40))
            return int(x), int(y), int(w), int(h)
        ir = self.input_rect
        if ir:
            il, it, irr, ib = ir
            w = max(irr - il + 2 * m, min(W - 2 * m, 520 * s))
            cx = (il + irr) / 2
            bottom = min(ib + int(6 * s), B - int(2 * s))
        else:                                           # 没找到输入框：按比例估计
            p = self.profile()
            w = max(min(p["max_width"] * s, W * p["width_ratio"]), min(W - 2 * m, 520 * s))
            cx = L + W * p["x_ratio"]
            bottom = min(B - int(6 * s), B - p["from_bottom"] * s + 40 * s)
        if self.mode == "big":
            w = max(w, min(W - 2 * m, 1100 * s))
            h = bottom - top_min
        else:
            h = self.content_h or 160 * s
            cap = min(self.cfg["compact_max_height"] * s, bottom - top_min)
            h = max(min(150 * s, cap), min(h, cap))
        x = max(L + m, min(cx - w / 2, R - m - w))
        y = max(top_min, bottom - h)
        return int(x), int(y), int(w), int(bottom - y)

    def place(self, force=False):
        me = self.get_me()
        if not me or not self.target or self.dragging:
            return
        rect = self.compute_rect()
        if not rect:
            return
        if not self.ever_shown:
            self.ever_shown = True
            try:
                self.window.show()
            except Exception:
                traceback.print_exc()
            self.style_me()
            force = True
        if force or rect != self.last_rect or not self.shown:
            user32.SetWindowPos(me, HWND_TOPMOST, *rect, SWP_NOACTIVATE | SWP_SHOWWINDOW)
            if not self.shown or force:
                log("浮窗位置：", rect, "(跟随输入框)" if self.input_rect and not self.free else "")
            self.last_rect = rect
            self.shown = True

    def hide_window(self):
        me = self.get_me()
        if me and self.shown:
            user32.SetWindowPos(me, HWND(-2), -32000, -32000, 0, 0, SWP_NOSIZE | SWP_NOACTIVATE)
        self.shown = False

    def js(self, code):
        try:
            if self.window:
                self.window.evaluate_js(code)
        except Exception as e:
            log("JS 调用失败：", e)

    def show_info(self, focus):
        return "MI.onShow(%s)" % json.dumps({"name": self.profile()["name"], "mode": self.mode,
                                             "free": bool(self.free), "focus": focus})

    def focus_ui(self):
        me = self.get_me()
        try:
            from System import Func, Type
            form = self.window.native

            def _f():
                form.Activate()
                try:
                    form.browser.webview.Focus()
                except Exception:
                    pass
            form.Invoke(Func[Type](_f))
        except Exception as e:
            log("原生聚焦失败，改用 Win32：", e)
        if user32.GetForegroundWindow() != me:
            force_foreground(me)
        self.js(self.show_info(True))

    # ---------- 拖动 / 改变大小 ----------
    def begin_drag(self, kind):
        me = self.get_me()
        if not me or not self.target:
            return
        r0 = window_rect(me)
        p0 = POINT()
        user32.GetCursorPos(ctypes.byref(p0))
        s = dpi_scale(me)
        minw, minh = int(380 * s), int(150 * s)
        x0, y0, w0, h0 = r0[0], r0[1], r0[2] - r0[0], r0[3] - r0[1]
        moved = False
        self.dragging = True
        try:
            while user32.GetAsyncKeyState(VK_LBUTTON) & 0x8000:
                p = POINT()
                user32.GetCursorPos(ctypes.byref(p))
                dx, dy = p.x - p0.x, p.y - p0.y
                if not moved and abs(dx) + abs(dy) < 3:
                    time.sleep(0.01)
                    continue
                moved = True
                x, y, w, h = x0, y0, w0, h0
                if kind == "move":
                    x, y = x0 + dx, y0 + dy
                else:
                    if "e" in kind:
                        w = max(minw, w0 + dx)
                    if "s" in kind:
                        h = max(minh, h0 + dy)
                    if "w" in kind:
                        w = max(minw, w0 - dx)
                        x = x0 + w0 - w
                    if "n" in kind:
                        h = max(minh, h0 - dy)
                        y = y0 + h0 - h
                user32.SetWindowPos(me, HWND_TOPMOST, x, y, w, h, SWP_NOACTIVATE)
                time.sleep(0.012)
        finally:
            self.dragging = False
        if moved:
            f = window_rect(me)
            t = window_rect(self.target)
            with self.lock:
                self.free = (f[0] - t[0], f[1] - t[1], f[2] - f[0], f[3] - f[1])
                self.last_rect = (f[0], f[1], f[2] - f[0], f[3] - f[1])
            self.js("MI.onFree(true)")

    def redock(self):
        with self.lock:
            self.free = None
            if self.active:
                self.place(force=True)
        self.js("MI.onFree(false)")

    # ---------- 激活 / 收起 ----------
    def attach(self, hwnd, focus=True):
        with self.lock:
            if hwnd != self.target:
                self.input_el, self.input_rect, self.free = None, None, None
            self.target = hwnd
            self.target_pid = window_pid(hwnd)
            self.app_key = self.app_key_for(hwnd)
            self.active = True
            self.dismissed = None
        el = self.locate_fast(use_focus=True) if (self.uia and self.uia.ok) else None
        with self.lock:
            if el is not None:
                self.input_el, self.input_rect, self.input_lost = el, self.uia.rect(el), 0
            elif self.input_el is not None and not self.uia.rect(self.input_el):
                self.input_el, self.input_rect = None, None
            self.place(force=True)
        if el is None and self.uia and self.uia.ok:     # 焦点里没找到：每次唤出都重新搜一遍整个窗口
            self.last_search = 0
            self.search_async()
        log("已连接：", self.profile()["name"], process_name(hwnd),
            "| 输入框：%s" % (self.input_rect,) if self.input_rect else "| 输入框：未找到，按比例定位")
        if focus:
            self.focus_ui()
        else:
            self.js(self.show_info(False))

    def deactivate(self):
        with self.lock:
            if self.cfg.get("auto_attach") and self.target:
                self.dismissed = self.target
            self.active = False
            self.hide_window()
            tgt = self.target
        if tgt and user32.IsWindow(tgt):
            force_foreground(tgt)

    def on_toggle(self):
        fg = user32.GetForegroundWindow()
        me = self.get_me()
        log("按下唤出热键：前台=%s (%s) 状态=%s" % (fg, process_name(fg) if fg else "-", "显示中" if self.active else "未显示"))
        if self.active and fg == me:
            self.deactivate()
            return
        if not fg or fg == me:
            if self.target and user32.IsWindow(self.target):
                self.attach(self.target)
            return
        self.attach(user32.GetAncestor(fg, GA_ROOT) or fg)

    def on_calibrate(self):
        pt = POINT()
        user32.GetCursorPos(ctypes.byref(pt))
        hwnd = user32.GetAncestor(user32.WindowFromPoint(pt), GA_ROOT)
        if not hwnd or hwnd == self.get_me():
            return
        L, T, R, B = window_rect(hwnd)
        key = self.app_key_for(hwnd)
        s = dpi_scale(hwnd)
        p = self.cfg["apps"].setdefault(key, dict(self.cfg["apps"]["_default"]))
        p["x_ratio"] = round((pt.x - L) / max(1, R - L), 4)
        p["from_bottom"] = round((B - pt.y) / s)
        p["calibrated"] = True
        save_config(self.cfg)
        found = ""
        if self.uia and self.uia.ok:
            el = self.uia.at_point(pt.x, pt.y)
            hit = self.uia.editable_up(el, window_pid(hwnd), (B - T) * 0.5) if el is not None else None
            if hit is not None:
                with self.lock:
                    if hwnd == self.target:
                        self.input_el, self.input_rect, self.free = hit, self.uia.rect(hit), None
                found = "\n已识别到输入框，浮窗会实时跟随它的位置。"
                log("校准识别：", self.uia.info(hit), self.uia.rect(hit))
            else:
                found = "\n（这里没识别到输入框控件，将按位置比例定位）"
        with self.lock:
            if self.active and self.target == hwnd:
                self.place(force=True)
        log("校准：", key, p)
        popup("已记住【%s】输入框的位置。%s" % (p["name"], found), APP_NAME + " 校准完成", timeout_ms=4000)

    # ---------- 发送 ----------
    def send(self, text, images=None):
        with self.lock:
            if not self.target or not user32.IsWindow(self.target):
                return {"ok": False, "error": "没有目标窗口，请先在 AI 应用里按 %s" % self.cfg["hotkey_toggle"]}
            self.sending = True
            tgt, el = self.target, self.input_el
            p = dict(self.profile())
        imgs, warn, failed = [], "", []
        for k, iid in enumerate(images or [], 1):
            ip = image_path(iid)
            if ip and os.path.exists(ip):
                imgs.append((k, ip))
            else:
                log("⚠ 找不到截图文件：", iid)
                warn = "有截图文件丢失，已跳过"
                failed.append(k)
        path_mode = self.cfg.get("image_mode", "paste") == "path"
        if imgs and path_mode:
            text += "\n图片文件：\n" + "\n".join("[图%d] %s" % (k, ip) for k, ip in imgs)
        try:
            wait_modifiers_released()
            old = get_clipboard_text() if self.cfg.get("restore_clipboard") else None
            self.hide_window()
            force_foreground(tgt)
            time.sleep(0.15)
            if window_pid(user32.GetForegroundWindow()) != window_pid(tgt):
                force_foreground(tgt)
                time.sleep(0.15)
            focused = False
            if el is not None and self.uia.rect(el):
                focused = self.uia.set_focus(el)
                time.sleep(0.1)
            if not focused and p.get("calibrated"):
                L, T, R, B = window_rect(tgt)
                s = dpi_scale(tgt)
                click_at(L + (R - L) * p["x_ratio"], B - p["from_bottom"] * s)
                time.sleep(0.12)
            pasted = 0
            if imgs and not path_mode:                 # 先把截图一张张作为附件贴进去
                for k, ip in imgs:
                    try:
                        set_clipboard_image(ip, int(self.cfg.get("image_max_side", 1280) or 0))
                    except Exception as e:
                        log("⚠ 截图放进剪贴板失败：", ip, e)
                        warn = "有截图没能贴进去（见日志），文字已发送"
                        failed.append(k)
                        continue
                    time.sleep(0.05)
                    press_combo(VK_CONTROL, 0x56)
                    pasted += 1
                    time.sleep(float(self.cfg.get("image_paste_delay", 0.8)))
            if failed and not path_mode:               # 保险：告诉 AI 哪几张没附上，附件编号已错位
                text += "\n（注意：%s 没能附上，实际只附了 %d 张，附件顺序与上面的 [图N] 不再一一对应）" % (
                    "、".join("图%d" % k for k in sorted(failed)), pasted)
            set_clipboard_text(text)
            time.sleep(0.03)
            press_combo(VK_CONTROL, 0x56)  # Ctrl+V
            time.sleep(min(1.2, 0.25 + len(text) / 8000))
            if pasted:
                time.sleep(float(self.cfg.get("image_send_wait", 1.5)))
            if self.cfg.get("auto_send", True):
                press_combo(VK_RETURN)
            self.save_history(text, [ip for _, ip in imgs])
            log("已发送 %d 字%s" % (len(text), "，%d 张截图" % pasted if pasted else ""))
            if old is not None:
                def _restore():
                    time.sleep(1.0)
                    try:
                        set_clipboard_text(old)
                    except Exception:
                        pass
                threading.Thread(target=_restore, daemon=True).start()
            return {"ok": True, "warn": warn}
        except Exception as e:
            traceback.print_exc()
            return {"ok": False, "error": str(e)}
        finally:
            time.sleep(0.4)
            with self.lock:
                self.sending = False
                if not self.cfg.get("stay_after_send", True):
                    self.active = False
                    self.hide_window()
            if self.cfg.get("stay_after_send", True) and self.active:
                threading.Thread(target=self._refocus_after_send, daemon=True).start()

    def _refocus_after_send(self):
        time.sleep(0.3)
        with self.lock:
            if not self.active:
                return
            self.place(force=True)
        self.focus_ui()

    def save_history(self, text, img_paths=()):
        try:
            os.makedirs(HISTORY_DIR, exist_ok=True)
            name = datetime.datetime.now().strftime("%Y%m%d-%H%M%S") + ".md"
            with open(os.path.join(HISTORY_DIR, name), "w", encoding="utf-8") as f:
                f.write(text)
                if img_paths and self.cfg.get("image_mode", "paste") != "path":
                    f.write("\n\n<!-- 随消息附上的截图 -->\n" + "\n".join(
                        "![图%d](%s)" % (k, ip.replace("\\", "/")) for k, ip in enumerate(img_paths, 1)))
        except Exception as e:
            log("保存历史失败：", e)

    # ---------- 后台线程 ----------
    def tracker(self):
        while self.running:
            try:
                with self.lock:
                    fg = user32.GetForegroundWindow()
                    me = self.get_me()
                    if self.cfg.get("auto_attach") and not self.sending and fg and fg != me and fg != self.dismissed:
                        root = user32.GetAncestor(fg, GA_ROOT) or fg
                        if (not self.active or root != self.target) and self.app_key_for(root) != "_default":
                            self.target, self.active = root, True
                            self.target_pid = window_pid(root)
                            threading.Thread(target=self.attach, args=(root, False), daemon=True).start()
                    if self.dismissed and fg and fg != self.dismissed and fg != me \
                            and window_pid(fg) != window_pid(self.dismissed):
                        self.dismissed = None
                    if self.active and self.target and not self.sending and not self.dragging:
                        if not user32.IsWindow(self.target):
                            self.active = False
                            self.hide_window()
                        else:
                            ok = (fg == me or (fg and window_pid(fg) == self.target_pid)) \
                                 and not user32.IsIconic(self.target)
                            if ok:
                                self.place()
                            else:
                                self.hide_window()
            except Exception:
                traceback.print_exc()
            time.sleep(0.1)

    def hotkeys(self):
        table = {
            1: (self.cfg["hotkey_toggle"], self.on_toggle),
            2: (self.cfg["hotkey_calibrate"], self.on_calibrate),
            3: (self.cfg["hotkey_quit"], self.quit),
        }
        failed = []
        for hid, (s, _) in table.items():
            mods, vk = parse_hotkey(s)
            if not vk or not user32.RegisterHotKey(None, hid, mods | MOD_NOREPEAT, vk):
                log("⚠ 热键注册失败（可能被其它软件占用）：", s, "错误码", ctypes.get_last_error())
                failed.append(s)
            else:
                log("热键：", s)
        if failed:
            popup("以下热键被其它软件占用了，注册失败：\n\n  %s\n\n请用记事本打开 config.json，把对应的 hotkey_ 改成别的组合"
                  "（例如 \"ctrl+alt+space\"、\"ctrl+shift+m\"），保存后%s，即可生效。"
                  % ("\n  ".join(failed), RESTART_HINT), APP_NAME + " 热键冲突", icon=0x30)
        else:
            first = not os.path.exists(DRAFT_PATH)
            popup(APP_NAME + " 已在后台运行 ✓\n\n到 Codex / Claude / Antigravity 里按  %s  唤出输入框。"
                  % self.cfg["hotkey_toggle"].upper()
                  + ("\n\n浮窗右上角 ⋯ 里可以创建桌面快捷方式、设置开机自动启动。" if first else ""),
                  timeout_ms=8000 if first else 3500)
        msg = wt.MSG()
        while self.running and user32.GetMessageW(ctypes.byref(msg), None, 0, 0) > 0:
            if msg.message == WM_HOTKEY and msg.wParam in table:
                try:
                    table[msg.wParam][1]()
                except Exception:
                    traceback.print_exc()

    def quit(self):
        log("退出")
        self.running = False
        try:
            self.window.destroy()
        except Exception:
            pass
        os._exit(0)

    def started(self):
        for _ in range(100):
            if self.get_me():
                break
            time.sleep(0.05)
        self.uia = Uia()
        threading.Thread(target=self.tracker, daemon=True).start()
        threading.Thread(target=self.poll_input, daemon=True).start()
        threading.Thread(target=self.hotkeys, daemon=True).start()
        threading.Thread(target=gc_images, args=(self.cfg.get("image_keep_days", 30),), daemon=True).start()
        log(APP_NAME + " 已启动。到 Codex / Claude / Antigravity 里按 %s 唤出浮窗。" % self.cfg["hotkey_toggle"])


class Api:
    """暴露给网页 JS 的接口（下划线开头的属性不会暴露）"""

    def __init__(self, app):
        self._app = app

    def get_config(self):
        c = self._app.cfg
        return {"tags": c["tags"], "preamble": c["preamble"],
                "image_max_side": c.get("image_max_side", 1280), "image_mode": c.get("image_mode", "paste"),
                "use_skill": c.get("use_skill", False), "text_format": c.get("text_format", "compact"), "skill_marker": c.get("skill_marker", "【结构化输入】")}

    def send(self, text, images=None):
        return self._app.send(text, images)

    def copy(self, text):
        set_clipboard_text(text)
        return True

    def paste_text(self):
        return get_clipboard_text()

    def hide(self):
        self._app.deactivate()

    def quit_app(self):
        threading.Thread(target=self._app.quit, daemon=True).start()

    def open_path(self, which):
        path = {"config": CONFIG_PATH, "images": IMAGES_DIR, "saved": SAVED_DIR}.get(which, HISTORY_DIR)
        if which != "config":
            os.makedirs(path, exist_ok=True)
        os.startfile(path)

    # ---- 快捷方式 ----
    def shortcut_state(self):
        try:
            return {"desktop": os.path.exists(link_path("desktop")), "startup": os.path.exists(link_path("startup")),
                    "version": VERSION}
        except Exception as e:
            log("读取快捷方式状态失败：", e)
            return {"desktop": False, "startup": False, "version": VERSION}

    def toggle_shortcut(self, kind):
        """有就删、没有就建；返回 {"ok", "on"}"""
        try:
            p = link_path(kind)
            if os.path.exists(p):
                os.remove(p)
                on = False
            else:
                make_link(p)
                on = os.path.exists(p)
                if not on:
                    raise RuntimeError("快捷方式没有创建成功")
            log("快捷方式", kind, "开" if on else "关", p)
            return {"ok": True, "on": on}
        except Exception as e:
            traceback.print_exc()
            return {"ok": False, "error": str(e)}

    # ---- 保存当前导图：保存的导图\日期 标题.md + 同名_图片\图k.png ----
    def save_map(self, md, images, title):
        try:
            import shutil
            os.makedirs(SAVED_DIR, exist_ok=True)
            safe = re.sub(r'\s+', " ", re.sub(r'[\\/:*?"<>|]+', " ", str(title or ""))).strip(" .")[:40] or "未命名导图"
            base = datetime.datetime.now().strftime("%Y%m%d-%H%M ") + safe
            name, i = base, 2
            while os.path.exists(os.path.join(SAVED_DIR, name + ".md")):
                name, i = "%s (%d)" % (base, i), i + 1
            imgs = list(images or [])
            if imgs:
                folder = name + "_图片"
                os.makedirs(os.path.join(SAVED_DIR, folder), exist_ok=True)
                for k, iid in enumerate(imgs, 1):
                    src = image_path(iid)
                    if src and os.path.exists(src):
                        shutil.copyfile(src, os.path.join(SAVED_DIR, folder, "图%d.png" % k))
                        md = md.replace("@@IMG%d@@" % k, "<%s/图%d.png>" % (folder, k))
                    else:
                        md = md.replace("![图%d](@@IMG%d@@)" % (k, k), "（图%d 文件丢失）" % k)
            path = os.path.join(SAVED_DIR, name + ".md")
            with open(path, "w", encoding="utf-8") as f:
                f.write(md)
            log("已保存导图：", path)
            return {"ok": True, "name": name + ".md", "path": path}
        except Exception as e:
            traceback.print_exc()
            return {"ok": False, "error": str(e)}

    # ---- 截图 ----
    def save_image(self, img_id, data_url):
        p = image_path(img_id)
        if not p or not isinstance(data_url, str) or "," not in data_url:
            return False
        try:
            os.makedirs(IMAGES_DIR, exist_ok=True)
            with open(p, "wb") as f:
                f.write(base64.b64decode(data_url.split(",", 1)[1]))
            return True
        except Exception as e:
            log("保存截图失败：", e)
            return False

    def load_image(self, img_id):
        p = image_path(img_id)
        if not p or not os.path.exists(p):
            return None
        with open(p, "rb") as f:
            return "data:image/png;base64," + base64.b64encode(f.read()).decode("ascii")

    def paste_image(self):
        try:
            return get_clipboard_image()
        except Exception as e:
            log("读取剪贴板图片失败：", e)
            return None

    def begin_drag(self, kind):
        self._app.begin_drag(kind)

    def redock(self):
        self._app.redock()

    def set_mode(self, mode):
        a = self._app
        with a.lock:
            a.mode = mode
            a.free = None
            if a.active:
                a.place(force=True)
        a.js("MI.onFree(false)")

    def set_content_height(self, px):
        a = self._app
        with a.lock:
            a.content_h = int(px)
            if a.active and a.mode == "compact" and a.shown and not a.free:
                a.place()

    def save_draft(self, data):
        with open(DRAFT_PATH, "w", encoding="utf-8") as f:
            f.write(data)

    def load_draft(self):
        if os.path.exists(DRAFT_PATH):
            with open(DRAFT_PATH, "r", encoding="utf-8") as f:
                return f.read()
        return None


def main():
    if sys.platform != "win32":
        print("只支持 Windows")
        return
    sys.stdout = _Tee(sys.stdout)                  # 日志始终同时写入 structured_input.log
    sys.stderr = _Tee(sys.stderr)
    log("======== 启动 结构化输入 v%s %s  Python %s ========" % (VERSION, "exe" if FROZEN else "源码", sys.version.split()[0]))
    log("数据目录：", BASE)
    kernel32.CreateMutexW.restype = ctypes.c_void_p
    kernel32.CreateMutexW.argtypes = [ctypes.c_void_p, BOOL, wt.LPCWSTR]
    kernel32.OpenMutexW.restype = ctypes.c_void_p
    kernel32.OpenMutexW.argtypes = [DWORD, BOOL, wt.LPCWSTR]
    old = kernel32.OpenMutexW(0x00100000, False, "MindInput-single-instance-7f3a")   # 旧版 MindInput 还开着？
    if old:
        kernel32.CloseHandle(old)
        user32.MessageBoxW(None, "旧版 MindInput 还在运行，会和新版抢热键。\n\n请双击文件夹里的「重启.bat」，它会关掉旧版并启动新版。",
                           APP_NAME, 0x30)
        return
    kernel32.CreateMutexW(None, False, "StructuredInput-single-instance-7f3a")
    if ctypes.get_last_error() == 183:  # ERROR_ALREADY_EXISTS
        user32.MessageBoxW(None, "结构化输入 已经在运行了。\n到 AI 应用里按 %s 唤出。\n（要重启：%s）"
                           % (load_config()["hotkey_toggle"], RESTART_HINT), APP_NAME, 0x40)
        return
    try:
        ctypes.windll.user32.SetProcessDPIAware()
    except Exception:
        pass
    app = App()
    app.window = webview.create_window(
        TITLE, UI_PATH, js_api=Api(app),
        width=700, height=200, x=-3000, y=-3000, min_size=(200, 100),
        frameless=True, on_top=True, hidden=True, resizable=True, shadow=True,
        easy_drag=False, background_color="#FFFFFF",
    )
    webview.start(app.started)


if __name__ == "__main__":
    main()
