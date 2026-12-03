"""Notițe – completare în programele Windows (ex. MEGA Desktop).

Pornit de Chrome / Edge (native messaging) cât timp extensia Notițe e
încărcată. Nu deschide seiful: întreabă extensia (deblocată) prin legătura
locală, pe care browserul o permite DOAR extensiei Notițe.

  Ctrl+Alt+P  → alegi contul, se scrie: utilizator, Tab, parolă
  Ctrl+Alt+O  → alegi contul, se scrie codul 2FA

Nu scrie nimic pe disc în afară de un jurnal fără date secrete.
"""

import ctypes
import ctypes.wintypes as wt
import json
import os
import queue
import struct
import sys
import threading
import time
import tkinter as tk

LOG = os.path.join(os.environ.get("LOCALAPPDATA", "."), "Notite", "autotype.log")


def log(msg):
    try:
        os.makedirs(os.path.dirname(LOG), exist_ok=True)
        with open(LOG, "a", encoding="utf-8") as f:
            f.write(time.strftime("%Y-%m-%d %H:%M:%S ") + msg + "\n")
    except OSError:
        pass


# ------------------------------------------------- legătura cu extensia

_out_lock = threading.Lock()
_pending = {}  # rid → (Event, [răspuns])
_rid = 0


def _send(obj):
    data = json.dumps(obj).encode("utf-8")
    with _out_lock:
        sys.stdout.buffer.write(struct.pack("<I", len(data)) + data)
        sys.stdout.buffer.flush()


def ask(obj, timeout=8):
    """Întreabă extensia și așteaptă răspunsul (None = nu a răspuns)."""
    global _rid
    _rid += 1
    rid = _rid
    ev, box = threading.Event(), []
    _pending[rid] = (ev, box)
    _send({**obj, "rid": rid})
    ok = ev.wait(timeout)
    _pending.pop(rid, None)
    return box[0] if ok and box else None


def _reader():
    stdin = sys.stdin.buffer
    while True:
        head = stdin.read(4)
        if len(head) < 4:
            log("browserul a închis legătura")
            os._exit(0)
        (n,) = struct.unpack("<I", head)
        try:
            msg = json.loads(stdin.read(n).decode("utf-8"))
        except ValueError:
            continue
        p = _pending.get(msg.get("rid"))
        if p:
            p[1].append(msg)
            p[0].set()


# ---------------------------------------------------- Windows: ferestre

user32 = ctypes.WinDLL("user32", use_last_error=True)
kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)

MOD_ALT, MOD_CONTROL, MOD_NOREPEAT = 0x1, 0x2, 0x4000
WM_HOTKEY = 0x0312
HK_LOGIN, HK_TOTP = 1, 2


def window_info(hwnd):
    n = user32.GetWindowTextLengthW(hwnd)
    buf = ctypes.create_unicode_buffer(n + 1)
    user32.GetWindowTextW(hwnd, buf, n + 1)
    pid = wt.DWORD()
    user32.GetWindowThreadProcessId(hwnd, ctypes.byref(pid))
    exe = ""
    h = kernel32.OpenProcess(0x1000, False, pid.value)  # QUERY_LIMITED_INFORMATION
    if h:
        size = wt.DWORD(1024)
        pbuf = ctypes.create_unicode_buffer(1024)
        if kernel32.QueryFullProcessImageNameW(h, 0, pbuf, ctypes.byref(size)):
            exe = os.path.basename(pbuf.value)
        kernel32.CloseHandle(h)
    return buf.value, exe


def focus(hwnd):
    """Readuce fereastra țintă în față; True dacă a reușit."""
    fg = user32.GetForegroundWindow()
    cur = kernel32.GetCurrentThreadId()
    other = user32.GetWindowThreadProcessId(fg, None)
    user32.AttachThreadInput(cur, other, True)
    user32.ShowWindow(hwnd, 9)  # SW_RESTORE, dacă era minimizată
    user32.SetForegroundWindow(hwnd)
    user32.AttachThreadInput(cur, other, False)
    for _ in range(20):
        if user32.GetForegroundWindow() == hwnd:
            return True
        time.sleep(0.03)
    return False


