#pragma once
#include <stdbool.h>
#include <stdint.h>

int64_t windows_clipboard_size(uint32_t format);
bool windows_clipboard_read(uint32_t format, uint8_t *bytes, int64_t count);
bool windows_clipboard_write(uint32_t format, const uint8_t *bytes, int64_t count);
