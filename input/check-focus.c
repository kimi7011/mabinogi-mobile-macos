/* Synthetic Win32 client for test-focus.sh. Never run against a real game. */
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static HWND game;
static int down, up, chars, system_down, system_up, system_chars, focused;

#define CHECK(x) do { if (!(x)) { fprintf(stderr, "FAIL line %d: %s (error %lu)\n", \
    __LINE__, #x, GetLastError()); exit(1); } } while (0)

static LRESULT CALLBACK window_proc(HWND window, UINT message, WPARAM key, LPARAM data)
{
    if (window == game) {
        if (message == WM_SETFOCUS) ++focused;
        if (key == VK_RETURN) {
            if (message == WM_KEYDOWN) ++down;
            if (message == WM_KEYUP) ++up;
            if (message == WM_CHAR) ++chars;
            if (message == WM_SYSKEYDOWN) ++system_down;
            if (message == WM_SYSKEYUP) ++system_up;
            if (message == WM_SYSCHAR) ++system_chars;
        }
    }
    return DefWindowProcW(window, message, key, data);
}

static void pump(unsigned ms)
{
    ULONGLONG end = GetTickCount64() + ms;
    do {
        MSG msg;
        while (PeekMessageW(&msg, NULL, 0, 0, PM_REMOVE)) {
            TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }
        Sleep(5);
    } while (GetTickCount64() < end);
}

static void press_return(BOOL extended, BOOL system)
{
    DWORD pid = 0;
    CHECK(GetForegroundWindow() == game && GetWindowThreadProcessId(game, &pid) &&
          pid == GetCurrentProcessId() && GetFocus() == (system ? NULL : game));
    INPUT events[2] = { { .type = INPUT_KEYBOARD }, { .type = INPUT_KEYBOARD } };
    for (int i = 0; i < 2; ++i) {
        events[i].ki.wVk = VK_RETURN;
        events[i].ki.wScan = 0x1c;
        events[i].ki.dwFlags = (i ? KEYEVENTF_KEYUP : 0) | (extended ? KEYEVENTF_EXTENDEDKEY : 0);
    }
    down = up = chars = system_down = system_up = system_chars = 0;
    CHECK(SendInput(2, events, sizeof(INPUT)) == 2);
    pump(200);
    CHECK(down == !system && up == !system && chars == !system);
    CHECK(system_down == system && system_up == system && system_chars == system);
}

static HANDLE start_helper(void)
{
    PROCESS_INFORMATION pi;
    STARTUPINFOW si = { .cb = sizeof(si) };
    CHECK(CreateProcessW(L"C:\\MabinogiFocus.exe", NULL, NULL, NULL, FALSE, 0, NULL, NULL, &si, &pi));
    CloseHandle(pi.hThread);
    return pi.hProcess;
}

static HWND make_window(const WCHAR *name)
{
    WNDCLASSW cls = { .lpfnWndProc = window_proc, .hInstance = GetModuleHandleW(NULL),
                      .lpszClassName = name };
    CHECK(RegisterClassW(&cls));
    HWND window = CreateWindowExW(WS_EX_TOOLWINDOW, name, L"Focus QA", WS_POPUP,
                                  -27000, -24000, 80, 40, NULL, NULL, cls.hInstance, NULL);
    CHECK(window);
    ShowWindow(window, SW_SHOWNOACTIVATE);
    pump(100);
    return window;
}

int main(int argc, char **argv)
{
    setvbuf(stdout, NULL, _IONBF, 0);
    CHECK(GetFileAttributesW(L"C:\\focus-test-bottle.marker") != INVALID_FILE_ATTRIBUTES);
    game = make_window(L"UnityWndClass");
    SetForegroundWindow(game);
    SetFocus(game);
    pump(100);
    press_return(FALSE, FALSE);
    press_return(TRUE, FALSE);
    HWND edit = CreateWindowW(L"EDIT", L"test", WS_CHILD | WS_VISIBLE, 0, 0, 30, 10,
                              game, NULL, GetModuleHandleW(NULL), NULL);
    CHECK(edit);
    SetFocus(edit);
    CHECK(GetFocus() == edit);
    EnableWindow(edit, FALSE);
    pump(100);
    press_return(FALSE, TRUE);
    puts("PASS: Return and keypad Enter normal, disabling focused edit leaves only WM_SYSKEYDOWN/WM_SYSCHAR");

    HWND other = make_window(L"OtherWindow");
    SetForegroundWindow(other);
    pump(100);
    SetForegroundWindow(game);
    pump(100);
    press_return(FALSE, FALSE);
    puts("PASS: switching away and back restores normal Return without the helper");

    EnableWindow(edit, TRUE);
    SetFocus(edit);
    CHECK(GetFocus() == edit);
    EnableWindow(edit, FALSE);
    pump(100);
    CHECK(GetForegroundWindow() == game && !GetFocus());
    down = up = chars = 0;
    HKL layout = GetKeyboardLayout(0);
    int before = focused;
    HANDLE helper = start_helper();
    if (argc == 2 && !strcmp(argv[1], "wrong-path")) {
        CHECK(WaitForSingleObject(helper, 3000) == WAIT_OBJECT_0);
        CHECK(!GetFocus());
        puts("PASS: ignored same executable name outside the game directory");
        return 0;
    }

    for (int i = 0; i < 100 && !GetFocus(); ++i) pump(50);
    CHECK(GetFocus() == game && focused == before + 1 && down == 0 && chars == 0 && up == 0);
    CHECK(WaitForSingleObject(helper, 0) == WAIT_TIMEOUT && GetKeyboardLayout(0) == layout);
    press_return(FALSE, FALSE);
    press_return(TRUE, FALSE);
    puts("PASS: focus recovered, exactly one down/char/up per Return and keypad Enter");

    HANDLE duplicate = start_helper();
    CHECK(WaitForSingleObject(duplicate, 3000) == WAIT_OBJECT_0);
    CloseHandle(duplicate);
    EnableWindow(edit, TRUE);
    SetFocus(edit);
    pump(1400);
    CHECK(GetFocus() == edit);
    SetForegroundWindow(other);
    SetFocus(NULL);
    pump(1400);
    CHECK(GetForegroundWindow() == other && !GetFocus());
    puts("PASS: single helper, preserved child edit and unrelated foreground window");

    SetForegroundWindow(game);
    SetFocus(NULL);
    pump(100);
    CHECK(!GetFocus());
    SetFocus(edit);
    pump(1000);
    CHECK(GetFocus() == edit);
    SetFocus(NULL);
    for (int i = 0; i < 60 && !GetFocus(); ++i) pump(50);
    CHECK(GetFocus() == game);
    press_return(FALSE, FALSE);
    CHECK(WaitForSingleObject(helper, 0) == WAIT_TIMEOUT);
    CloseHandle(helper);
    puts("PASS: skipped transient loss, recovered after a second sustained loss");
    return 0;
}
