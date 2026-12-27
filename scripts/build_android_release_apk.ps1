$ErrorActionPreference = 'Stop'

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$repoRoot = Resolve-Path (Join-Path $scriptDir '..')
$appDir = Join-Path $repoRoot 'app'

$revenueCatAndroidApiKey = $env:REVENUECAT_ANDROID_API_KEY
$revenueCatEntitlementId = $env:REVENUECAT_ENTITLEMENT_ID
if ([string]::IsNullOrWhiteSpace($revenueCatEntitlementId)) {
    $revenueCatEntitlementId = 'premium'
}

Push-Location $appDir
try {
    Get-Command dart, flutter -ErrorAction Stop | Out-Null
    # Windows PowerShell treats redirected native stderr as a PowerShell
    # error, even for warnings. All three tools report failure by exit code.
    $ErrorActionPreference = 'Continue'
    if (-not (Test-Path -LiteralPath '.dart_tool/package_config.json')) {
        & flutter pub get
        if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    }
    $apiBaseUrl = & dart tool/check_release.dart android @args
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    if ([string]::IsNullOrWhiteSpace($apiBaseUrl)) { throw 'Missing validated API_BASE_URL.' }
    & flutter build apk --release `
        "--dart-define=API_BASE_URL=$apiBaseUrl" `
        "--dart-define=REVENUECAT_ANDROID_API_KEY=$revenueCatAndroidApiKey" `
        "--dart-define=REVENUECAT_ENTITLEMENT_ID=$revenueCatEntitlementId" `
        "--dart-define=REVENUECAT_USE_TEST_STORE=false" `
        @args

    if ($LASTEXITCODE -ne 0) {
        exit $LASTEXITCODE
    }
}
finally {
    Pop-Location
}
