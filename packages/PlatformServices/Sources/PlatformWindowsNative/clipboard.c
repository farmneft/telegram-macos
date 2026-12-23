#include "PlatformWindowsNative.h"
#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <string.h>
#pragma comment(lib, "user32.lib")

int64_t windows_clipboard_size(uint32_t format) {
    HANDLE memory = GetClipboardData(format);
    return memory ? (int64_t)GlobalSize(memory) : 0;
}

bool windows_clipboard_read(uint32_t format, uint8_t *bytes, int64_t count) {
    HANDLE memory = GetClipboardData(format);
    if (!memory || count <= 0 || GlobalSize(memory) < (SIZE_T)count) return false;
    const void *source = GlobalLock(memory);
    if (!source) return false;
    memcpy(bytes, source, (size_t)count);
    GlobalUnlock(memory);
    return true;
}

bool windows_clipboard_write(uint32_t format, const uint8_t *bytes, int64_t count) {
    if (count <= 0) return false;
    HGLOBAL memory = GlobalAlloc(GMEM_MOVEABLE, (SIZE_T)count);
    if (!memory) return false;
    void *target = GlobalLock(memory);
    if (target) {
        memcpy(target, bytes, (size_t)count);
        GlobalUnlock(memory);
        if (SetClipboardData(format, memory)) return true;
    }
    GlobalFree(memory);
    return false;
}
#endif
