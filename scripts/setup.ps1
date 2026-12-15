$ErrorActionPreference = "Stop"

$applicationId = "com.ledgerpulse.app"
$applicationPackage = $applicationId

function Set-LedgerPulseAndroidIdentity {
    $gradleFiles = @(
        ".\android\app\build.gradle",
        ".\android\app\build.gradle.kts"
    ) | Where-Object { Test-Path $_ }
    if ($gradleFiles.Count -eq 0) {
        throw "Could not locate android/app/build.gradle or build.gradle.kts."
    }

    $gradlePath = $gradleFiles[0]
    $gradleText = Get-Content $gradlePath -Raw
    $namespacePattern = '(?m)^(\s*namespace\s*(?:=\s*)?)["''][^"'']+["'']'
    $applicationIdPattern = '(?m)^(\s*applicationId\s*(?:=\s*)?)["''][^"'']+["'']'
    if ($gradleText -notmatch $namespacePattern -or $gradleText -notmatch $applicationIdPattern) {
        throw "Could not safely locate namespace and applicationId in $gradlePath. No Android identity changes were made."
    }
    $gradleText = [regex]::Replace($gradleText, $namespacePattern, ('$1"' + $applicationId + '"'))
    $gradleText = [regex]::Replace($gradleText, $applicationIdPattern, ('$1"' + $applicationId + '"'))
    Set-Content -Path $gradlePath -Value $gradleText -NoNewline

    $mainActivities = @(Get-ChildItem ".\android\app\src\main" -Recurse -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -eq "MainActivity.kt" -or $_.Name -eq "MainActivity.java" })
    if ($mainActivities.Count -ne 1) {
        throw "Expected exactly one MainActivity.kt or MainActivity.java, found $($mainActivities.Count)."
    }

    $activity = $mainActivities[0]
    $activityText = Get-Content $activity.FullName -Raw
    if ($activityText -notmatch '(?m)^package\s+[A-Za-z0-9_.]+\s*;?\s*$') {
        throw "Could not safely locate the package declaration in $($activity.FullName)."
    }
    $activityText = [regex]::Replace($activityText, '(?m)^package\s+[A-Za-z0-9_.]+\s*;?\s*$', "package $applicationPackage`r`n")

    $relativePackagePath = $applicationPackage.Replace('.', [IO.Path]::DirectorySeparatorChar)
    $targetDirectory = Join-Path ".\android\app\src\main\kotlin" $relativePackagePath
    if ($activity.Extension -eq ".java") {
        $targetDirectory = Join-Path ".\android\app\src\main\java" $relativePackagePath
    }
    New-Item -ItemType Directory -Force -Path $targetDirectory | Out-Null
    $targetPath = Join-Path $targetDirectory $activity.Name
    Set-Content -Path $targetPath -Value $activityText -NoNewline
    if ($activity.FullName -ne (Resolve-Path $targetPath).Path) {
        Remove-Item $activity.FullName -Force
    }

    $manifestPath = ".\android\app\src\main\AndroidManifest.xml"
    if (Test-Path $manifestPath) {
        $manifestText = Get-Content $manifestPath -Raw
        $manifestText = [regex]::Replace($manifestText, '(\bpackage\s*=\s*)"[^"]+"', ('$1"' + $applicationId + '"'))
        Set-Content -Path $manifestPath -Value $manifestText -NoNewline
    }

    $verifyText = Get-Content $gradlePath -Raw
    if ($verifyText -notmatch ('applicationId\s*(?:=\s*)?"' + [regex]::Escape($applicationId) + '"') -or
        $verifyText -notmatch ('namespace\s*(?:=\s*)?"' + [regex]::Escape($applicationId) + '"')) {
        throw "Android application identity verification failed."
    }
    Write-Host "Android namespace and applicationId set to $applicationId" -ForegroundColor Green
}

Write-Host "Checking Flutter installation..." -ForegroundColor Cyan
if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) {
    throw "Flutter is not available. Install Flutter and reopen PowerShell."
}
flutter --version
if ($LASTEXITCODE -ne 0) { throw "Flutter is not available. Install Flutter and reopen PowerShell." }

if (-not (Test-Path ".\android")) {
    Write-Host "Generating Android platform files..." -ForegroundColor Cyan
    flutter create --platforms=android --org com.ledgerpulse --project-name ledgerpulse .
    if ($LASTEXITCODE -ne 0) { throw "Flutter Android project generation failed." }
}

Set-LedgerPulseAndroidIdentity

Write-Host "Fetching packages..." -ForegroundColor Cyan
flutter pub get
if ($LASTEXITCODE -ne 0) { throw "flutter pub get failed." }

Write-Host "Generating Drift database code..." -ForegroundColor Cyan
dart run build_runner build --delete-conflicting-outputs
if ($LASTEXITCODE -ne 0) { throw "Drift code generation failed." }

Write-Host "Phase 1/2 local setup prepared with applicationId $applicationId." -ForegroundColor Green
Write-Host "Integrated tests/build are deferred to the agreed advanced verification milestone." -ForegroundColor Yellow
