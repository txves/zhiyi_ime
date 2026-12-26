// Copyright (c) 2026 Zhiyi IME Contributors. GPL-3.0-only.

#ifndef CXXIME_SERVER_LAUNCHER_H_
#define CXXIME_SERVER_LAUNCHER_H_

#include <string>

#include <windows.h>

namespace cxxime {

// [fork: runas-other-user] 单实例互斥体，名字为 Local\ZhiyiIME.Server.<用户名>（上游为
// Local\ZhiyiIME.Server，只按会话区分）。由正在运行的 zhiyi-server 持有：同一用户、同一会话里
// 第二个 server 立即退出；runas 以其他用户运行的程序与本用户同处一个会话，它的 server 不再被
// 本用户的占住（反之亦然）。用户名与管道名（pipe_names.h：\\.\pipe\<用户名>\...）取法一致，
// 每个用户只连接自己的 server，不新增跨用户通道。
// 仍以常量 kServerInstanceMutex 的形式提供，用到时隐式转换为 const wchar_t*，上游各使用处无需改动。
struct ServerInstanceMutexName {
    operator const wchar_t*() const {
        // 首次使用时求值并缓存（进程的用户不变）；取不到用户名时退回上游的会话级名字。
        static const std::wstring name = [] {
            std::wstring result = L"Local\\ZhiyiIME.Server";
            wchar_t user[257] = {};  // UNLEN + 1
            DWORD length = 257;
            if (GetUserNameW(user, &length)) result += std::wstring(L".") + user;
            return result;
        }();
        return name.c_str();
    }
    // 上游 main.cc 写 std::wstring x = kServerInstanceMutex：从类类型要连转两次，没有这个转换编不过
    operator std::wstring() const { return static_cast<const wchar_t*>(*this); }
};
inline constexpr ServerInstanceMutexName kServerInstanceMutex{};

// Starts the installed zhiyi-server.exe when the input method is switched to and the server is
// not running (startup.autostart off, or the server was exited from the taskbar menu). Skipped
// while the installer runs, and in sandboxed (AppContainer) or elevated programs: a server
// started there could not serve the other programs. Returns whether a server was started.
bool start_server_on_demand();

} // namespace cxxime

#endif // CXXIME_SERVER_LAUNCHER_H_
