// [fork: runas-other-user] 补丁自检：server 单实例互斥体按用户区分后，同会话里其他用户（runas）的
// server 不再挡住本用户，同一用户的单实例约束不变。只依赖补丁头文件，sync.ps1 在变基后编译运行。
//   g++ -std=c++17 -DUNICODE -D_UNICODE -Ishared/include fork/verify_runas_patch.cc -ladvapi32
#include <cxxime/server_launcher.h>

#include <sddl.h>

#include <cstdio>
#include <string>

namespace {

int failures = 0;

void check(bool ok, const char* what) {
    std::printf("[%s] %s\n", ok ? "PASS" : "FAIL", what);
    if (!ok) ++failures;
}

// 以只授予 SYSTEM 的 DACL 创建并持有命名互斥体，模拟“另一个用户的 server 持有它”：
// 本用户再 CreateMutexW / OpenMutexW 会得到 ERROR_ACCESS_DENIED，与真实跨用户时一致。
HANDLE hold_as_other_user(const wchar_t* name) {
    SECURITY_ATTRIBUTES sa = {sizeof(sa), nullptr, FALSE};
    if (!ConvertStringSecurityDescriptorToSecurityDescriptorW(L"D:(A;;GA;;;SY)", SDDL_REVISION_1,
                                                              &sa.lpSecurityDescriptor, nullptr)) {
        return nullptr;
    }
    HANDLE mutex = CreateMutexW(&sa, TRUE, name);
    LocalFree(sa.lpSecurityDescriptor);
    return mutex;
}

// 与上游 server_launcher.cc 的 mutex_exists() 同一判定：打得开或拒绝访问都算已存在。
bool mutex_exists(const wchar_t* name) {
    HANDLE mutex = OpenMutexW(SYNCHRONIZE, FALSE, name);
    if (mutex) CloseHandle(mutex);
    return mutex || GetLastError() == ERROR_ACCESS_DENIED;
}

}  // namespace

int main() {
    // 上游各使用处的写法：直接当 LPCWSTR 传给 Win32 API。
    const wchar_t* mine = cxxime::kServerInstanceMutex;
    std::printf("mutex name length=%zu\n", std::wstring(mine).size());
    std::wstring copied = cxxime::kServerInstanceMutex;  // server/src/main.cc 的写法（1.9.3 起），转换少一个就编不过
    check(copied == mine, "copies into std::wstring");
    check(std::wstring(mine).rfind(L"Local\\ZhiyiIME.Server.", 0) == 0 &&
              std::wstring(mine).size() > 22,
          "name = Local\\ZhiyiIME.Server.<user>");
    check(std::wstring(mine) != L"Local\\ZhiyiIME.Server.zhiyi-verify-other",
          "current user differs from the simulated other user");

    // 同会话里另一个用户：打了补丁的 server（新名字）和上游 server（旧名字）都在运行。
    HANDLE other_new = hold_as_other_user(L"Local\\ZhiyiIME.Server.zhiyi-verify-other");
    HANDLE other_old = hold_as_other_user(L"Local\\ZhiyiIME.Server");
    check(other_new && other_old, "simulated other-user mutexes created");

    // 复现原问题：上游名字被其他用户占住时 CreateMutexW 拒绝访问，上游 server 直接退出。
    SetLastError(0);
    HANDLE upstream_try = CreateMutexW(nullptr, TRUE, L"Local\\ZhiyiIME.Server");
    check(!upstream_try && GetLastError() == ERROR_ACCESS_DENIED,
          "upstream name: blocked by the other user's server (the original bug)");

    // 补丁后：输入法按需拉起的检查认为本用户 server 未运行，server 能拿到自己的互斥体。
    // 本用户已装了补丁版、它的 server 正在运行时，这个名字已被它持有，这两项测不了，跳过；
    // 后两项（同一用户的第二个 server 被挡住）照测。
    HANDLE first = nullptr;
    if (mutex_exists(cxxime::kServerInstanceMutex)) {
        std::printf("[SKIP] this user's server is running: the two checks below need it stopped\n");
    } else {
        check(true, "patched: on-demand launch sees no server of this user");
        SetLastError(0);
        first = CreateMutexW(nullptr, TRUE, cxxime::kServerInstanceMutex);
        check(first && GetLastError() != ERROR_ALREADY_EXISTS, "patched: this user's server starts");
    }

    // 同一用户的第二个 server 仍被挡住。
    check(mutex_exists(cxxime::kServerInstanceMutex),
          "patched: on-demand launch skipped once this user's server runs");
    HANDLE second = CreateMutexW(nullptr, TRUE, cxxime::kServerInstanceMutex);
    check(second && GetLastError() == ERROR_ALREADY_EXISTS,
          "patched: a second server of the same user exits");

    std::printf("failures=%d\n", failures);
    return failures;
}
