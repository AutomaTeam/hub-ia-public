"""Short-lived OpenCL command ranker. Only fixed code reaches the compiler."""
import ctypes as ct
from contextlib import ExitStack
from pathlib import Path
import os

P = ct.c_void_p
I = ct.c_int
U = ct.c_uint
S = ct.c_size_t
R = ct.byref
STRIDE = 64
SOURCE = b"""
// One work item per candidate. Max length 63 normalized ASCII characters.
__kernel void distances(__global const uchar *rows, __global uchar *scores) {
    size_t i = get_global_id(0);
    __global const uchar *a = rows;
    __global const uchar *b = rows + (i + 1) * 64;
    int m = a[0], n = b[0];
    uchar prev[64];
    for (int j = 0; j <= n; ++j) prev[j] = j;
    for (int k = 1; k <= m; ++k) {
        int diag = prev[0];
        prev[0] = k;
        for (int j = 1; j <= n; ++j) {
            int old = prev[j];
            prev[j] = min(1 + min(old, (int)prev[j-1]), diag + (a[k] != b[j]));
            diag = old;
        }
    }
    scores[i] = prev[n];
}
"""

def check(status):
    if status:
        raise OSError("OpenCL " + str(status))

def distances(query, candidates):
    if not candidates or len(candidates) > 16000:
        raise ValueError("Invalid catalogue")
    def pack(row):
        if not 0 < len(row) < STRIDE:
            raise ValueError("Invalid input length")
        return (bytes([len(row)]) + row.encode("ascii")).ljust(STRIDE, b"\0")
    data = b"".join(pack(row) for row in [query, *candidates])
    cl = ct.WinDLL(str(Path(os.environ["SystemRoot"]) / "System32/OpenCL.dll"))
    def call(name, *args, restype=I):
        fn = getattr(cl, "cl" + name)
        fn.restype = restype
        return fn(*args)
    platforms = (P * 8)()
    count = U()
    check(call("GetPlatformIDs", 8, platforms, R(count)))
    device = P()
    for platform in platforms[:count.value]:
        if not call("GetDeviceIDs", P(platform), ct.c_ulonglong(4), 1, R(device), None):
            break
    else:
        raise OSError("No OpenCL GPU")
    name = ct.create_string_buffer(256)
    check(call("GetDeviceInfo", device, 0x102B, S(len(name)), name, None))
    with ExitStack() as cleanup:
        def make(kind, *args, release=None):
            error = I()
            handle = P(call("Create" + kind, *args, R(error), restype=P))
            check(error.value)
            if not handle:
                raise OSError("OpenCL " + kind)
            cleanup.callback(call, "Release" + (release or kind), handle)
            return handle
        context = make("Context", None, 1, R(device), None, None)
        queue = make("CommandQueue", context, device, ct.c_ulonglong(0))
        program = make("ProgramWithSource", context, 1, R(ct.c_char_p(SOURCE)), None, release="Program")
        check(call("BuildProgram", program, 1, R(device), None, None, None))
        kernel = make("Kernel", program, b"distances")
        src = make("Buffer", context, ct.c_ulonglong(36), S(len(data)), data, release="MemObject")
        dst = make("Buffer", context, ct.c_ulonglong(2), S(len(candidates)), None, release="MemObject")
        for i, buf in enumerate((src, dst)):
            check(call("SetKernelArg", kernel, i, S(ct.sizeof(P)), R(buf)))
        scores = ct.create_string_buffer(len(candidates))
        check(call("EnqueueNDRangeKernel", queue, kernel, 1, None, R(S(len(candidates))), None, 0, None, None))
        check(call("EnqueueReadBuffer", queue, dst, 1, S(0), S(len(scores)), scores, 0, None, None))
    return name.value.decode("utf-8", "replace"), scores.raw

def rank(text, catalogue):
    rows = list(catalogue)
    gpu, scores = distances(text, rows)
    minima = {}
    for row, cost in zip(rows, scores):
        key = catalogue[row]
        minima[key] = min(minima.get(key, 255), cost)
    ranked = sorted((cost, key) for key, cost in minima.items())
    best, action = ranked[0]
    # One typo per eight characters, at most two. Avoid ambiguous corrections.
    if best > min(2, len(text) // 8) or (best and len(ranked)>1 and ranked[1][0] <= best + 1):
        action = None
    return gpu, action, best


if __name__ == "__main__":
    import json
    import sys
    query, catalogue = json.load(sys.stdin)
    print(json.dumps(rank(query, catalogue)))
