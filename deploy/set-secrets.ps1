<#
  서버가 쓰는 키를 Google Secret Manager 에 넣는다. 입력한 값은 화면과 파일에 남지 않는다.
  사용: powershell -ExecutionPolicy Bypass -File deploy\set-secrets.ps1 -Project <프로젝트 ID>
  다시 실행하면 새 값을 넣은 것만 바뀐다. (Enter = 그대로 두기)
  하나만 넣기: 뒤에 -Only naver-client-secret
#>
param(
    [Parameter(Mandatory = $true)][ValidatePattern('^[a-z][a-z0-9-]{4,28}[a-z0-9]$')][string]$Project,
    [ValidateSet('naver-client-id', 'naver-client-secret', 'gemini-api-key', 'instagram-cookies-b64')][string]$Only
)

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

# 네이버에 실제로 한 번 검색해 본다. 'ok', 'wrong'(값이 틀림), 'scope'(앱에 검색 API 가 없음), 'unknown'(확인 못 함)
function Test-NaverKey([string]$Id, [string]$Secret) {
    if ($Id -notmatch '^[\x21-\x7e]+$' -or $Secret -notmatch '^[\x21-\x7e]+$') { return 'wrong' }
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    try {
        $headers = @{ 'X-Naver-Client-Id' = $Id; 'X-Naver-Client-Secret' = $Secret }
        [void](Invoke-RestMethod 'https://openapi.naver.com/v1/search/local.json?query=cafe&display=1' -Headers $headers -TimeoutSec 15)
        return 'ok'
    }
    catch {
        $response = $_.Exception.Response
        if (-not $response -or [int]$response.StatusCode -notin 401, 403) { return 'unknown' }
        if ([int]$response.StatusCode -eq 403 -or "$($_.ErrorDetails.Message)" -match 'Scope') { return 'scope' }
        return 'wrong'
    }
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
$stored = (Invoke-GcloudText 'secrets list --format=value(name)').Text -split "`n" | ForEach-Object { $_.Trim() }
foreach ($name in $keys.Keys) {
    if ($Only -and $Only -ne $name) { continue }
    $needed = $keys[$name].StartsWith('[필수]') -and $stored -notcontains $name
    do {
        $Host.UI.RawUI.FlushInputBuffer()   # 앞의 값을 저장하는 동안 눌린 Enter 가 이 칸을 건너뛰게 하지 않는다
        $value = Read-Hidden $keys[$name]
        $again = $false
        if (-not $value -and $needed) {
            Write-Host '  비어 있습니다. 꼭 필요한 값이라 다시 묻습니다. (그만두려면 Ctrl+C)' -ForegroundColor Yellow
            $again = $true
        }
        elseif ($value -and $name -eq 'naver-client-secret') {
            Write-Host '  네이버에 맞는 값인지 확인하는 중입니다...'
            $id = (Invoke-GcloudText 'secrets versions access latest --secret=naver-client-id').Text
            if ($value -ceq $id) {
                Write-Host '  Client ID 와 같은 값입니다. 그 아래에 있는 Client Secret 을 복사해 주세요.' -ForegroundColor Yellow
                $again = $true
            }
            else {
                switch (Test-NaverKey $id $value) {
                    'ok' { Write-Host '  네이버가 맞는 키라고 확인했습니다.' -ForegroundColor Green }
                    'scope' { Write-Host '  키는 맞지만 앱에 검색 API 가 없습니다. 네이버 개발자센터 > API 설정에서 "검색"을 추가해 주세요.' -ForegroundColor Yellow }
                    'unknown' { Write-Host '  네이버에 연결하지 못해 확인 없이 저장합니다.' -ForegroundColor Yellow }
                    default {
                        Write-Host "  네이버가 거절했습니다. (붙여넣은 값: $($value.Length)자) 저장하지 않았으니 Client Secret 을 다시 복사해 주세요." -ForegroundColor Yellow
                        $again = $true
                    }
                }
            }
        }
    } while ($again)
    if ($value) {
        Write-Host '  저장하는 중입니다. 잠시 기다려 주세요...'
        Save-Secret $name $utf8.GetBytes($value)
    }
    else { Write-Host '  건너뜀' }
}
if ($Only -and $Only -ne 'instagram-cookies-b64') { exit 0 }

$Host.UI.RawUI.FlushInputBuffer()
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
