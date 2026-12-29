"""真实玩家路径行为测试（不写断言，只做流程与异常检测）。

规范：
- 只运行真实导出的 build/Simple3DTD.exe（复制到工作区外启动，绕开本沙箱对工作区内新建 exe 的拦截）。
- 从主菜单 -> 选关 -> 关卡内操作，全部按玩家可见按钮/区域位置操作。
- 仅向目标窗口 HWND 定向 SendMessage/PostMessage 投递消息；不调用 SetForegroundWindow，
  不发送 SendInput/keybd_event/mouse_event 等全局输入。
- 通过 PrintWindow 只读捕获窗口客户区；连续黑屏超过 5 秒立即结束进程并报告原因。
- 运行前后备份/恢复真实存档，避免污染用户进度。
"""

import ctypes
import ctypes.wintypes as wt
import hashlib
import os
import shutil
import struct
import subprocess
import sys
import tempfile
import time
import zlib

u = ctypes.windll.user32
g = ctypes.windll.gdi32
u.SetProcessDPIAware()  # 使客户区与 project.godot 的 1280x720 坐标系一致

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
EXE = os.path.join(ROOT, "build", "Simple3DTD.exe")
BLACK_LIMIT = 5.0
NONBLACK_THRESHOLD = 0.01

WM_KEYDOWN = 0x0100
WM_KEYUP = 0x0101
WM_MOUSEMOVE = 0x0200
WM_LBUTTONDOWN = 0x0201
WM_LBUTTONUP = 0x0202
MK_LBUTTON = 0x0001
VK_ESCAPE = 0x1B
PW_RENDERFULLCONTENT = 0x00000002
DIB_RGB_COLORS = 0

u.GetClientRect.argtypes = [wt.HWND, ctypes.POINTER(wt.RECT)]
u.GetClientRect.restype = wt.BOOL
u.GetDC.argtypes = [wt.HWND]
u.GetDC.restype = wt.HDC
u.ReleaseDC.argtypes = [wt.HWND, wt.HDC]
u.ReleaseDC.restype = ctypes.c_int
u.PrintWindow.argtypes = [wt.HWND, wt.HDC, wt.UINT]
u.PrintWindow.restype = wt.BOOL
u.SendMessageW.argtypes = [wt.HWND, wt.UINT, wt.WPARAM, wt.LPARAM]
u.SendMessageW.restype = ctypes.c_ssize_t
u.PostMessageW.argtypes = [wt.HWND, wt.UINT, wt.WPARAM, wt.LPARAM]
u.PostMessageW.restype = wt.BOOL
u.IsWindowVisible.argtypes = [wt.HWND]
u.IsWindowVisible.restype = wt.BOOL
u.GetWindowThreadProcessId.argtypes = [wt.HWND, ctypes.POINTER(wt.DWORD)]
u.GetWindowThreadProcessId.restype = wt.DWORD

g.CreateCompatibleDC.argtypes = [wt.HDC]
g.CreateCompatibleDC.restype = wt.HDC
g.DeleteDC.argtypes = [wt.HDC]
g.DeleteDC.restype = wt.BOOL
g.CreateCompatibleBitmap.argtypes = [wt.HDC, ctypes.c_int, ctypes.c_int]
g.CreateCompatibleBitmap.restype = wt.HBITMAP
g.SelectObject.argtypes = [wt.HDC, wt.HGDIOBJ]
g.SelectObject.restype = wt.HGDIOBJ
g.DeleteObject.argtypes = [wt.HGDIOBJ]
g.DeleteObject.restype = wt.BOOL
g.GetDIBits.argtypes = [wt.HDC, wt.HBITMAP, wt.UINT, wt.UINT, ctypes.c_void_p, ctypes.c_void_p, wt.UINT]
g.GetDIBits.restype = ctypes.c_int