# ------------------------------------------------- tastare (SendInput)

ULONG_PTR = ctypes.c_size_t


class KEYBDINPUT(ctypes.Structure):
    _fields_ = [
        ("wVk", wt.WORD),
        ("wScan", wt.WORD),
        ("dwFlags", wt.DWORD),
        ("time", wt.DWORD),
        ("dwExtraInfo", ULONG_PTR),
    ]


class _U(ctypes.Union):
    _fields_ = [("ki", KEYBDINPUT), ("pad", ctypes.c_byte * 32)]


class INPUT(ctypes.Structure):
    _fields_ = [("type", wt.DWORD), ("u", _U)]


KEYEVENTF_KEYUP, KEYEVENTF_UNICODE = 0x2, 0x4
VK_TAB, VK_CONTROL, VK_MENU = 0x09, 0x11, 0x12


def _key(vk=0, scan=0, flags=0):
    i = INPUT(type=1)
    i.u.ki = KEYBDINPUT(vk, scan, flags, 0, 0)
    return i


def _press(seq):
    arr = (INPUT * len(seq))(*seq)
    user32.SendInput(len(seq), arr, ctypes.sizeof(INPUT))


def type_text(text):
    for ch in text:
        code = ord(ch)
        _press([_key(scan=code, flags=KEYEVENTF_UNICODE),
                _key(scan=code, flags=KEYEVENTF_UNICODE | KEYEVENTF_KEYUP)])
        time.sleep(0.008)


def tab():
    _press([_key(vk=VK_TAB), _key(vk=VK_TAB, flags=KEYEVENTF_KEYUP)])


def release_modifiers():
    # Ctrl / Alt încă apăsate de la combinația de taste ar strica textul
    _press([_key(vk=VK_CONTROL, flags=KEYEVENTF_KEYUP),
            _key(vk=VK_MENU, flags=KEYEVENTF_KEYUP)])


# ------------------------------------------------ combinațiile de taste

events = queue.Queue()


def _hotkeys():
    ok1 = user32.RegisterHotKey(None, HK_LOGIN, MOD_CONTROL | MOD_ALT | MOD_NOREPEAT, ord("P"))
    ok2 = user32.RegisterHotKey(None, HK_TOTP, MOD_CONTROL | MOD_ALT | MOD_NOREPEAT, ord("O"))
    log(f"combinații înregistrate: Ctrl+Alt+P={bool(ok1)} Ctrl+Alt+O={bool(ok2)}")
    msg = wt.MSG()
    while user32.GetMessageW(ctypes.byref(msg), None, 0, 0) > 0:
        if msg.message == WM_HOTKEY:
            hwnd = user32.GetForegroundWindow()
            title, exe = window_info(hwnd)
            events.put(("totp" if msg.wParam == HK_TOTP else "login", hwnd, title, exe))


# ------------------------------------------------------ alegerea contului


