/* Recover Wine's missing keyboard focus without activating a window or
 * generating input. Run only in the bottle selected by the launcher. */
#define _UNICODE
#include <windows.h>
#include <tlhelp32.h>
#include <wchar.h>

static const WCHAR game_path[] =
    L"C:\\Nexon\\Library\\MabinogiMobile_TW\\appdata\\MabinogiMobile.exe";

/* Hold a handle to the original game for the entire watch. Do not follow a
 * reused PID, a similarly named executable or a second instance. */
static HANDLE find_game(DWORD *pid)
{
    HANDLE snapshot = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
    HANDLE game = NULL;
    PROCESSENTRY32W entry = { .dwSize = sizeof(entry) };
    if (snapshot == INVALID_HANDLE_VALUE) return NULL;
    for (BOOL ok = Process32FirstW(snapshot, &entry); ok; ok = Process32NextW(snapshot, &entry)) {
        if (_wcsicmp(entry.szExeFile, L"MabinogiMobile.exe")) continue;
        HANDLE candidate = OpenProcess(SYNCHRONIZE | PROCESS_QUERY_LIMITED_INFORMATION,
                                       FALSE, entry.th32ProcessID);
        if (!candidate) continue;
        WCHAR path[MAX_PATH];
        DWORD size = ARRAYSIZE(path);
        if (!QueryFullProcessImageNameW(candidate, 0, path, &size) || _wcsicmp(path, game_path)) {
            CloseHandle(candidate);
            continue;
        }
        if (game) {
            CloseHandle(candidate);
            CloseHandle(game);
            game = NULL;
            break;
        }
        game = candidate;
        *pid = entry.th32ProcessID;
    }
    CloseHandle(snapshot);
    return game;
}

/* Wine routes Return as WM_SYSKEYDOWN when the active queue has no focus.
 * Never replace another window's focus (including a child edit or IME UI). */
static DWORD missing_focus(HWND window, DWORD game_pid)
{
    DWORD pid;
    GUITHREADINFO info = { .cbSize = sizeof(info) };
    WCHAR name[64];
    if (!window || window != GetForegroundWindow()) return 0;
    DWORD tid = GetWindowThreadProcessId(window, &pid);
    if (!tid || pid != game_pid || !GetGUIThreadInfo(tid, &info) ||
        info.hwndActive != window || info.hwndFocus || info.hwndCapture ||
        info.flags || info.hwndMenuOwner || info.hwndMoveSize ||
        !IsWindowVisible(window) || !IsWindowEnabled(window) || IsIconic(window) ||
        GetWindow(window, GW_OWNER) || (GetWindowLongW(window, GWL_EXSTYLE) & WS_EX_NOACTIVATE) ||
        !GetClassNameW(window, name, ARRAYSIZE(name)) || wcscmp(name, L"UnityWndClass")) return 0;
    HWND popup = GetLastActivePopup(window);
    if (popup && popup != window && IsWindowVisible(popup)) return 0;
    return tid;
}

enum recovery { RETRY_LATER, ATTEMPTED, STOP };

static enum recovery recover(HWND window, DWORD pid, DWORD tid)
{
    DWORD self = GetCurrentThreadId();
    if (!SendMessageTimeoutW(window, WM_NULL, 0, 0, SMTO_ABORTIFHUNG | SMTO_BLOCK, 150, NULL) ||
        missing_focus(window, pid) != tid || !AttachThreadInput(self, tid, TRUE)) return RETRY_LATER;
    /* Recheck after joining the queue. SetFocus is valid only while attached.
     * If detaching fails, exit immediately to release the shared queue. */
    if (missing_focus(window, pid) == tid && GetActiveWindow() == window && !GetFocus())
        SetFocus(window);
    return AttachThreadInput(self, tid, FALSE) ? ATTEMPTED : STOP;
}

int WINAPI wWinMain(HINSTANCE instance, HINSTANCE previous, WCHAR *args, int show)
{
    DWORD pid = 0;
    HANDLE game = find_game(&pid);
    if (!game) return 0;
    WCHAR name[64];
    swprintf(name, ARRAYSIZE(name), L"Local\\MabinogiMobileFocus-%lu", pid);
    HANDLE lock = CreateMutexW(NULL, FALSE, name);
    if (lock && GetLastError() != ERROR_ALREADY_EXISTS) {
        MSG message;
        PeekMessageW(&message, NULL, 0, 0, PM_NOREMOVE); /* create this thread's input queue */
        HWND pending = NULL;
        ULONGLONG due = 0;
        while (WaitForSingleObject(game, 250) == WAIT_TIMEOUT) {
            HWND window = GetForegroundWindow();
            DWORD tid = missing_focus(window, pid);
            ULONGLONG now = GetTickCount64();
            if (!tid) {
                pending = NULL;
            } else if (window != pending) {
                pending = window;
                due = now + 500;
            } else if (due && now >= due) {
                enum recovery result = recover(window, pid, tid);
                if (result == STOP) break;
                /* Join the queue at most once per continuous focus loss.
                 * If the game was unresponsive, check again after it settles. */
                due = result == RETRY_LATER ? now + 5000 : 0;
            }
        }
    }
    if (lock) CloseHandle(lock);
    CloseHandle(game);
    return 0;
}