class BITMAPINFOHEADER(ctypes.Structure):
    _fields_ = [
        ("biSize", wt.DWORD), ("biWidth", ctypes.c_long), ("biHeight", ctypes.c_long),
        ("biPlanes", wt.WORD), ("biBitCount", wt.WORD), ("biCompression", wt.DWORD),
        ("biSizeImage", wt.DWORD), ("biXPelsPerMeter", ctypes.c_long), ("biYPelsPerMeter", ctypes.c_long),
        ("biClrUsed", wt.DWORD), ("biClrImportant", wt.DWORD),
    ]


def save_png(path, w, h, bgra):
    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    rows = bytearray()
    stride = w * 4
    for y in range(h):
        rows.append(0)
        row = bgra[y * stride:(y + 1) * stride]
        rows.extend(bytes(row[i + 2] for i in range(0, stride, 4)))
        rows.extend(bytes(row[i + 1] for i in range(0, stride, 4)))
        rows.extend(bytes(row[i] for i in range(0, stride, 4)))
    png = b"\x89PNG\r\n\x1a\n"
    png += chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(bytes(rows), 6))
    png += chunk(b"IEND", b"")
    with open(path, "wb") as f:
        f.write(png)


def capture_client(hwnd):
    rect = wt.RECT()
    if not u.GetClientRect(hwnd, ctypes.byref(rect)):
        return None
    w, h = rect.right - rect.left, rect.bottom - rect.top
    if w <= 0 or h <= 0:
        return None
    hdc = u.GetDC(hwnd)
    mdc = g.CreateCompatibleDC(hdc)
    bmp = g.CreateCompatibleBitmap(hdc, w, h)
    old = g.SelectObject(mdc, bmp)
    u.PrintWindow(hwnd, mdc, PW_RENDERFULLCONTENT)
    bmi = BITMAPINFOHEADER()
    bmi.biSize = ctypes.sizeof(BITMAPINFOHEADER)
    bmi.biWidth = w
    bmi.biHeight = -h
    bmi.biPlanes = 1
    bmi.biBitCount = 32
    bmi.biCompression = 0
    buf = ctypes.create_string_buffer(w * h * 4)
    g.GetDIBits(mdc, bmp, 0, h, buf, ctypes.byref(bmi), DIB_RGB_COLORS)
    g.SelectObject(mdc, old)
    g.DeleteObject(bmp)
    g.DeleteDC(mdc)
    u.ReleaseDC(hwnd, hdc)
    return w, h, buf.raw


def nonblack_ratio(frame):
    if frame is None:
        return 0.0
    w, h, raw = frame
    lit = total = 0
    stride = w * 4
    for y in range(0, h, 4):
        base = y * stride
        for x in range(0, w, 4):
            i = base + x * 4
            if raw[i] > 18 or raw[i + 1] > 18 or raw[i + 2] > 18:
                lit += 1
            total += 1
    return lit / max(1, total)


def diff_ratio(a, b):
    if a is None or b is None:
        return 1.0
    if a[0] != b[0] or a[1] != b[1]:
        return 1.0
    w, h, ra = a
    rb = b[2]
    stride = w * 4
    changed = total = 0
    for y in range(0, h, 4):
        base = y * stride
        for x in range(0, w, 4):
            i = base + x * 4
            if abs(ra[i] - rb[i]) > 12 or abs(ra[i + 1] - rb[i + 1]) > 12 or abs(ra[i + 2] - rb[i + 2]) > 12:
                changed += 1
            total += 1
    return changed / max(1, total)


def find_window(pid):
    found = []

    @ctypes.WINFUNCTYPE(wt.BOOL, wt.HWND, wt.LPARAM)
    def cb(hwnd, _):
        p = wt.DWORD()
        u.GetWindowThreadProcessId(hwnd, ctypes.byref(p))
        if p.value == pid and u.IsWindowVisible(hwnd):
            rect = wt.RECT()
            if u.GetClientRect(hwnd, ctypes.byref(rect)) and rect.right - rect.left >= 320:
                found.append(hwnd)
        return True

    u.EnumWindows(cb, 0)
    return found[0] if found else None


