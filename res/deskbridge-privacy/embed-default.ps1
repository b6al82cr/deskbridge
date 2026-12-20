param(
    [Parameter(Mandatory)] [string] $UpstreamDirectory
)

$ErrorActionPreference = 'Stop'
$upstreamSrc = Join-Path (Resolve-Path -LiteralPath $UpstreamDirectory) 'WindowInjection/img.cpp'
$asset = [System.IO.File]::ReadAllBytes((Join-Path $PSScriptRoot 'default-screen.png'))
# The upstream bitmap coordinates are 1920 × 1080. Require the PNG signature and matching IHDR.
$pngHeader = '89504E470D0A1A0A0000000D49484452000007800000043808' + '02'
if ($asset.Length -lt 33 -or -not [Convert]::ToHexString($asset).StartsWith($pngHeader)) {
    throw 'The default privacy screen must be a 1920 x 1080 RGB PNG.'
}

$source = [System.IO.File]::ReadAllText($upstreamSrc)
$pattern = '(?s)(const unsigned char g_img\[\] = \{).*?(\};\s*const long long g_imgLen = sizeof\(g_img\);)'
if ([regex]::Matches($source, $pattern).Count -ne 1) {
    throw 'The pinned upstream privacy image layout changed.'
}

$rows = for ($offset = 0; $offset -lt $asset.Length; $offset += 16) {
    $last = [Math]::Min($offset + 15, $asset.Length - 1)
    ($asset[$offset..$last].ForEach({ '0x{0:x2}' -f $_ }) -join ', ') + ','
}
$updated = [regex]::Replace($source, $pattern, {
    param($match)
    $match.Groups[1].Value + "`n" + ($rows -join "`n") + "`n" + $match.Groups[2].Value
})
[System.IO.File]::WriteAllText($upstreamSrc, $updated)
