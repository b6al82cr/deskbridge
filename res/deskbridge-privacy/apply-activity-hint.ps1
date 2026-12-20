param(
    [Parameter(Mandatory)] [string] $UpstreamDirectory
)

# DeskBridge activity hint overlay:
# - Default wallpaper (no custom screen.png) paints pure black with no text.
# - Local mouse/keyboard activity posts WM_RUSTDESK_SHOW_HINT; the overlay
#   fades in "DeskBridge / Privacy mode / Press Ctrl + P and enter the password
#   to exit" and fades it out again after a short idle period.
# Must run after apply-local-screen.ps1.

$ErrorActionPreference = 'Stop'
$windowInjection = Join-Path (Resolve-Path -LiteralPath $UpstreamDirectory) 'WindowInjection'
$dllmainPath = Join-Path $windowInjection 'dllmain.cpp'
$dllmain = [System.IO.File]::ReadAllText($dllmainPath).Replace("`r`n", "`n")

if ($dllmain.Contains('WM_RUSTDESK_SHOW_HINT')) {
    Write-Output 'activity hint patch already applied'
    return
}

function Replace-RegexOnce([string] $Source, [string] $Pattern, [string] $Replacement) {
    $Replacement = $Replacement.Replace("`r`n", "`n")
    $matches = [regex]::Matches($Source, $Pattern)
    if ($matches.Count -ne 1) {
        throw "The pinned upstream privacy source layout changed ($Pattern matched $($matches.Count) times)."
    }
    return [regex]::Replace($Source, $Pattern, { param($m) $Replacement })
}

$dllmain = Replace-RegexOnce $dllmain ([regex]::Escape('constexpr UINT WM_RUSTDESK_HIDE_WINDOWS = WM_APP + 4;')) @'
constexpr UINT WM_RUSTDESK_HIDE_WINDOWS = WM_APP + 4;
constexpr UINT WM_RUSTDESK_SHOW_HINT = WM_APP + 5;
'@.TrimEnd("`r", "`n")

$dllmain = Replace-RegexOnce $dllmain ([regex]::Escape('bool g_privacy_windows_visible = false;')) @'
bool g_privacy_windows_visible = false;
// DeskBridge activity hint state (privacy window thread only).
bool g_custom_wallpaper = false;
bool g_hint_visible = false;
float g_hint_alpha = 0.0f;
ULONGLONG g_hint_last_activity = 0;
UINT_PTR g_hint_timer = 0;
constexpr UINT kHintFrameMs = 16;
constexpr float kHintFadeStep = 0.06f;
constexpr ULONGLONG kHintHoldMs = 4500;
'@.TrimEnd("`r", "`n")

$dllmain = Replace-RegexOnce $dllmain ([regex]::Escape('bool HandlePrivacyThreadMessage(UINT message);')) 'bool HandlePrivacyThreadMessage(UINT message, WPARAM wParam = 0);'

$casePattern = '(?s)(\tcase WM_RUSTDESK_HIDE_WINDOWS:\n)(\t\t\(void\)HandlePrivacyThreadMessage\(message\);)'
if ([regex]::Matches($dllmain, $casePattern).Count -ne 1) {
    throw 'The pinned upstream privacy window proc layout changed.'
}
$dllmain = [regex]::Replace($dllmain, $casePattern, {
        param($m)
        $m.Groups[1].Value + "`tcase WM_RUSTDESK_SHOW_HINT:`n" + $m.Groups[2].Value
    })

$handleMessage = @'
void StartHintTimer()
{
	if (g_hint_timer == 0)
	{
		g_hint_timer = SetTimer(nullptr, 0, kHintFrameMs, nullptr);
	}
}

void StopHintTimer()
{
	if (g_hint_timer != 0)
	{
		KillTimer(nullptr, g_hint_timer);
		g_hint_timer = 0;
	}
}

void ResetHintState()
{
	StopHintTimer();
	g_hint_visible = false;
	g_hint_alpha = 0.0f;
	g_hint_last_activity = 0;
}