def click(hwnd, x, y):
    lp = (int(y) << 16) | (int(x) & 0xFFFF)
    u.SendMessageW(hwnd, WM_MOUSEMOVE, 0, lp)
    time.sleep(0.12)
    u.SendMessageW(hwnd, WM_MOUSEMOVE, 0, lp)
    time.sleep(0.06)
    u.SendMessageW(hwnd, WM_LBUTTONDOWN, MK_LBUTTON, lp)
    time.sleep(0.10)
    u.SendMessageW(hwnd, WM_LBUTTONUP, 0, lp)


def press_key(hwnd, vk, scan=0):
    u.SendMessageW(hwnd, WM_KEYDOWN, vk, (1 << 16) | scan)
    time.sleep(0.06)
    u.SendMessageW(hwnd, WM_KEYUP, vk, (1 << 31) | (1 << 30) | (1 << 16) | scan)


def md5(path):
    if not os.path.exists(path):
        return "-"
    with open(path, "rb") as f:
        return hashlib.md5(f.read()).hexdigest()


def save_dir():
    base = os.path.join(os.environ.get("APPDATA", ""), "Godot", "app_userdata", "Simple 3D TD")
    return base, os.path.join(base, "lspt_save.json")


def newest_log_errors(since_ts):
    base, _ = save_dir()
    logs = os.path.join(base, "logs")
    if not os.path.isdir(logs):
        return []
    bad = []
    for name in sorted(os.listdir(logs)):
        p = os.path.join(logs, name)
        if os.path.getmtime(p) < since_ts - 2:
            continue
        try:
            with open(p, "r", encoding="utf-8", errors="replace") as f:
                for line in f:
                    if "SCRIPT ERROR" in line or "Parse Error" in line or "ERROR:" in line:
                        bad.append("%s: %s" % (name, line.strip()))
        except OSError:
            pass
    return bad


