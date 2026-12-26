<#
  Play 스토어에 올릴 AAB 와 시험용 APK 를 Google Cloud 안에서 비공개로 만든다. 마지막 커밋의 app/ 을 쓴다.
  사용: powershell -ExecutionPolicy Bypass -File deploy\build-app.ps1 -Project <프로젝트 ID>
#>
param(
    [Parameter(Mandatory = $true)][ValidatePattern('^[a-z][a-z0-9-]{4,28}[a-z0-9]$')][string]$Project,
    [string]$Region = 'asia-northeast3'
)

$env:CLOUDSDK_CORE_PROJECT = $Project
$env:CLOUDSDK_CORE_DISABLE_PROMPTS = '1'
$repo = Split-Path $PSScriptRoot -Parent

$url = & gcloud.cmd run services describe reeleat "--region=$Region" '--format=value(status.url)'
if ($LASTEXITCODE -ne 0 -or -not $url) { Write-Host '먼저 deploy.ps1 로 서버를 올려 주세요.'; exit 1 }

# 스토어는 올릴 때마다 더 큰 번호를 요구한다. 커밋 수는 늘기만 하므로 그대로 쓴다.
$build = & git -C $repo rev-list --count HEAD
if ($LASTEXITCODE -ne 0) { exit 1 }

$source = Join-Path ([IO.Path]::GetTempPath()) 'reeleat-app-source.tar.gz'
& git -C $repo archive --format=tar.gz -o $source HEAD app
if ($LASTEXITCODE -ne 0) { exit 1 }

& gcloud.cmd builds submit $source `
    "--config=$(Join-Path $PSScriptRoot 'app.cloudbuild.yaml')" `
    "--service-account=projects/$Project/serviceAccounts/reeleat-build@$Project.iam.gserviceaccount.com" `
    "--substitutions=_API_BASE_URL=$url,_BUILD_NUMBER=$build" '--format=value(status)'
if ($LASTEXITCODE -ne 0) { exit 1 }
Write-Host "내려받기(프로젝트 주인만), 빌드 번호 $build"
Write-Host "  스토어용: https://storage.cloud.google.com/$Project-apk/reeleat.aab"
Write-Host "  시험용:   https://storage.cloud.google.com/$Project-apk/reeleat.apk"