void TickHintAnimation()
{
	if (g_hint_visible && g_hint_last_activity != 0 &&
		GetTickCount64() - g_hint_last_activity > kHintHoldMs)
	{
		g_hint_visible = false;
	}
	const float target = g_hint_visible ? 1.0f : 0.0f;
	float next = g_hint_alpha;
	if (next < target)
	{
		next += kHintFadeStep;
		if (next > target)
			next = target;
	}
	else if (next > target)
	{
		next -= kHintFadeStep;
		if (next < target)
			next = target;
	}
	const bool changed = next != g_hint_alpha;
	g_hint_alpha = next;
	if (changed)
	{
		for (auto hwnd : g_hwnds)
			InvalidateRect(hwnd, nullptr, FALSE);
	}
	if (!g_hint_visible && g_hint_alpha <= 0.0f)
	{
		g_hint_alpha = 0.0f;
		StopHintTimer();
		for (auto hwnd : g_hwnds)
			InvalidateRect(hwnd, nullptr, TRUE);
	}
}

bool HandlePrivacyThreadMessage(UINT message, WPARAM wParam)
{
	switch (message)
	{
	case WM_RUSTDESK_REFRESH_WINDOWS:
		g_refresh_pending = false;
		(void)RefreshPrivacyWindows(g_module, g_zbid);
		return true;
	case WM_RUSTDESK_SHOW_WINDOWS:
	{
		const long rect[4] = { 0, 0, PRIVACY_BITMAP_WIDTH, PRIVACY_BITMAP_HEIGHT };
		ResetHintState();
		g_custom_wallpaper = LoadDeskBridgePrivacyBitmap(g_bitmapLoader, rect);
		if (!g_custom_wallpaper && !g_bitmapLoader.GetBitmap())
		{
			ShowBitmapLoaderErrorMsg(_T("Load privacy bitmap"), EBitmapLoader::kErrUnknown, g_bitmapLoader.GetLastErrMsg());
			return true;
		}
		SetPrivacyWindowsVisible(true);
		for (auto hwnd : g_hwnds)
			InvalidateRect(hwnd, nullptr, TRUE);
		return true;
	}
	case WM_RUSTDESK_HIDE_WINDOWS:
		ResetHintState();
		SetPrivacyWindowsVisible(false);
		return true;
	case WM_RUSTDESK_SHOW_HINT:
		if (g_privacy_windows_visible && !g_custom_wallpaper)
		{
			g_hint_visible = true;
			g_hint_last_activity = GetTickCount64();
			StartHintTimer();
		}
		return true;
	case WM_TIMER:
		if (g_hint_timer != 0 && wParam == g_hint_timer)
		{
			TickHintAnimation();
			return true;
		}
		return false;
	case WM_RUSTDESK_SHUTDOWN_WINDOWS:
		g_shutting_down_windows = true;
		ResetHintState();
		(void)DestroyPrivacyWindowsFrom(0);
		PostQuitMessage(0);
		return true;
	default:
		return false;
	}
}
'@.Replace("`r`n", "`n") + "`n"

$dllmain = Replace-RegexOnce $dllmain '(?s)bool HandlePrivacyThreadMessage\(UINT message\)\n\{.*?\n\}\n' $handleMessage

$dllmain = Replace-RegexOnce $dllmain ([regex]::Escape('if (HandlePrivacyThreadMessage(msg.message))')) 'if (HandlePrivacyThreadMessage(msg.message, msg.wParam))'

$paint = @'
static void DrawPrivacyHintLine(Gdiplus::Graphics& graphics, const wchar_t* text,
	const wchar_t* family, INT style, Gdiplus::REAL sizePx,
	Gdiplus::REAL centerX, Gdiplus::REAL centerY, Gdiplus::REAL boxWidth,
	BYTE alpha, BYTE r, BYTE g, BYTE b)
{
	if (alpha == 0 || sizePx < 1.0f)
		return;
	Gdiplus::Font font(family, sizePx, style, Gdiplus::UnitPixel);
	if (font.GetLastStatus() != Gdiplus::Ok)
		return;
	Gdiplus::SolidBrush brush(Gdiplus::Color(alpha, r, g, b));
	Gdiplus::StringFormat format;
	format.SetAlignment(Gdiplus::StringAlignmentCenter);
	format.SetLineAlignment(Gdiplus::StringAlignmentCenter);
	const Gdiplus::REAL boxHeight = sizePx * 2.4f;
	const Gdiplus::RectF rect(centerX - boxWidth / 2.0f, centerY - boxHeight / 2.0f, boxWidth, boxHeight);
	graphics.DrawString(text, -1, &font, rect, &format, &brush);
}