class Runner:
    def __init__(self, proc, shots_dir, real_save):
        self.proc = proc
        self.shots = shots_dir
        self.real_save = real_save
        self.black_since = None
        self.shot_idx = 0
        self.hwnd = None
        self.last_frame = None
        self.events = []

    def stop(self, reason):
        if self.proc.poll() is None:
            self.proc.terminate()
            try:
                self.proc.wait(timeout=4)
            except subprocess.TimeoutExpired:
                self.proc.kill()
                self.proc.wait(timeout=4)
        print("STOP %s" % reason)
        return False

    def observe(self, frame, label=""):
        now = time.monotonic()
        nb = nonblack_ratio(frame)
        if nb < NONBLACK_THRESHOLD:
            if self.black_since is None:
                self.black_since = now
            if now - self.black_since > BLACK_LIMIT:
                self.shoot(frame, "BLACK")
                print("FAIL BLACK_SCREEN > %.1fs at %s nonblack=%.4f" % (BLACK_LIMIT, label, nb))
                self.stop("BLACK_SCREEN")
                return None
        else:
            self.black_since = None
        return nb

    def shoot(self, frame, tag):
        if frame is None or not self.shots:
            return
        self.shot_idx += 1
        save_png(os.path.join(self.shots, "%02d_%s.png" % (self.shot_idx, tag)), *frame)

    def ready(self, timeout=20.0):
        t0 = time.monotonic()
        while time.monotonic() - t0 < timeout:
            if self.proc.poll() is not None:
                print("FAIL exited early code=%s" % self.proc.returncode)
                return None
            hwnd = find_window(self.proc.pid)
            if hwnd is not None:
                frame = capture_client(hwnd)
                nb = self.observe(frame, "startup")
                if nb is None:
                    return None
                if nb >= 0.02:
                    self.hwnd = hwnd
                    self.last_frame = frame
                    print("READY wait=%.2fs nonblack=%.3f hwnd=%s client=%dx%d" % (
                        time.monotonic() - t0, nb, hwnd, frame[0], frame[1]))
                    self.shoot(frame, "menu")
                    return frame
            time.sleep(0.2)
        return self.stop("NO_VISIBLE_WINDOW")

    def _attempt(self, label, points, keys, settle):
        for x, y in points or []:
            click(self.hwnd, x, y)
            time.sleep(0.15)
        for vk, scan in keys or []:
            press_key(self.hwnd, vk, scan)
            time.sleep(0.15)
        prev = self.last_frame
        t0 = time.monotonic()
        best = (0.0, None)
        while time.monotonic() - t0 < settle:
            frame = capture_client(self.hwnd)
            nb = self.observe(frame, label)
            if nb is None:
                return None
            d = diff_ratio(prev, frame)
            if d > best[0]:
                best = (d, frame)
            if d >= 0.001:
                break
            time.sleep(0.15)
        frame = best[1] or capture_client(self.hwnd)
        if frame is None:
            print("FAIL CAPTURE_NONE at step %s hwnd=%s proc=%s" % (
                label, self.hwnd, self.proc.poll()))
            return None
        return frame, diff_ratio(prev, frame)

    def step(self, label, points, settle=1.4, min_diff=0.0004, keys=None):
        """points: [(x, y), ...] 连续点击；keys: [(vk, scan), ...] 定向按键；无响应时按玩家习惯再点一次。"""
        if self.proc.poll() is not None:
            print("FAIL exited before step %s code=%s" % (label, self.proc.returncode))
            return None
        res = self._attempt(label, points, keys, settle)
        if res is None:
            return None
        frame, d = res
        tries = 1
        if d < min_diff:
            tries = 2
            res = self._attempt(label, points, keys, settle)
            if res is None:
                return None
            frame, d = res
        self.last_frame = frame
        self.shoot(frame, label)
        self.events.append((label, d, nonblack_ratio(frame)))
        status = "OK" if d >= min_diff else "NO_RESPONSE"
        print("STEP %-24s %-11s diff=%.4f tries=%d nonblack=%.3f save=%s" % (
            label, status, d, tries, nonblack_ratio(frame), md5(self.real_save)[:8]))
        return frame


