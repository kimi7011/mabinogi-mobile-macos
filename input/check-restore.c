/* The native AX driver only controls this synthetic, uniquely titled window. */
#define _WIN32_WINNT 0x0a00
#include <windows.h>
#include <stdio.h>
#include <wchar.h>

#define REQUIRE(c) do { if (!(c)) { fprintf(stderr, "FAIL line %d: %s (error %lu)\n", \
    __LINE__, #c, GetLastError()); ExitProcess(1); } } while (0)
#define WIDTH(r) ((r).right - (r).left)
#define HEIGHT(r) ((r).bottom - (r).top)

static HWND win;
typedef struct { RECT outer, client, normal; } Geometry;

static void pump(unsigned ms)
{
    ULONGLONG deadline = GetTickCount64() + ms;
    do {
        MSG msg;
        while (PeekMessageW(&msg, NULL, 0, 0, PM_REMOVE)) {
            TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }
        REQUIRE(IsWindow(win) && GetFileAttributesW(L"C:\\restore.abort") == INVALID_FILE_ATTRIBUTES);
        Sleep(10);
    } while (GetTickCount64() < deadline);
}

static void signal_phase(int round, const wchar_t *phase)
{
    WCHAR path[100];
    swprintf(path, 100, L"C:\\restore.%d.%ls", round, phase);
    HANDLE h = CreateFileW(path, GENERIC_WRITE, 0, NULL, CREATE_NEW, 0, NULL);
    REQUIRE(h != INVALID_HANDLE_VALUE);
    CloseHandle(h);
}

static void wait_state(BOOL minimized)
{
    ULONGLONG deadline = GetTickCount64() + 12000;
    while (!!IsIconic(win) != minimized && GetTickCount64() < deadline) pump(20);
    pump(750);
    REQUIRE(!!IsIconic(win) == minimized);
}

static Geometry measure(int round, const char *state)
{
    WINDOWPLACEMENT wp = {.length = sizeof(wp)};
    Geometry g;
    REQUIRE(GetWindowRect(win, &g.outer) && GetClientRect(win, &g.client) && GetWindowPlacement(win, &wp));
    g.normal = wp.rcNormalPosition;
    printf("round=%d %s dpi=%u outer=%ld,%ld %ldx%ld client=%ldx%ld normal=%ld,%ld %ldx%ld show=%u\n",
           round, state, GetDpiForWindow(win), g.outer.left, g.outer.top, WIDTH(g.outer), HEIGHT(g.outer),
           WIDTH(g.client), HEIGHT(g.client), g.normal.left, g.normal.top, WIDTH(g.normal), HEIGHT(g.normal),
           wp.showCmd);
    return g;
}

int wmain(int argc, wchar_t **argv)
{
    setvbuf(stdout, NULL, _IONBF, 0);
    REQUIRE(argc == 3 && GetFileAttributesW(L"C:\\restore.marker") != INVALID_FILE_ATTRIBUTES);
    BOOL baseline = !wcscmp(argv[2], L"baseline");
    REQUIRE(baseline || !wcscmp(argv[2], L"fixed"));
    SetThreadDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    WNDCLASSW wc = {.lpfnWndProc = DefWindowProcW, .hInstance = GetModuleHandleW(NULL),
                    .lpszClassName = L"UnityWndClass", .hbrBackground = (HBRUSH)(COLOR_WINDOW + 1)};
    REQUIRE(RegisterClassW(&wc));
    win = CreateWindowExW(WS_EX_WINDOWEDGE, wc.lpszClassName, argv[1],
                          WS_OVERLAPPEDWINDOW | WS_CLIPSIBLINGS, 110, 115, 820, 504, NULL, NULL, wc.hInstance, NULL);
    REQUIRE(win);
    ShowWindow(win, SW_SHOWNOACTIVATE);
    pump(900);
    REQUIRE(GetDpiForWindow(win) == 96);
    printf("SM_CYMINIMIZED=%d SM_CYCAPTION=%d SM_CYFRAME=%d\n",
           GetSystemMetrics(SM_CYMINIMIZED), GetSystemMetrics(SM_CYCAPTION), GetSystemMetrics(SM_CYFRAME));
    int shrinks = 0, failures = 0;
    for (int round = 1; round <= 3; round++) {
        if (round == 3) {
            REQUIRE(SetWindowPos(win, NULL, 0, 0, 714, 437, SWP_NOMOVE | SWP_NOACTIVATE | SWP_NOZORDER));
            pump(800);
        }
        Geometry before = measure(round, "before");
        if (round == 1) REQUIRE(WIDTH(before.outer) == 820 && HEIGHT(before.outer) == 504);
        if (round == 3) REQUIRE(WIDTH(before.outer) == 714 && HEIGHT(before.outer) == 437);
        signal_phase(round, L"ready");
        wait_state(TRUE);
        measure(round, "minimized");
        signal_phase(round, L"minimized");
        wait_state(FALSE);
        Geometry after = measure(round, "after");
        LONG delta = HEIGHT(after.client) - HEIGHT(before.client);
        if (delta == -4) shrinks++;
        if (WIDTH(after.client) != WIDTH(before.client) || WIDTH(after.outer) != WIDTH(before.outer) ||
            HEIGHT(after.outer) - HEIGHT(before.outer) != delta ||
            (delta && (!baseline || delta != -4)) ||
            (!baseline && (!EqualRect(&before.outer, &after.outer) ||
                           !EqualRect(&before.normal, &after.normal)))) failures++;
    }
    DestroyWindow(win);
    printf("SUMMARY shrink_by_4=%d other_failures=%d\n", shrinks, failures);
    REQUIRE(!failures && (baseline ? shrinks == 3 : shrinks == 0));
    puts(baseline ? "PASS baseline" : "PASS fixed");
    return 0;
}
