param(
    [switch]$Baseline,
    [string]$RelayAddress = $env:DESKBRIDGE_UDP_RELAY_ADDR,
    [string]$RelayName = $env:DESKBRIDGE_UDP_RELAY_NAME,
    [string]$RelayCertificate = $env:DESKBRIDGE_UDP_RELAY_CERT_DER
)

$ErrorActionPreference = 'Stop'
$exe = Join-Path $PSScriptRoot 'DeskBridgeLatencyViewer.exe'
$start = New-Object System.Diagnostics.ProcessStartInfo
$start.FileName = $exe
$start.WorkingDirectory = $PSScriptRoot
$start.Arguments = '--no-server'
$start.UseShellExecute = $false
$start.EnvironmentVariables['RUST_LOG'] = 'info'
$start.EnvironmentVariables['DESKBRIDGE_LATENCY_PROBE'] = '1'
$start.EnvironmentVariables['DESKBRIDGE_UDP_MEDIA'] = '0'

if (!$Baseline) {
    if (!$RelayAddress -or !$RelayName -or !$RelayCertificate) {
        throw 'Provide -RelayAddress IP:port, -RelayName certificate-name, and -RelayCertificate path-to-public-der.'
    }
    $certificate = (Resolve-Path -LiteralPath $RelayCertificate).Path
    if (!(Test-Path -LiteralPath $certificate -PathType Leaf)) {
        throw 'Relay certificate must be a DER file.'
    }
    $access = $env:DESKBRIDGE_UDP_ACCESS_KEY
    if (!$access) {
        $prompt = Read-Host 'UDP relay access key (64 hexadecimal characters)' -AsSecureString
        $ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($prompt)
        try {
            $access = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr)
        } finally {
            [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr)
            $prompt.Dispose()
        }
    }
    if ($access -notmatch '^[a-fA-F0-9]{64}$') {
        throw 'Invalid UDP relay access key format.'
    }
    $start.EnvironmentVariables['DESKBRIDGE_UDP_RELAY_ADDR'] = $RelayAddress
    $start.EnvironmentVariables['DESKBRIDGE_UDP_RELAY_NAME'] = $RelayName
    $start.EnvironmentVariables['DESKBRIDGE_UDP_RELAY_CERT_DER'] = $certificate
    $start.EnvironmentVariables['DESKBRIDGE_UDP_ACCESS_KEY'] = $access
    $start.EnvironmentVariables['DESKBRIDGE_UDP_MEDIA'] = '1'
}

if (!(Test-Path -LiteralPath $exe -PathType Leaf)) {
    throw 'Keep this script beside DeskBridgeLatencyViewer.exe in the extracted portable package.'
}
$null = [System.Diagnostics.Process]::Start($start)
