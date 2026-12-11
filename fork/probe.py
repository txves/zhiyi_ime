# 核对候选：直接连本用户正在运行的 zhiyi-server（命名管道），发按键，打印每一页候选，最后清掉输入。
# 不上屏、不学习、不改文件。协议见 shared/include/cxxime/ipc_protocol.h（IPCRequest / IPCResponse 的偏移）。
# 用法：python fork\probe.py <按键> [翻页数=4] [等模型毫秒=600] [任意第 4 个参数：每键后刷新，模拟真实打字]
#       环境变量 CTX：光标前已有的文字（SET_CONTEXT）。候选后的 * 表示 AI 推荐。
import ctypes, ctypes.wintypes as wt, getpass, os, struct, sys, time

k32 = ctypes.WinDLL("kernel32", use_last_error=True)
k32.CreateFileW.restype = wt.HANDLE
PIPE = rf"\\.\pipe\{getpass.getuser()}\ZhiyiIME"  # pipe_names.h：按用户名区分
REQ_SIZE, MAGIC = 600, 0x43584950                  # sizeof(IPCRequest)、"CXIP"
CAPS = 1 | 2 | 4 | 32 | 64  # 与 TSF 相同：分段选择、分段预编辑、候选刷新（模型整句）、联想、辅助码
CMD = dict(START=1, END=2, KEY=3, CLEAR=6, CONTEXT=30, REFRESH=32)
VK_NEXT = 0x22  # PageDown


def call(h, cmd, session=0, key=0, index=0, query=b""):
    """发一个请求，返回 IPCResponse 的字节（去掉 12 字节的帧头）。"""
    req = bytearray(REQ_SIZE)
    struct.pack_into("<6I", req, 0, CMD[cmd], session, key, 0, index, 0)
    struct.pack_into("<II", req, 24 + 32, 5, 2)  # candidate_ui：本地显示 5 个、Presenter::LOCAL
    req[64:64 + len(query)] = query              # search_query（SET_CONTEXT 的光标前文字）
    struct.pack_into("<Q", req, 576, CAPS)       # client_capabilities
    msg = struct.pack("<IHHI", MAGIC, 1, 12, REQ_SIZE) + bytes(req)
    n, buf = wt.DWORD(), ctypes.create_string_buffer(65536)
    k32.WriteFile(h, msg, len(msg), ctypes.byref(n), None)
    k32.ReadFile(h, buf, 65536, ctypes.byref(n), None)
    return buf.raw[12:n.value]


def text(r, off, cap):
    return r[off:off + cap].split(b"\0", 1)[0].decode("utf-8", "replace")


def show(keys, r):
    count, offset = struct.unpack_from("<II", r, 520)  # candidate_count、candidate_offset
    page, pages = struct.unpack_from("<II", r, 3160)   # page_current、page_total
    rec = struct.unpack_from("<I", r, 3212)[0]         # candidate_recommended_mask
    cands = [text(r, 532 + i * 256, 256) + ("*" if rec >> i & 1 else "") for i in range(count)]
    print(f"{keys} 第{page}/{pages}页 起{offset} [{text(r, 260, 256)}]: " + " | ".join(cands))


def main():
    keys = sys.argv[1]
    pages = int(sys.argv[2]) if len(sys.argv) > 2 else 4
    wait = int(sys.argv[3]) if len(sys.argv) > 3 else 600
    per_key = len(sys.argv) > 4
    h = k32.CreateFileW(PIPE, 0xC0000000, 0, None, 3, 0, None)  # 读写、OPEN_EXISTING
    if h in (None, wt.HANDLE(-1).value):
        sys.exit(f"连不上 {PIPE}（server 没在运行？）：{ctypes.get_last_error()}")
    mode = wt.DWORD(2)  # PIPE_READMODE_MESSAGE
    k32.SetNamedPipeHandleState(h, ctypes.byref(mode), None, None)
    sid = struct.unpack_from("<I", call(h, "START"), 3132)[0]  # 会话号在 highlighted 字段
    refreshed = lambda r: (lambda r2: r2 if struct.unpack_from("<I", r2, 0)[0] == 0 else r)(call(h, "REFRESH", sid))
    try:
        if os.environ.get("CTX"):  # 读到了光标前文字、新输入框
            call(h, "CONTEXT", sid, 0, 1 | 2, os.environ["CTX"].encode("utf-8")[:255])
        r = b""
        for c in keys:
            r = call(h, "KEY", sid, ord(c.upper()))  # 字母键的虚拟键码就是大写 ASCII
            if per_key:
                time.sleep(0.12)
                r = refreshed(r)
        time.sleep(wait / 1000)
        r = refreshed(r)  # 模型整句在按键之后才到
        show(keys, r)
        for _ in range(pages):
            show(keys, call(h, "KEY", sid, VK_NEXT))
    finally:
        call(h, "CLEAR", sid)  # 清掉输入，不上屏
        call(h, "END", sid)
        k32.CloseHandle(h)


if __name__ == "__main__":
    main()
