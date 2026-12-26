<#
  서버가 쓰는 키를 Google Secret Manager 에 넣는다. 입력한 값은 화면과 파일에 남지 않는다.
  사용: powershell -ExecutionPolicy Bypass -File deploy\set-secrets.ps1 -Project <프로젝트 ID>
  다시 실행하면 새 값을 넣은 것만 바뀐다. (Enter = 그대로 두기)
#>
param([Parameter(Mandatory = $true)][ValidatePattern('^[a-z][a-z0-9-]{4,28}[a-z0-9]$')][string]$Project)

$utf8 = New-Object System.Text.UTF8Encoding $false
[Console]::InputEncoding = $utf8   # BOM 이 키 앞에 붙지 않게 한다
[Console]::OutputEncoding = $utf8

function Invoke-GcloudText([string]$Arguments) {
    $out = & $env:ComSpec /d /c "gcloud.cmd $Arguments --project=$Project --quiet 2>nul"
    return @{ Ok = ($LASTEXITCODE -eq 0); Text = ($out -join "`n").Trim() }
}

function Add-SecretValue([string]$Name, [byte[]]$Bytes) {
    $info = New-Object System.Diagnostics.ProcessStartInfo
    $info.FileName = $env:ComSpec
    $info.Arguments = "/d /c gcloud.cmd secrets versions add $Name --data-file=- --project=$Project --quiet 2>nul"
    $info.UseShellExecute = $false
    $info.RedirectStandardInput = $true
    $info.RedirectStandardOutput = $true
    $process = [System.Diagnostics.Process]::Start($info)
    $process.StandardInput.BaseStream.Write($Bytes, 0, $Bytes.Length)
    $process.StandardInput.Close()
    [void]$process.StandardOutput.ReadToEnd()
    $process.WaitForExit()
    return $process.ExitCode -eq 0
}

function Read-Hidden([string]$Prompt) {
    $secure = Read-Host $Prompt -AsSecureString
    $pointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    try { return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($pointer).Trim() }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointer) }
}

function Save-Secret([string]$Name, [byte[]]$Bytes) {
    if (-not (Invoke-GcloudText "secrets describe $Name").Ok) {
        if (-not (Invoke-GcloudText "secrets create $Name --replication-policy=automatic").Ok) {
            Write-Host "  실패: $Name 을(를) 만들지 못했습니다." -ForegroundColor Red
            return
        }
    }
    if (Add-SecretValue $Name $Bytes) { Write-Host '  저장했습니다.' -ForegroundColor Green }
    else { Write-Host "  실패: $Name 값을 저장하지 못했습니다." -ForegroundColor Red }
}

if ((Invoke-GcloudText "billing projects describe $Project --format=value(billingEnabled)").Text -ne 'True') {
    Write-Host '이 프로젝트에 결제 계정이 연결되어 있지 않습니다. 먼저 연결해 주세요:' -ForegroundColor Yellow
    Write-Host "  https://console.cloud.google.com/billing/linkedaccount?project=$Project"
    exit 1
}
Write-Host '준비 중입니다. 1분쯤 걸릴 수 있습니다...'
if (-not (Invoke-GcloudText 'services enable secretmanager.googleapis.com').Ok) {
    Write-Host 'Secret Manager 를 켜지 못했습니다.' -ForegroundColor Red
    exit 1
}

Write-Host "`n키를 붙여넣고 Enter 를 누르세요. 값은 화면에 보이지 않습니다. 건너뛰려면 그냥 Enter.`n"
$keys = [ordered]@{
    'naver-client-id'     = '[필수] 네이버 검색 API Client ID'
    'naver-client-secret' = '[필수] 네이버 검색 API Client Secret'
    'gemini-api-key'      = '[선택] Gemini API 키 (없으면 서버 계정 권한으로 부름)'
}
foreach ($name in $keys.Keys) {
    $value = Read-Hidden $keys[$name]
    if ($value) { Save-Secret $name $utf8.GetBytes($value) } else { Write-Host '  건너뜀' }
}

$path = (Read-Host '[선택] 인스타그램 cookies.txt 파일 경로 (공개 릴스는 없어도 열림)').Trim().Trim('"')
if (-not $path) { Write-Host '  건너뜀' }
elseif (-not (Test-Path -LiteralPath $path -PathType Leaf)) { Write-Host '  파일이 없습니다. 건너뜁니다.' -ForegroundColor Yellow }
else {
    $encoded = [Convert]::ToBase64String([IO.File]::ReadAllBytes((Resolve-Path -LiteralPath $path).ProviderPath))
    if ($encoded.Length -gt 32000) { Write-Host '  파일이 너무 큽니다(23KB 이하). instagram.com 쿠키만 내보내 주세요.' -ForegroundColor Yellow }
    else { Save-Secret 'instagram-cookies-b64' $utf8.GetBytes($encoded) }
}

Write-Host "`n저장된 항목:"
(Invoke-GcloudText 'secrets list --format=value(name)').Text -split "`n" | Where-Object { $_ } | ForEach-Object { Write-Host "  - $_" }
