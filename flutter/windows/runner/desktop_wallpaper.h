#ifndef RUNNER_DESKTOP_WALLPAPER_H_
#define RUNNER_DESKTOP_WALLPAPER_H_

#include <flutter/encodable_value.h>
#include <windows.h>

flutter::EncodableValue ReadDesktopWallpaper(HWND view);

#endif  // RUNNER_DESKTOP_WALLPAPER_H_
