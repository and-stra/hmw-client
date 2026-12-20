# Send a line to the console of another process (zonetool_iw5.exe) with WriteConsoleInput.
# Python + ctypes (PowerShell crashed with 0xC0000005 doing this). The console buffers are
# opened as CONIN$/CONOUT$ after AttachConsole: GetStdHandle returns the *inherited* handles.
#   python zt-input.py <pid> "dumpzone mp_dome H1" [tail-lines] [out-file]
#   python zt-input.py <pid> - 40 <out-file>      # read only
import ctypes, sys
from ctypes import wintypes

k32 = ctypes.WinDLL('kernel32', use_last_error=True)

class KEY_EVENT_RECORD(ctypes.Structure):
    _fields_ = [('bKeyDown', wintypes.BOOL), ('wRepeatCount', wintypes.WORD),
                ('wVirtualKeyCode', wintypes.WORD), ('wVirtualScanCode', wintypes.WORD),
                ('UnicodeChar', wintypes.WCHAR), ('dwControlKeyState', wintypes.DWORD)]

class INPUT_RECORD(ctypes.Structure):
    class _U(ctypes.Union):
        _fields_ = [('KeyEvent', KEY_EVENT_RECORD)]
    _anonymous_ = ('u',)
    _fields_ = [('EventType', wintypes.WORD), ('u', _U)]

class COORD(ctypes.Structure):
    _fields_ = [('X', ctypes.c_short), ('Y', ctypes.c_short)]

class SMALL_RECT(ctypes.Structure):
    _fields_ = [('Left', ctypes.c_short), ('Top', ctypes.c_short),
                ('Right', ctypes.c_short), ('Bottom', ctypes.c_short)]

class CSBI(ctypes.Structure):
    _fields_ = [('dwSize', COORD), ('dwCursorPosition', COORD), ('wAttributes', wintypes.WORD),
                ('srWindow', SMALL_RECT), ('dwMaximumWindowSize', COORD)]

k32.AttachConsole.argtypes = [wintypes.DWORD]
k32.AttachConsole.restype = wintypes.BOOL
k32.CreateFileW.argtypes = [wintypes.LPCWSTR, wintypes.DWORD, wintypes.DWORD, wintypes.LPVOID,
                            wintypes.DWORD, wintypes.DWORD, wintypes.HANDLE]
k32.CreateFileW.restype = wintypes.HANDLE
k32.WriteConsoleInputW.argtypes = [wintypes.HANDLE, ctypes.POINTER(INPUT_RECORD), wintypes.DWORD, ctypes.POINTER(wintypes.DWORD)]
k32.ReadConsoleOutputCharacterW.argtypes = [wintypes.HANDLE, wintypes.LPWSTR, wintypes.DWORD, COORD, ctypes.POINTER(wintypes.DWORD)]
k32.GetConsoleScreenBufferInfo.argtypes = [wintypes.HANDLE, ctypes.POINTER(CSBI)]

GENERIC_READ, GENERIC_WRITE = 0x80000000, 0x40000000
FILE_SHARE_READ, FILE_SHARE_WRITE = 1, 2
OPEN_EXISTING = 3
INVALID_HANDLE = wintypes.HANDLE(-1).value

pid = int(sys.argv[1])
text = sys.argv[2]
tail = int(sys.argv[3]) if len(sys.argv) > 3 else 0
out = sys.argv[4] if len(sys.argv) > 4 else r'F:\hmw-workspace\tmp\evening2a\zt-input.out.txt'

lines = []
k32.FreeConsole()
if not k32.AttachConsole(pid):
    lines.append('attach failed %d' % ctypes.get_last_error())
    open(out, 'w', encoding='utf-8').write('\n'.join(lines))
    sys.exit(1)

hIn = k32.CreateFileW('CONIN$', GENERIC_READ | GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE, None, OPEN_EXISTING, 0, None)
hOut = k32.CreateFileW('CONOUT$', GENERIC_READ | GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE, None, OPEN_EXISTING, 0, None)
lines.append('attached handles in=%s out=%s' % (hIn, hOut))

if text != '-':
    text = text + '\r'
    arr = (INPUT_RECORD * len(text))()
    for i, ch in enumerate(text):
        arr[i].EventType = 1
        arr[i].KeyEvent.bKeyDown = True
        arr[i].KeyEvent.wRepeatCount = 1
        arr[i].KeyEvent.UnicodeChar = ch
        if ch == '\r':
            arr[i].KeyEvent.wVirtualKeyCode = 13
    written = wintypes.DWORD(0)
    ok = k32.WriteConsoleInputW(hIn, arr, len(text), ctypes.byref(written))
    lines.append('write ok=%s written=%d err=%d' % (ok, written.value, ctypes.get_last_error()))

if tail > 0:
    info = CSBI()
    ok = k32.GetConsoleScreenBufferInfo(hOut, ctypes.byref(info))
    if not ok:
        lines.append('bufinfo failed err=%d' % ctypes.get_last_error())
    else:
        lines.append('buffer %dx%d cursor %d' % (info.dwSize.X, info.dwSize.Y, info.dwCursorPosition.Y))
        first = max(0, info.dwCursorPosition.Y - tail + 1)
        buf = ctypes.create_unicode_buffer(300)
        for y in range(first, info.dwCursorPosition.Y + 1):
            nread = wintypes.DWORD(0)
            okr = k32.ReadConsoleOutputCharacterW(hOut, buf, 300, COORD(0, y), ctypes.byref(nread))
            if not okr:
                lines.append('read failed at %d err=%d' % (y, ctypes.get_last_error()))
                break
            lines.append(buf.value[:nread.value].rstrip())
k32.FreeConsole()
open(out, 'w', encoding='utf-8').write('\n'.join(lines))
