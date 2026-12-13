/* Transparent launcher for ToyWebView / Vuplex CEF under CrossOver/DXMT.
 *
 * Unity and the webview must share the same graphics backend or D3D
 * OpenSharedResource fails (white/black surface). Keep the bottle DXMT
 * backend; only force in-process GPU so CEF can present under Wine.
 *
 * Do NOT force DXVK here — that breaks shared textures with DXMT Unity.
 * Child --type=* processes are passed through unchanged.
 */
#include <windows.h>
#include <stdio.h>
#include <string.h>
#include <stdlib.h>

#ifndef REAL_NAME
#define REAL_NAME "cefhelper.mabinogi-original.exe"
#endif
#ifndef EXTRA_FLAGS
#define EXTRA_FLAGS \
    " --no-sandbox --disable-gpu-sandbox --in-process-gpu" \
    " --disable-direct-composition" \
    " --ignore-certificate-errors-spki-list=" \
    "U929WYCt4Eyee5O4OmNy6C2zYeDv9FiwFpXegRq8874=," \
    "7Nuk/HjaEDXEWiFmVBeLb1mM/1xy3wXBNwsRwvjCOO0=" \
    " --enable-logging --log-severity=info"
#endif

static int is_child_process(const char *cmd) {
    return cmd != NULL && strstr(cmd, "--type=") != NULL;
}

int WINAPI WinMain(HINSTANCE instance, HINSTANCE previous, LPSTR cmd, int show) {
    char self[MAX_PATH];
    char dir[MAX_PATH];
    char real[MAX_PATH];
    char line[8192];
    char *slash;
    STARTUPINFOA startup;
    PROCESS_INFORMATION process;
    SECURITY_ATTRIBUTES inherit;
    HANDLE nul = INVALID_HANDLE_VALUE;
    DWORD code = 1;
    DWORD creation = CREATE_NO_WINDOW;
    DWORD length;
    int browser;

    (void)instance;
    (void)previous;
    (void)show;

    length = GetModuleFileNameA(NULL, self, MAX_PATH);
    if (!length || length >= MAX_PATH) {
        return 1;
    }
    strncpy(dir, self, MAX_PATH - 1);
    dir[MAX_PATH - 1] = '\0';
    slash = strrchr(dir, '\\');
    /* A damaged installation must never spawn this wrapper as its own child. */
    if (slash == NULL || _stricmp(slash + 1, REAL_NAME) == 0) {
        return 1;
    }
    *slash = '\0';

    if (snprintf(real, sizeof(real), "%s\\" REAL_NAME, dir) >= (int)sizeof(real)) {
        return 1;
    }

    browser = !is_child_process(cmd);

    ZeroMemory(&startup, sizeof(startup));
    ZeroMemory(&process, sizeof(process));
    ZeroMemory(&inherit, sizeof(inherit));
    startup.cb = sizeof(startup);
    startup.dwFlags = STARTF_USESHOWWINDOW;
    startup.wShowWindow = SW_HIDE;

    inherit.nLength = sizeof(inherit);
    inherit.bInheritHandle = TRUE;
    nul = CreateFileA("NUL", GENERIC_READ | GENERIC_WRITE,
                      FILE_SHARE_READ | FILE_SHARE_WRITE, &inherit,
                      OPEN_EXISTING, 0, NULL);
    if (nul != INVALID_HANDLE_VALUE) {
        startup.dwFlags |= STARTF_USESTDHANDLES;
        startup.hStdInput = nul;
        startup.hStdOutput = nul;
        startup.hStdError = nul;
    }

    if (!browser) {
        if (snprintf(line, sizeof(line), "\"%s\" %s", real, cmd) >= (int)sizeof(line)) {
            goto cleanup;
        }
    } else if (cmd != NULL && cmd[0] != '\0') {
        if (snprintf(line, sizeof(line), "\"%s\"%s %s", real, EXTRA_FLAGS, cmd) >= (int)sizeof(line)) {
            goto cleanup;
        }
    } else {
        if (snprintf(line, sizeof(line), "\"%s\"%s", real, EXTRA_FLAGS) >= (int)sizeof(line)) {
            goto cleanup;
        }
    }

    if (!CreateProcessA(NULL, line, NULL, NULL, TRUE, creation,
                        NULL, dir, &startup, &process)) {
        code = GetLastError();
        goto cleanup;
    }
    WaitForSingleObject(process.hProcess, INFINITE);
    GetExitCodeProcess(process.hProcess, &code);
    CloseHandle(process.hProcess);
    CloseHandle(process.hThread);

cleanup:
    if (nul != INVALID_HANDLE_VALUE) {
        CloseHandle(nul);
    }
    return (int)code;
}