class Picker:
    """Fereastra mică cu conturile; Enter / dublu clic alege, Esc renunță."""

    def __init__(self, root, kind, hwnd, title, exe, items, matched):
        self.root, self.kind, self.hwnd = root, kind, hwnd
        self.items, self.shown = items, items
        w = self.w = tk.Toplevel(root)
        w.title("Notițe – cod 2FA" if kind == "totp" else "Notițe – completează")
        w.attributes("-topmost", True)
        w.configure(bg="#F4F1EA")
        w.resizable(False, False)
        what = title or exe or "fereastra activă"
        tk.Label(
            w,
            text=("Codul 2FA pentru: " if kind == "totp" else "Completez în: ") + what[:60],
            bg="#F4F1EA", fg="#3F8F6B", font=("Segoe UI", 10, "bold"), anchor="w",
        ).pack(fill="x", padx=12, pady=(10, 2))
        if not matched:
            tk.Label(w, text="Niciun cont recunoscut după fereastră: caută-l.",
                     bg="#F4F1EA", fg="#5E6559", font=("Segoe UI", 9), anchor="w").pack(fill="x", padx=12)
        self.q = tk.Entry(w, font=("Segoe UI", 11), relief="solid", bd=1)
        self.q.pack(fill="x", padx=12, pady=6)
        box = tk.Frame(w, bg="#F4F1EA")
        box.pack(fill="both", padx=12, pady=(0, 6))
        self.lb = tk.Listbox(box, font=("Segoe UI", 11), height=min(14, max(3, len(items))),
                             width=48, activestyle="none", relief="solid", bd=1,
                             selectbackground="#3F8F6B", selectforeground="white")
        sb = tk.Scrollbar(box, orient="vertical", command=self.lb.yview)
        self.lb.configure(yscrollcommand=sb.set)
        self.lb.pack(side="left", fill="both", expand=True)
        sb.pack(side="right", fill="y")
        # rotița mouse-ului derulează lista oriunde ar fi cursorul în fereastră
        w.bind_all("<MouseWheel>", self.wheel)
        tk.Label(w, text="Enter = alege   ·   Esc = renunță", bg="#F4F1EA", fg="#5E6559",
                 font=("Segoe UI", 8)).pack(pady=(0, 8))
        self.fill_list()
        self.q.bind("<KeyRelease>", self.on_search)
        for wid in (self.q, self.lb):
            wid.bind("<Return>", self.choose)
            wid.bind("<Escape>", lambda e: self.close())
            wid.bind("<Down>", self.move)
            wid.bind("<Up>", self.move)
        self.lb.bind("<Double-Button-1>", self.choose)
        w.protocol("WM_DELETE_WINDOW", self.close)
        place_over(w, hwnd)
        w.lift()
        # fereastra devine ACTIVĂ (altfel rotița și tastele merg la MEGA)
        w.update()
        focus(user32.GetAncestor(w.winfo_id(), 2) or w.winfo_id())
        w.focus_force()
        self.q.focus_set()

    def label(self, it):
        user = it.get("username") or ""
        return f"{it.get('title') or 'Fără nume'}" + (f"  —  {user}" if user else "")

    def fill_list(self):
        self.lb.delete(0, "end")
        for it in self.shown:
            self.lb.insert("end", self.label(it))
        if self.shown:
            self.lb.selection_set(0)

    def on_search(self, e):
        if e.keysym in ("Up", "Down", "Return", "Escape"):
            return
        q = self.q.get().strip().lower()
        self.shown = [i for i in self.items if q in self.label(i).lower()] if q else self.items
        self.fill_list()

    def move(self, e):
        sel = self.lb.curselection()
        i = sel[0] if sel else 0
        i = min(len(self.shown) - 1, i + 1) if e.keysym == "Down" else max(0, i - 1)
        self.lb.selection_clear(0, "end")
        self.lb.selection_set(i)
        self.lb.see(i)
        return "break"

    def wheel(self, e):
        try:
            self.lb.yview_scroll(-1 if e.delta > 0 else 1, "units")
        except tk.TclError:
            pass
        return "break"

    def close(self):
        try:
            self.w.unbind_all("<MouseWheel>")
            self.w.destroy()
        except tk.TclError:
            pass

    def choose(self, _e=None):
        sel = self.lb.curselection()
        if not sel or not self.shown:
            return
        it = self.shown[sel[0]]
        self.close()
        self.root.update()
        threading.Thread(target=self.fill, args=(it,), daemon=True).start()

    def fill(self, it):
        r = ask({"type": "totp" if self.kind == "totp" else "creds", "id": it["id"]})
        if not r or r.get("error"):
            log(f"fără date pentru cont ({(r or {}).get('error', 'fără răspuns')})")
            return
        if not focus(self.hwnd):
            log("fereastra țintă nu a putut fi readusă în față; nu scriu nimic")
            return
        time.sleep(0.15)
        release_modifiers()
        if self.kind == "totp":
            type_text(r.get("code", ""))
        else:
            if r.get("username"):
                type_text(r["username"])
                tab()
                time.sleep(0.05)
            type_text(r.get("password", ""))
        log(f"completat ({self.kind}) în fereastra țintă")


