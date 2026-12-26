"""Limited Windows adapter for Freefall. No screenshots, clipboard or shell."""
import ctypes as ct
from ctypes import wintypes as w
import time

from freefall.act.windows import WindowsBackend

from ff_errors import Refused

user = ct.WinDLL("user32", use_last_error=True)
kernel = ct.WinDLL("kernel32", use_last_error=True)
def bind(lib, name, result, *args):
    f = getattr(lib, name)
    f.restype, f.argtypes = result, args
    return f

hw = w.HWND
ptr = ct.POINTER
pidof = bind(user, "GetWindowThreadProcessId", w.DWORD, hw, ptr(w.DWORD))
visible = bind(user, "IsWindowVisible", w.BOOL, hw)
caption = bind(user, "GetWindowTextW", ct.c_int, hw, w.LPWSTR, ct.c_int)
classname = bind(user, "GetClassNameW", ct.c_int, hw, w.LPWSTR, ct.c_int)
foreground = bind(user, "GetForegroundWindow", hw)
activate = bind(user, "SetForegroundWindow", w.BOOL, hw)
iconic = bind(user, "IsIconic", w.BOOL, hw)
show = bind(user, "ShowWindowAsync", w.BOOL, hw, ct.c_int)
pressed = bind(user, "GetAsyncKeyState", ct.c_short, ct.c_int)
process = bind(kernel, "OpenProcess", w.HANDLE, w.DWORD, w.BOOL, w.DWORD)
pathof = bind(kernel, "QueryFullProcessImageNameW", w.BOOL, w.HANDLE, w.DWORD, w.LPWSTR, ptr(w.DWORD))
times = bind(kernel, "GetProcessTimes", w.BOOL, w.HANDLE, *([ptr(ct.c_ulonglong)] * 4))
close = bind(kernel, "CloseHandle", w.BOOL, w.HANDLE)
enum_cb = ct.WINFUNCTYPE(w.BOOL, hw, w.LPARAM)
enum_windows = bind(user, "EnumWindows", w.BOOL, enum_cb, w.LPARAM)

class Gui(ct.Structure):
    _fields_ = [("size", w.DWORD), ("flags", w.DWORD), ("active", hw), ("focus", hw),
                ("capture", hw), ("menu", hw), ("move", hw), ("caret", hw), ("rect", w.RECT)]
gui_info = bind(user, "GetGUIThreadInfo", w.BOOL, w.DWORD, ptr(Gui))

BROWSERS = {"chrome.exe": "Chrome", "msedge.exe": "Edge", "firefox.exe": "Firefox", "brave.exe": "Brave"}
APPS = {**BROWSERS, "notepad.exe": "Bloc-notes", "explorer.exe": "Explorateur",
        "code.exe": "VS Code", "blender.exe": "Blender", "calculatorapp.exe": "Calculatrice"}
def win_text(fn, hwnd):
    buf = ct.create_unicode_buffer(1024)
    fn(hwnd, buf, len(buf))
    return buf.value

def identify(hwnd):
    pid = w.DWORD()
    if not visible(hwnd) or not pidof(hwnd, ct.byref(pid)):
        return None
    h = process(0x1000, False, pid.value)
    if not h:
        return None
    try:
        path = ct.create_unicode_buffer(4096)
        start, scratch = ct.c_ulonglong(), ct.c_ulonglong()
        if not pathof(h, 0, path, ct.byref(w.DWORD(len(path)))) or not times(h, start, scratch, scratch, scratch):
            return None
        exe = path.value.rsplit("\\", 1)[-1].lower()
        cls = win_text(classname, hwnd)
        if exe == "explorer.exe" and cls != "CabinetWClass":
            return None
        app = APPS.get(exe)
        if exe.startswith("godot") and exe.endswith(".exe") and cls.startswith("Godot"):
            app = "Godot"
        if not app:
            return None
        title = win_text(caption, hwnd)
        if not title:
            return None
        return dict(hwnd=hwnd, pid=pid.value, birth=str(start.value), exe=exe, app=app, title=title)
    finally:
        close(h)

def windows():
    result = []
    @enum_cb
    def visit(hwnd, _):
        item = identify(hwnd)
        if item:
            result.append(item)
        return len(result) < 60
    enum_windows(visit, 0)
    return result

def verify(target):
    if not target or identify(target["hwnd"]) != target:
        raise Refused("La fenêtre a changé. Actualise la liste et sélectionne à nouveau la cible.")

def available():
    if any(pressed(k) & 0x8000 for k in (0x1B, 0x10, 0x11, 0x12, 0x5B, 0x5C, 1, 2)):
        raise Refused("Commande interrompue. Relâche les touches et les boutons de la souris.")

def focus_check(target, typing=False):
    available()
    hwnd = target["hwnd"]
    g = Gui(size=ct.sizeof(Gui))
    if (foreground() != hwnd or not gui_info(pidof(hwnd, None), g) or g.active != hwnd
            or not g.focus or g.menu or g.capture or g.move):
        raise Refused("La fenêtre n’a pas le focus. Action interrompue.")
    if typing and win_text(classname, g.focus).lower() not in ("richeditd2dpt", "richedit50w", "edit"):
        raise Refused("Place le curseur dans le document du Bloc-notes avant de réessayer.")
    return g.focus

class GuardedBackend(WindowsBackend):
    """Check focus before each Unicode character. Send shortcuts as one unit."""
    def __init__(self, target, typing):
        super().__init__()
        self.target, self.typing = target, typing
        self.field = focus_check(target, typing)
        self.batch = []

    def _dispatch(self, inputs):
        if self.typing:
            self.checked_post(inputs)
        else:
            self.batch.extend(inputs)

    def checked_post(self, inputs):
        if focus_check(self.target, self.typing) != self.field:
            raise Refused("Le champ de saisie a changé. Action interrompue.")
        super()._dispatch(inputs)

def control(target, verb, events):
    verify(target)
    available()
    hwnd = target["hwnd"]
    if verb in ("minimize", "maximize", "restore"):
        if not show(hwnd, {"minimize": 6, "maximize": 3, "restore": 9}[verb]):
            raise Refused("Cette fenêtre refuse la commande.")
        return
    if iconic(hwnd):
        show(hwnd, 9)
        time.sleep(.12)
    activate(hwnd)
    for _ in range(12):
        if foreground() == hwnd:
            break
        time.sleep(.025)
    verify(target)
    if foreground() != hwnd:
        raise Refused("Windows a refusé la mise au premier plan.")
    if events:
        backend = GuardedBackend(target, verb == "type")
        for event in events:
            backend.post(event)
        if backend.batch:
            backend.checked_post(backend.batch)


def media(code):
    # WM_APPCOMMAND to Windows itself, never a keystroke into the active document.
    send = bind(user, "SendMessageTimeoutW", w.LPARAM, hw, w.UINT, w.WPARAM,
                w.LPARAM, w.UINT, w.UINT, ptr(ct.c_size_t))
    shell = bind(user, "GetShellWindow", hw)()
    if not shell or not send(shell, 0x319, shell, code << 16, 2, 700, ct.c_size_t()):
        raise Refused("Windows n’a pas répondu à la commande multimédia.")
