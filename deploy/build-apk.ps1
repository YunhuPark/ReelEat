<#
  폰에 설치할 APK 를 Google Cloud 안에서 비공개로 만든다. 마지막 커밋의 app/ 을 쓴다.
  사용: powershell -ExecutionPolicy Bypass -File deploy\build-apk.ps1 -Project <프로젝트 ID>
#>
param(
    [Parameter(Mandatory = $true)][ValidatePattern('^[a-z][a-z0-9-]{4,28}[a-z0-9]$')][string]$Project,
    [string]$Region = 'asia-northeast3'
)

$env:CLOUDSDK_CORE_PROJECT = $Project
$env:CLOUDSDK_CORE_DISABLE_PROMPTS = '1'

$url = & gcloud.cmd run services describe reeleat "--region=$Region" '--format=value(status.url)'
if ($LASTEXITCODE -ne 0 -or -not $url) { Write-Host '먼저 deploy.ps1 로 서버를 올려 주세요.'; exit 1 }

$source = Join-Path ([IO.Path]::GetTempPath()) 'reeleat-app-source.tar.gz'
& git -C (Split-Path $PSScriptRoot -Parent) archive --format=tar.gz -o $source HEAD app
if ($LASTEXITCODE -ne 0) { exit 1 }

& gcloud.cmd builds submit $source `
    "--config=$(Join-Path $PSScriptRoot 'apk.cloudbuild.yaml')" `
    "--service-account=projects/$Project/serviceAccounts/reeleat-build@$Project.iam.gserviceaccount.com" `
    "--substitutions=_API_BASE_URL=$url" '--format=value(status)'
if ($LASTEXITCODE -ne 0) { exit 1 }
Write-Host "내려받기(프로젝트 주인만): https://storage.cloud.google.com/$Project-apk/reeleat.apk"