def place_over(w, hwnd):
    """LÂNGĂ fereastra țintă (ex. MEGA), ca să nu-i acopere căsuțele:
    în dreapta ei dacă e loc, altfel în stânga, altfel în colțul ecranului;
    mereu întreagă pe ecran."""
    w.update_idletasks()
    ww, wh = w.winfo_reqwidth(), w.winfo_reqheight()
    sw, sh = w.winfo_screenwidth(), w.winfo_screenheight()
    r = wt.RECT()
    if hwnd and user32.GetWindowRect(hwnd, ctypes.byref(r)) and r.right > r.left:
        y = r.top
        if r.right + 12 + ww <= sw:
            x = r.right + 12
        elif r.left - 12 - ww >= 0:
            x = r.left - 12 - ww
        else:
            x, y = sw - ww - 8, sh - wh - 48  # colțul din dreapta-jos
    else:
        x, y = (sw - ww) // 2, (sh - wh) // 2
    x = max(8, min(x, sw - ww - 8))
    y = max(8, min(y, sh - wh - 48))  # deasupra barei de activități
    w.geometry(f"+{x}+{y}")


def message(root, text):
    w = tk.Toplevel(root)
    w.title("Notițe")
    w.attributes("-topmost", True)
    w.configure(bg="#F4F1EA")
    tk.Label(w, text=text, bg="#F4F1EA", font=("Segoe UI", 10), wraplength=360,
             justify="left").pack(padx=16, pady=14)
    tk.Button(w, text="OK", command=w.destroy, width=10).pack(pady=(0, 12))
    place_over(w, user32.GetForegroundWindow())
    w.focus_force()
    w.after(8000, lambda: w.winfo_exists() and w.destroy())


def main():
    # clar pe ecranele cu mărire (ex. 175%) și coordonate ca ale ferestrelor
    try:
        ctypes.windll.shcore.SetProcessDpiAwareness(2)
    except (AttributeError, OSError):
        try:
            user32.SetProcessDPIAware()
        except (AttributeError, OSError):
            pass
    log("pornit")
    threading.Thread(target=_reader, daemon=True).start()
    threading.Thread(target=_hotkeys, daemon=True).start()
    root = tk.Tk()
    root.withdraw()
    busy = [False]

    def poll():
        try:
            kind, hwnd, title, exe = events.get_nowait()
        except queue.Empty:
            root.after(80, poll)
            return

        def work():
            r = ask({"type": "find", "kind": kind, "title": title, "exe": exe})
            root.after(0, lambda: show(r))

        def show(r):
            busy[0] = False
            if r is None:
                message(root, "Extensia Notițe nu răspunde. Deschide Chrome cu extensia Notițe încărcată.")
            elif r.get("locked"):
                message(root, "Notițe e blocat. Deschide iconița extensiei din browser și deblochează-l, apoi apasă din nou combinația.")
            elif not r.get("items"):
                message(root, "Niciun cont cu cod 2FA în Notițe." if kind == "totp" else "Niciun cont în Notițe.")
            else:
                Picker(root, kind, hwnd, title, exe, r["items"], r.get("matched", False))

        if not busy[0]:
            busy[0] = True
            threading.Thread(target=work, daemon=True).start()
        root.after(80, poll)

    root.after(80, poll)
    root.mainloop()


if __name__ == "__main__":
    main()
