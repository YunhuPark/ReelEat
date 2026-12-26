<#
  서버를 Cloud Run 에 올린다. 키는 set-secrets.ps1 로 먼저 넣는다. (없는 키는 빼고 올린다)
  사용: powershell -ExecutionPolicy Bypass -File deploy\deploy.ps1 -Project <프로젝트 ID>
#>
param(
    [Parameter(Mandatory = $true)][ValidatePattern('^[a-z][a-z0-9-]{4,28}[a-z0-9]$')][string]$Project,
    [string]$Region = 'asia-northeast3'
)

$env:CLOUDSDK_CORE_PROJECT = $Project   # 이 실행에서만. gcloud 기본 프로젝트는 바꾸지 않는다
$env:CLOUDSDK_CORE_DISABLE_PROMPTS = '1'

$secrets = [ordered]@{
    'API_TOKEN'             = 'api-token'
    'GEMINI_API_KEY'        = 'gemini-api-key'        # 없으면 서비스 계정 권한(Vertex AI)으로 부른다
    'NAVER_CLIENT_ID'       = 'naver-client-id'
    'NAVER_CLIENT_SECRET'   = 'naver-client-secret'
    'INSTAGRAM_COOKIES_B64' = 'instagram-cookies-b64'
}
$stored = @(& gcloud.cmd secrets list '--format=value(name)')
if ($LASTEXITCODE -ne 0) { exit 1 }
if ($stored -notcontains 'api-token') { Write-Host 'api-token 이 없으면 누구나 서버를 쓸 수 있어 올리지 않습니다.'; exit 1 }
$mapped = @($secrets.Keys | Where-Object { $stored -contains $secrets[$_] } | ForEach-Object { "$_=$($secrets[$_]):latest" })
Write-Host "사용할 키: $($mapped -join ', ')"

# 분석은 응답을 보낸 뒤에도 돌고(no-cpu-throttling), 작업 상태는 메모리에만 있다(max-instances 1).
$options = @(
    'run', 'deploy', 'reeleat',
    '--source', (Split-Path $PSScriptRoot -Parent),
    '--region', $Region,
    '--service-account', "reeleat-run@$Project.iam.gserviceaccount.com",
    '--build-service-account', "projects/$Project/serviceAccounts/reeleat-build@$Project.iam.gserviceaccount.com",
    '--set-secrets', ($mapped -join ','),
    '--set-env-vars', "RATE_LIMIT_PER_MINUTE=10,RATE_LIMIT_GLOBAL_PER_MINUTE=20,GEMINI_VERTEX_PROJECT=$Project",
    '--no-cpu-throttling', '--min-instances', '0', '--max-instances', '1', '--concurrency', '40',
    '--cpu', '1', '--memory', '1Gi', '--timeout', '300',
    '--allow-unauthenticated'
)
& gcloud.cmd @options
exit $LASTEXITCODE
