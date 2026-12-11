/* Win32 fixture for a disposable Wine 11 bottle. Only this process's
 * off-screen window receives the simulated input and composition messages. */
#include <windows.h>
#include <imm.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>

#define CHECK(x) do { if (!(x)) { fprintf(stderr, "FAIL line %d: %s (error %lu)\n", \
    __LINE__, #x, GetLastError()); exit(1); } } while (0)

/* Wine 11 include/ntuser.h. Use the same update entry point as winemac.drv
 * without switching the Mac's input source or typing in another app. */
enum { WINE_IME_POST_UPDATE = 2, NtUserImeDriverCall = 0x0305 };
typedef LRESULT (WINAPI *MessageCall)(HWND, UINT, WPARAM, LPARAM, void *, DWORD, BOOL);
static MessageCall message_call;
static HWND window;
static HIMC context;
static int starts, ends, results, down, up, returns, composing_at_return;
static WCHAR committed[64], typed[64];
static size_t units, chars;

static LRESULT CALLBACK window_proc(HWND hwnd, UINT msg, WPARAM key, LPARAM data)
{
    if (hwnd == window) {
        if (msg == WM_IME_STARTCOMPOSITION) ++starts;
        if (msg == WM_IME_ENDCOMPOSITION) ++ends;
        if (msg == WM_IME_COMPOSITION && (data & GCS_RESULTSTR)) {
            LONG bytes = ImmGetCompositionStringW(context, GCS_RESULTSTR, NULL, 0);
            CHECK(bytes > 0 && bytes % sizeof(WCHAR) == 0);
            CHECK(units + bytes / sizeof(WCHAR) < ARRAYSIZE(committed));
            CHECK(ImmGetCompositionStringW(context, GCS_RESULTSTR, committed + units, bytes) == bytes);
            units += bytes / sizeof(WCHAR);
            ++results;
        }
        if (msg == WM_KEYDOWN && key == VK_RETURN) {
            CHECK(LOWORD(data) == 1 && HIWORD(data) == 0x1c);
            composing_at_return = starts != ends;
            ++down;
        }
        if (msg == WM_KEYUP && key == VK_RETURN) ++up;
        if (msg == WM_CHAR) {
            if (key == VK_RETURN) ++returns;
            else {
                CHECK(chars + 1 < ARRAYSIZE(typed));
                typed[chars++] = (WCHAR)key;
            }
        }
    }
    return DefWindowProcW(hwnd, msg, key, data);
}

static void pump(void)
{
    ULONGLONG end = GetTickCount64() + 75;
    do {
        MSG msg;
        while (PeekMessageW(&msg, NULL, 0, 0, PM_REMOVE)) {
            TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }
        Sleep(4);
    } while (GetTickCount64() < end);
}

static void check_composition(const WCHAR *expected)
{
    WCHAR buffer[32] = {0};
    LONG bytes = ImmGetCompositionStringW(context, GCS_COMPSTR, buffer, sizeof(buffer));
    CHECK(bytes == (LONG)(wcslen(expected) * sizeof(WCHAR)));
    CHECK(!memcmp(buffer, expected, bytes));
}

static void check_result(const WCHAR *expected, int count)
{
    CHECK(results == count);
    CHECK(units == wcslen(expected) && !wcscmp(committed, expected));
    CHECK(chars == units && !wcscmp(typed, expected));
}

static void complete(void)
{
    CHECK(ImmNotifyIME(context, NI_COMPOSITIONSTR, CPS_COMPLETE, 0));
    pump();
}

static void candidate(const WCHAR *marked)
{
    int previous = results;
    size_t cursor = wcslen(marked);
    message_call(window, WINE_IME_POST_UPDATE, MAKEWPARAM(cursor, cursor),
                 (LPARAM)marked, NULL, NtUserImeDriverCall, FALSE);
    pump();
    check_composition(marked);
    CHECK(starts == ends + 1 && results == previous && GetFocus() == window);
}

static void commit(const WCHAR *result)
{
    message_call(window, WINE_IME_POST_UPDATE, 0, 0, (void *)result, NtUserImeDriverCall, FALSE);
    pump();
    check_composition(L"");
    CHECK(starts == ends && GetFocus() == window);
    /* A later completion request must not re-emit already committed text. */
    complete();
    complete();
}

static void set_preedit(const WCHAR *text)
{
    CHECK(ImmSetCompositionStringW(context, SCS_SETSTR, (void *)text, wcslen(text) * sizeof(WCHAR), NULL, 0));
    pump();
    check_composition(text);
}

/* This checks whether the receiver still considers itself in composition
 * when Return arrives. The posted messages do not exercise a physical key. */