static void DrawPrivacyHint(Gdiplus::Graphics& graphics, Gdiplus::REAL clientW, Gdiplus::REAL clientH, Gdiplus::REAL alpha)
{
	const Gdiplus::REAL designW = 1920.0f;
	const Gdiplus::REAL designH = 1080.0f;
	const Gdiplus::REAL scaleW = clientW / designW;
	const Gdiplus::REAL scaleH = clientH / designH;
	const Gdiplus::REAL scale = scaleW < scaleH ? scaleW : scaleH;
	const Gdiplus::REAL offsetX = (clientW - designW * scale) / 2.0f;
	const Gdiplus::REAL offsetY = (clientH - designH * scale) / 2.0f;
	const Gdiplus::REAL centerX = offsetX + designW * 0.5f * scale;
	const BYTE a = static_cast<BYTE>(alpha * 255.0f + 0.5f);
	const Gdiplus::REAL boxWidth = designW * scale;
	DrawPrivacyHintLine(graphics, L"DeskBridge", L"Segoe UI", Gdiplus::FontStyleBold,
		40.0f * scale, centerX, offsetY + 486.0f * scale, boxWidth, a, 255, 255, 255);
	DrawPrivacyHintLine(graphics, L"Privacy mode", L"Segoe UI", Gdiplus::FontStyleRegular,
		24.0f * scale, centerX, offsetY + 543.0f * scale, boxWidth, a, 213, 218, 227);
	DrawPrivacyHintLine(graphics, L"Press Ctrl + P and enter the password to exit", L"Segoe UI",
		Gdiplus::FontStyleRegular, 19.0f * scale, centerX, offsetY + 590.0f * scale, boxWidth, a, 201, 209, 220);
}

VOID OnPaintGdiPlus(HWND hwnd, HDC hdc)
{
	if (!hdc)
		return;
	RECT rcClient;
	if (FALSE == GetClientRect(hwnd, &rcClient))
		return;
	Gdiplus::Graphics graphics(hdc);
	graphics.SetTextRenderingHint(Gdiplus::TextRenderingHintAntiAliasGridFit);
	graphics.Clear(Gdiplus::Color::Black);
	const auto client_w = static_cast<Gdiplus::REAL>(rcClient.right - rcClient.left);
	const auto client_h = static_cast<Gdiplus::REAL>(rcClient.bottom - rcClient.top);
	auto bitmap = g_bitmapLoader.GetBitmap();
	if (g_custom_wallpaper && bitmap)
	{
		const auto bmp_w = static_cast<Gdiplus::REAL>(bitmap->GetWidth());
		const auto bmp_h = static_cast<Gdiplus::REAL>(bitmap->GetHeight());
		const auto scale_w = client_w / bmp_w;
		const auto scale_h = client_h / bmp_h;
		const auto scale = scale_w < scale_h ? scale_w : scale_h;
		const auto dest_w = bmp_w * scale;
		const auto dest_h = bmp_h * scale;
		const auto dest_x = (client_w - dest_w) / 2.0f;
		const auto dest_y = (client_h - dest_h) / 2.0f;
		const Gdiplus::RectF dest = Gdiplus::RectF(dest_x, dest_y, dest_w, dest_h);
		graphics.DrawImage(bitmap, dest);
		return;
	}
	if (g_hint_alpha > 0.0f)
	{
		DrawPrivacyHint(graphics, client_w, client_h, g_hint_alpha);
	}
}
'@.Replace("`r`n", "`n") + "`n"

$dllmain = Replace-RegexOnce $dllmain '(?s)VOID OnPaintGdiPlus\(HWND hwnd, HDC hdc\)\n\{.*?\n\}\n' $paint

[System.IO.File]::WriteAllText($dllmainPath, $dllmain)
Write-Output 'activity hint patch applied'