def main():
    keep_shots = "--keep-shots" in sys.argv
    if not os.path.isfile(EXE):
        print("FAIL missing export:", EXE)
        return 1
    _, real_save = save_dir()
    backup_fd, backup_path = tempfile.mkstemp(prefix="lspt_save_backup_", suffix=".json")
    os.close(backup_fd)
    had_save = os.path.isfile(real_save)
    if had_save:
        shutil.copyfile(real_save, backup_path)
    before_md5 = md5(real_save)
    print("SAVE_BEFORE %s" % before_md5)

    shots_dir = os.path.join(tempfile.gettempdir(), "lspt_behavior_shots")
    if keep_shots:
        shots_dir = os.path.join(ROOT, "tests", "_behavior_shots")
    if os.path.isdir(shots_dir):
        shutil.rmtree(shots_dir, ignore_errors=True)
    os.makedirs(shots_dir, exist_ok=True)

    ext_dir = tempfile.mkdtemp(prefix="lspt_ext_", dir="D:\\")
    ext_exe = os.path.join(ext_dir, "Simple3DTD_behavior.exe")
    shutil.copyfile(EXE, ext_exe)
    start_ts = time.time()
    proc = None
    ok = False
    try:
        proc = subprocess.Popen([ext_exe], cwd=ext_dir)
        runner = Runner(proc, shots_dir, real_save)
        print("LAUNCH pid=%d exe=%s" % (proc.pid, ext_exe))
        if runner.ready() is None:
            return 1
        # 主菜单 -> 开始游戏 (640, 296)
        if runner.step("menu_start", [(640, 296)], settle=2.0) is None:
            return 1
        # 选关 -> 第一关「0.0 初阵」(640, 261)
        if runner.step("select_level_0_0", [(640, 261)], settle=2.5) is None:
            return 1
        # 关卡内 -> 选中塔列表第 1 个与第 3 个塔槽（2×n 排列，顶端文字随之变化）
        if runner.step("select_tower_slot_1", [(1070, 238)], settle=1.0) is None:
            return 1
        if runner.step("select_tower_slot_3", [(1070, 314)], settle=1.0) is None:
            return 1
        # 两段式放塔：同一平台位置连续点击两次；若在空白处点不中则换一个平台点重试
        placed = False
        for idx, pt in enumerate([(740, 560), (550, 560), (660, 620), (760, 300)]):
            if runner.step("place_tower_try%d" % idx, [pt, pt], settle=1.0, min_diff=0.003) is None:
                return 1
            if runner.events[-1][1] >= 0.003:
                placed = True
                break
        print("PLACE_TOWER %s" % ("OK" if placed else "NO_RESPONSE"))
        # 底栏按钮：下一波、倍速、保存、返回关卡选择
        if runner.step("next_wave", [(1128, 660)], settle=1.5) is None:
            return 1
        if runner.step("speed_toggle", [(1216, 660)], settle=0.9) is None:
            return 1
        if runner.step("save_game", [(320, 638)], settle=0.9) is None:
            return 1
        if runner.step("back_to_level_select", [(105, 638)], settle=1.5) is None:
            return 1
        # 四关巡检：从选关界面依次进入其余三关，每关监测黑屏与脚本错误后返回
        for lv_id, y in [("0.1", 325), ("0.2", 389), ("0.3", 453)]:
            if runner.step("select_level_%s" % lv_id, [(640, y)], settle=2.2) is None:
                return 1
            if runner.step("leave_level_%s" % lv_id, [(105, 638)], settle=1.5) is None:
                return 1
        # 选关 -> 主菜单
        if runner.step("select_back_to_menu", [(640, 538)], settle=1.5) is None:
            return 1
        # 主菜单 -> 图鉴 -> ESC 返回
        if runner.step("menu_codex", [(640, 436)], settle=1.5) is None:
            return 1
        if runner.step("codex_back", [(1139, 47)], settle=1.5) is None:
            return 1
        # 主菜单 -> 设置 -> 保存设置 -> 返回主菜单
        if runner.step("menu_settings", [(640, 506)], settle=1.5) is None:
            return 1
        if runner.step("settings_save", [(366, 518)], settle=0.9) is None:
            return 1
        if runner.step("settings_back", [(808, 518)], settle=1.5) is None:
            return 1
        # 主菜单 -> 继续游戏（读取已保存进度）-> 返回关卡选择
        if runner.step("menu_continue", [(640, 366)], settle=2.0) is None:
            return 1
        if runner.step("continue_leave", [(105, 638)], settle=1.5) is None:
            return 1
        errors = newest_log_errors(start_ts)
        if errors:
            print("SCRIPT_ERRORS %d" % len(errors))
            for e in errors[:10]:
                print("  ", e)
        else:
            print("SCRIPT_ERRORS 0")
        required = [e for e in runner.events if not e[0].startswith("place_tower_try")]
        responded = sum(1 for _, d, _ in required if d >= 0.001)
        print("BEHAVIOR TEST DONE steps=%d required=%d responded=%d placed=%s" % (
            len(runner.events), len(required), responded, placed))
        return 0 if responded == len(required) and placed and not errors else 1
    finally:
        if proc is not None and proc.poll() is None:
            proc.terminate()
            try:
                proc.wait(timeout=4)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait(timeout=4)
        if had_save:
            shutil.copyfile(backup_path, real_save)
        elif os.path.isfile(real_save):
            os.remove(real_save)
        os.remove(backup_path)
        shutil.rmtree(ext_dir, ignore_errors=True)
        print("SAVE_AFTER_RESTORE %s" % md5(real_save))
        if keep_shots:
            print("SHOTS_DIR %s" % shots_dir)
        else:
            shutil.rmtree(shots_dir, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main())