static void check_return(BOOL during_composition)
{
    int before = down;
    CHECK(GetFocus() == window && GetForegroundWindow() == window);
    CHECK(PostMessageW(window, WM_KEYDOWN, VK_RETURN, MAKELPARAM(1, 0x1c)));
    CHECK(PostMessageW(window, WM_KEYUP, VK_RETURN, MAKELPARAM(1, 0xc01c)));
    pump();
    CHECK(down == before + 1 && up == down && returns == down);
    CHECK(composing_at_return == during_composition && GetFocus() == window);
}

int main(int argc, char **argv)
{
    setvbuf(stdout, NULL, _IONBF, 0);
    CHECK(argc == 2 && (!strcmp(argv[1], "stock") || !strcmp(argv[1], "patched")));
    BOOL stock = !strcmp(argv[1], "stock");
    CHECK(GetFileAttributesW(L"C:\\ime-test-bottle.marker") != INVALID_FILE_ATTRIBUTES);
    message_call = (MessageCall)(void *)GetProcAddress(GetModuleHandleW(L"win32u.dll"), "NtUserMessageCall");
    CHECK(message_call);
    WNDCLASSW cls = { .lpfnWndProc = window_proc, .hInstance = GetModuleHandleW(NULL),
                      .lpszClassName = L"UnityWndClass" };
    CHECK(RegisterClassW(&cls));
    window = CreateWindowExW(WS_EX_TOOLWINDOW, cls.lpszClassName, L"IME QA", WS_POPUP,
                             -27000, -24000, 80, 40, NULL, NULL, cls.hInstance, NULL);
    CHECK(window);
    ShowWindow(window, SW_SHOWNOACTIVATE);
    pump();
    SetForegroundWindow(window);
    SetFocus(window);
    pump();
    context = ImmGetContext(window);
    CHECK(context && GetFocus() == window);
    HKL layout = GetKeyboardLayout(0);

    candidate(L"ㄋㄧˇ");
    candidate(L"你");
    candidate(L"你ㄏㄠˇ");
    candidate(L"擬好");
    candidate(L"你好");
    check_result(L"", 0);
    commit(L"你好");
    check_result(L"你好", 1);
    candidate(L"ㄏㄚ");
    candidate(L"哈");
    candidate(L"哈ㄏㄚ");
    candidate(L"哈哈");
    commit(L"哈哈");
    check_result(L"你好哈哈", 2);
    CHECK(starts == 2 && ends == 2);
    check_return(FALSE);
    puts("PASS: candidate updates, distinct commits, repeated characters and repeated completion");

    set_preedit(L"注音");
    CHECK(starts == ends + 1);
    set_preedit(L"");
    CHECK(starts == ends + stock);
    check_return(stock);
    check_result(L"你好哈哈", 2);
    printf("Empty preedit: composing at Return=%d\n", composing_at_return);

    set_preedit(L"選字");
    CHECK(starts == ends + 1);
    SetFocus(NULL);
    pump();
    CHECK(!GetFocus() && starts == ends + stock);
    check_composition(stock ? L"選字" : L"");
    SetFocus(window);
    pump();
    CHECK(GetFocus() == window);
    complete();
    complete();
    CHECK(starts == ends);
    check_return(FALSE);
    check_result(stock ? L"你好哈哈選字" : L"你好哈哈", 2 + stock);
    /* With macOS Zhuyin the input method can still commit the marked phrase
     * after the client loses and regains Win32 focus. A completion requested
     * by the client in between must not emit a second copy. */
    results = 0;
    units = chars = 0;
    memset(typed, 0, sizeof(typed));
    memset(committed, 0, sizeof(committed));
    candidate(L"ㄋㄧˇ");
    candidate(L"你");
    candidate(L"你好");
    SetFocus(NULL);
    pump();
    SetFocus(window);
    pump();
    complete();
    check_result(stock ? L"你好" : L"", stock);
    commit(L"你好");
    check_result(stock ? L"你好你好" : L"你好", 1 + stock);
    check_return(FALSE);
    candidate(L"哈");
    candidate(L"哈哈");
    commit(L"哈哈");
    check_result(stock ? L"你好你好哈哈" : L"你好哈哈", 2 + stock);
    check_return(FALSE);
    CHECK(GetKeyboardLayout(0) == layout);
    ImmReleaseContext(window, context);
    DestroyWindow(window);
    printf("PASS: %s, commits=%d, UTF-16 units=%zu, Return=%d, stale commits=%d\n",
           argv[1], results, units, down, results - 2);
    return 0;
}
