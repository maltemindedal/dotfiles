"""Move an installer backup without replacing or entering a destination."""
import ctypes
import os
import sys


def main(args):
    libc = ctypes.CDLL(None, use_errno=True)
    path = ctypes.c_char_p
    if sys.platform == "darwin":
        rename = libc.renamex_np
        rename.argtypes = (path, path, ctypes.c_uint)
    elif sys.platform == "linux":
        rename = libc.renameat2
        rename.argtypes = (ctypes.c_int, path, ctypes.c_int, path, ctypes.c_uint)
    else:
        sys.exit("Exclusive backup moves require macOS or Linux.")
    rename.restype = ctypes.c_int
    if args == ["--check"]:
        return

    source, target = map(os.fsencode, args)
    if sys.platform == "darwin":
        result = rename(source, target, 0x04)  # RENAME_EXCL
    else:
        at_fdcwd = -100
        result = rename(at_fdcwd, source, at_fdcwd, target, 1)  # RENAME_NOREPLACE
    if result != 0:
        sys.exit(os.strerror(ctypes.get_errno()))


if __name__ == "__main__":
    try:
        main(sys.argv[1:])
    except AttributeError:
        sys.exit("Exclusive rename is unavailable on this system.")
