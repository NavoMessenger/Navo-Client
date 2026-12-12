"""Run an account-free probe under the Windows debugger; capture fatal stacks.

Usage: python tool/windows_native_debug.py path/to/navo.exe output_directory
The output includes native process logs and symbol names, without a memory dump.
"""
import ctypes as c
from ctypes import wintypes as w
import os
from pathlib import Path
import shutil
import struct
import subprocess
import sys
import winreg


class ExceptionRecord(c.Structure):
    _fields_ = [('code', w.DWORD), ('flags', w.DWORD), ('record', c.c_void_p),
                ('address', c.c_void_p), ('count', w.DWORD), ('info', c.c_size_t * 15)]


class ExceptionInfo(c.Structure):
    _fields_ = [('record', ExceptionRecord), ('first_chance', w.DWORD)]


class EventUnion(c.Union):
    _fields_ = [('exception', ExceptionInfo), ('raw', c.c_byte * 176)]


class DebugEvent(c.Structure):
    _fields_ = [('code', w.DWORD), ('pid', w.DWORD), ('tid', w.DWORD), ('data', EventUnion)]


def main():
    exe = Path(sys.argv[1]).resolve()
    output = Path(sys.argv[2]).resolve()
    output.mkdir(parents=True, exist_ok=True)
    kernel = c.WinDLL('kernel32', use_last_error=True)
    dbg_path = os.environ.get('NAVO_DBGHELP', 'dbghelp.dll')
    if dbg_path == 'dbghelp.dll':
        try:
            with winreg.OpenKey(winreg.HKEY_LOCAL_MACHINE,
                                r'SOFTWARE\Microsoft\Windows Kits\Installed Roots') as key:
                sdk = Path(winreg.QueryValueEx(key, 'KitsRoot10')[0])
                if (sdk / 'Debuggers/x64/dbghelp.dll').is_file():
                    dbg_path = str(sdk / 'Debuggers/x64/dbghelp.dll')
        except OSError:
            pass
    dbg = c.WinDLL(dbg_path, use_last_error=True)
    kernel.WaitForDebugEvent.argtypes = [c.POINTER(DebugEvent), w.DWORD]
    kernel.ContinueDebugEvent.argtypes = [w.DWORD, w.DWORD, w.DWORD]
    kernel.OpenThread.argtypes = [w.DWORD, w.BOOL, w.DWORD]
    kernel.OpenThread.restype = w.HANDLE
    kernel.GetThreadContext.argtypes = [w.HANDLE, c.c_void_p]
    kernel.CloseHandle.argtypes = [w.HANDLE]
    dbg.SymInitialize.argtypes = [w.HANDLE, c.c_char_p, w.BOOL]
    dbg.SymFromAddr.argtypes = [w.HANDLE, c.c_uint64, c.POINTER(c.c_uint64), c.c_void_p]
    dbg.StackWalk64.argtypes = [w.DWORD, w.HANDLE, w.HANDLE, c.c_void_p,
                               c.c_void_p, c.c_void_p, c.c_void_p, c.c_void_p, c.c_void_p]
    env = dict(os.environ, NAVO_AUX_PROBE_REPORT=str(output / 'report.jsonl'))
    with open(output / 'native.log', 'w', encoding='utf-8') as log:
        proc = subprocess.Popen([str(exe)], cwd=exe.parent, env=env, stdout=log,
                                stderr=log, creationflags=0x2 | 0x08000000)
        process = w.HANDLE(int(proc._handle))
        symbols_ready = False
        while True:
            event = DebugEvent()
            if not kernel.WaitForDebugEvent(c.byref(event), 1000):
                continue
            status = 0x10002  # DBG_CONTINUE
            if event.code == 1:
                exception = event.data.exception
                code = exception.record.code
                if code != 0x80000003:  # loader breakpoint
                    status = 0x80010001  # DBG_EXCEPTION_NOT_HANDLED
                if not exception.first_chance:
                    if not symbols_ready:
                        flutter = shutil.which('flutter')
                        search = str(exe.parent)
                        if flutter:
                            engine = Path(flutter).resolve().parent.parent / 'bin/cache/artifacts/engine/windows-x64-release'
                            search += f';{engine}'
                        repo = Path(__file__).resolve().parent.parent
                        pin = repo / 'windows/flutter_sdk.version'
                        if pin.is_file():
                            version = pin.read_text().strip()
                            engine = repo / f'.tdlib-build/flutter-windows-{version}/bin/cache/artifacts/engine/windows-x64-release'
                            search += f';{engine}'
                        dbg.SymInitialize(process, search.encode(), True)
                        symbols_ready = True
                    lines = [f'Exception 0x{code:08x} at 0x{exception.record.address:x} thread={event.tid}']
                    thread = kernel.OpenThread(0x1FFFFF, False, event.tid)
                    storage = c.create_string_buffer(1250)
                    address = (c.addressof(storage) + 15) & ~15
                    context = (c.c_byte * 1232).from_address(address)
                    struct.pack_into('<I', context, 48, 0x10001F)
                    if kernel.GetThreadContext(thread, address):
                        pc, sp, bp = (struct.unpack_from('<Q', context, offset)[0] for offset in (248, 152, 160))
                        frame = c.create_string_buffer(1024)
                        for offset, value in ((0, pc), (32, bp), (48, sp)):
                            struct.pack_into('<Q', frame, offset, value)
                            struct.pack_into('<I', frame, offset + 12, 3)
                        for _ in range(60):
                            pc = struct.unpack_from('<Q', frame, 0)[0]
                            if not pc: break
                            symbol = c.create_string_buffer(2096)
                            struct.pack_into('<I', symbol, 0, 88)
                            struct.pack_into('<I', symbol, 80, 2000)
                            displacement = c.c_uint64()
                            name = '?'
                            if dbg.SymFromAddr(process, pc, c.byref(displacement), symbol):
                                name = symbol.raw[84:].split(b'\0')[0].decode(errors='replace')
                            lines.append(f'0x{pc:x} {name}+0x{displacement.value:x}')
                            if not dbg.StackWalk64(0x8664, process, thread, frame, address, None,
                                                   c.cast(dbg.SymFunctionTableAccess64, c.c_void_p),
                                                   c.cast(dbg.SymGetModuleBase64, c.c_void_p), None):
                                break
                    kernel.CloseHandle(thread)
                    (output / 'stack.txt').write_text('\n'.join(lines), encoding='utf-8')
                    print('\n'.join(lines), flush=True)
            if event.code == 5:
                kernel.ContinueDebugEvent(event.pid, event.tid, status)
                break
            kernel.ContinueDebugEvent(event.pid, event.tid, status)
        proc.wait()
        print(f'Exit: {proc.returncode}', flush=True)
        return proc.returncode


if __name__ == '__main__':
    sys.exit(main())
