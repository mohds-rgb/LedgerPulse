$ErrorActionPreference = "Stop"

Write-Host "LedgerPulse Firebase setup (Spark plan only)" -ForegroundColor Cyan
Write-Host "This script does not enable billing or upgrade the Firebase plan." -ForegroundColor Yellow

if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) {
    throw "Flutter is not available. Install Flutter and reopen PowerShell."
}
if (-not (Get-Command dart -ErrorAction SilentlyContinue)) {
    throw "Dart is not available. It is included with the Flutter SDK."
}
if (-not (Get-Command firebase -ErrorAction SilentlyContinue)) {
    throw "Firebase CLI is required. Install Node.js, run 'npm install -g firebase-tools', then run 'firebase login'. No billing account is needed."
}
if (-not (Test-Path ".\android\app")) {
    throw "Android project files are missing. Run scripts/setup.ps1 first."
}

$gradleFiles = @(
    ".\android\app\build.gradle",
    ".\android\app\build.gradle.kts"
) | Where-Object { Test-Path $_ }
if ($gradleFiles.Count -eq 0) {
    throw "Could not locate android/app/build.gradle or build.gradle.kts."
}
$gradleText = (Get-Content $gradleFiles[0] -Raw)
$idMatch = [regex]::Match($gradleText, 'applicationId\s*(?:=)?\s*["'']([^"'']+)["'']')
if (-not $idMatch.Success) {
    throw "Could not read the Android applicationId. Set the final applicationId before Firebase configuration."
}
$applicationId = $idMatch.Groups[1].Value
$expectedApplicationId = "com.ledgerpulse.app"
if ($applicationId -ne $expectedApplicationId) {
    throw "The Android applicationId '$applicationId' does not match the approved LedgerPulse identity '$expectedApplicationId'. Run scripts/setup.ps1 to apply the approved identity before Firebase configuration."
}

Write-Host "Checking Firebase CLI authentication..." -ForegroundColor Cyan
& firebase projects:list
if ($LASTEXITCODE -ne 0) {
    throw "Firebase CLI is not signed in. Run 'firebase login' and retry. Keep the project on Spark; do not add billing."
}

Write-Host "Checking FlutterFire CLI..." -ForegroundColor Cyan
if (-not (Get-Command flutterfire -ErrorAction SilentlyContinue)) {
    dart pub global activate flutterfire_cli
    if ($LASTEXITCODE -ne 0) { throw "FlutterFire CLI installation failed." }
}

Write-Host "Configuring Firebase for Android application ID: $applicationId" -ForegroundColor Cyan
Write-Host "Select the existing Firebase project. Do not link a Cloud Billing account." -ForegroundColor Yellow
flutterfire configure --platforms=android --out=lib/firebase/firebase_options.dart
if ($LASTEXITCODE -ne 0) { throw "FlutterFire configuration failed." }

Write-Host "Fetching Flutter packages..." -ForegroundColor Cyan
flutter pub get
if ($LASTEXITCODE -ne 0) { throw "flutter pub get failed." }

Write-Host "Generating Drift database code..." -ForegroundColor Cyan
dart run build_runner build --delete-conflicting-outputs
if ($LASTEXITCODE -ne 0) { throw "Drift code generation failed." }

Write-Host "Firebase app configuration is generated." -ForegroundColor Green
Write-Host "Before cloud sync: enable Email/Password in Authentication, create the Firestore database, publish firestore.rules, and register the Android app in App Check." -ForegroundColor Yellow
Write-Host "Do not enable App Check enforcement until legitimate app requests are confirmed in metrics." -ForegroundColor Yellow
Write-Host "Start with: flutter run --dart-define=LEDGERPULSE_FIREBASE_ENABLED=true" -ForegroundColor Cyan
