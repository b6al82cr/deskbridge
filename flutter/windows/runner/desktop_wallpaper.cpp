#include "desktop_wallpaper.h"

#include <shobjidl.h>
#include <wrl/client.h>
#include <memory>
#include <string>

#include "utils.h"

namespace {
using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;

EncodableList EncodeRect(const RECT& rect) {
  return {EncodableValue(static_cast<int>(rect.left)),
          EncodableValue(static_cast<int>(rect.top)),
          EncodableValue(static_cast<int>(rect.right)),
          EncodableValue(static_cast<int>(rect.bottom))};
}
}  // namespace

flutter::EncodableValue ReadDesktopWallpaper(HWND view) {
  RECT client{};
  if (!GetClientRect(view, &client) || client.right <= 0 || client.bottom <= 0)
    return {};
  const LONG width = client.right, height = client.bottom;
  POINT origin{};
  if (!ClientToScreen(view, &origin)) return {};
  client = {origin.x, origin.y, origin.x + width, origin.y + height};

  Microsoft::WRL::ComPtr<IDesktopWallpaper> desktop;
  if (FAILED(CoCreateInstance(__uuidof(DesktopWallpaper), nullptr,
                              CLSCTX_ALL, IID_PPV_ARGS(&desktop)))) return {};
  UINT count = 0;
  if (FAILED(desktop->GetMonitorDevicePathCount(&count))) return {};
  COLORREF color = RGB(24, 33, 45);
  desktop->GetBackgroundColor(&color);
  DESKTOP_WALLPAPER_POSITION position = DWPOS_FILL;
  desktop->GetPosition(&position);
  DESKTOP_SLIDESHOW_STATE status{};
  const bool enabled = SUCCEEDED(desktop->GetStatus(&status)) &&
                       (status & DSS_ENABLED) != 0;
  EncodableList monitors;
  RECT span{};
  for (UINT index = 0; index < count; ++index) {
    PWSTR raw_id = nullptr;
    if (FAILED(desktop->GetMonitorDevicePathAt(index, &raw_id))) continue;
    const std::unique_ptr<wchar_t, decltype(&CoTaskMemFree)> id(raw_id, CoTaskMemFree);
    RECT area{};
    if (FAILED(desktop->GetMonitorRECT(id.get(), &area)) || IsRectEmpty(&area)) continue;
    UnionRect(&span, &span, &area);
    RECT overlap{};
    if (!IntersectRect(&overlap, &area, &client)) continue;
    PWSTR raw_path = nullptr;
    if (enabled) desktop->GetWallpaper(id.get(), &raw_path);
    const std::unique_ptr<wchar_t, decltype(&CoTaskMemFree)> path(raw_path, CoTaskMemFree);
    std::string resolved;
    if (path && wcslen(path.get()) >= 3 && path.get()[1] == L':' && path.get()[2] == L'\\') {
      resolved = Utf8FromUtf16(path.get());
    }
    monitors.push_back(EncodableValue(EncodableMap{
      {EncodableValue("area"), EncodableValue(EncodeRect(area))},
      {EncodableValue("path"), EncodableValue(resolved)},
    }));
  }
  return EncodableValue(EncodableMap{
    {EncodableValue("client"), EncodableValue(EncodeRect(client))},
    {EncodableValue("span"), EncodableValue(EncodeRect(span))},
    {EncodableValue("position"), EncodableValue(static_cast<int>(position))},
    {EncodableValue("color"), EncodableValue(static_cast<int>(color))},
    {EncodableValue("monitors"), EncodableValue(monitors)},
  });
}
