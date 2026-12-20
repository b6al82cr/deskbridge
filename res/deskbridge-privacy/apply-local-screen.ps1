param(
    [Parameter(Mandatory)] [string] $UpstreamDirectory
)

$ErrorActionPreference = 'Stop'
$windowInjection = Join-Path (Resolve-Path -LiteralPath $UpstreamDirectory) 'WindowInjection'

function Replace-Once([string] $Source, [string] $Before, [string] $After) {
    if ($Source.Contains($After)) {
        return $Source
    }
    if ([regex]::Matches($Source, [regex]::Escape($Before)).Count -ne 1) {
        throw 'The pinned upstream privacy source layout changed.'
    }
    return $Source.Replace($Before, $After)
}

$dllmainPath = Join-Path $windowInjection 'dllmain.cpp'
$dllmain = [System.IO.File]::ReadAllText($dllmainPath).Replace("`r`n", "`n")
$dllmain = Replace-Once $dllmain '#include "./bitmap_loader.h"' "#include `"./bitmap_loader.h`"`n#include `"./deskbridge_local_screen.inc`""
$dllmain = Replace-Once $dllmain @"
`tcase WM_RUSTDESK_SHOW_WINDOWS:
`t`tSetPrivacyWindowsVisible(true);
`t`treturn true;
"@ @"
`tcase WM_RUSTDESK_SHOW_WINDOWS:
`t{
`t`tconst long rect[4] = { 0, 0, PRIVACY_BITMAP_WIDTH, PRIVACY_BITMAP_HEIGHT };
`t`tconst auto result = LoadDeskBridgePrivacyBitmap(g_bitmapLoader, rect);
`t`tif (result != EBitmapLoader::kOk)
`t`t{
`t`t`tShowBitmapLoaderErrorMsg(_T("Load privacy bitmap"), result, g_bitmapLoader.GetLastErrMsg());
`t`t`treturn true;
`t`t}
`t`tSetPrivacyWindowsVisible(true);
`t`tfor (auto hwnd : g_hwnds)
`t`t`tInvalidateRect(hwnd, nullptr, TRUE);
`t`treturn true;
`t}
"@

$loaderPath = Join-Path $windowInjection 'bitmap_loader.cpp'
$loader = [System.IO.File]::ReadAllText($loaderPath).Replace("`r`n", "`n")
# The upstream default image had static storage. The optional local PNG uses
# temporary memory, so release the WIC stream and its source after copying pixels.
$loader = Replace-Once $loader '    IWICStream* pStream = NULL;' "    IWICStream* pStream = NULL;`n    RELEASE_AUTO(pStream);"
$loader = Replace-Once $loader @"
    CHECK_RETURN(CreateDIBFromDecoder(pDecoder, rect));

    return EBitmapLoader::kOk;
}

EBitmapLoader BitmapLoader::CreateDIBFromDecoder
"@ @"
    const auto result = CreateDIBFromDecoder(pDecoder, rect);
    SafeRelease(m_pOriginalBitmapSource);
    return result;
}

EBitmapLoader BitmapLoader::CreateDIBFromDecoder
"@

[System.IO.File]::WriteAllText($dllmainPath, $dllmain)
[System.IO.File]::WriteAllText($loaderPath, $loader)
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'local-screen.inc') -Destination (Join-Path $windowInjection 'deskbridge_local_screen.inc')
