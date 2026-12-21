# 로그인 만료 알림. run_daily.ps1이 점 소스로 읽어 쓴다.
#
# 로그인이 만료되면 claude.exe는 실패하지만, 스케줄러는 성공으로 보고하고
# publish.ps1은 매시 커밋을 계속 찍는다. 그래서 겉으로는 멀쩡해 보인다.
# 2026-12-15 19:00부터 12-21 14:00까지 6일 가까이 아무도 모른 채 멈춰 있었다.
# 사람이 /login을 해야만 풀리는 문제라, 화면에 띄워서 알린다.

# 로그인 실패를 가리키는 문구. 만료 사유에 따라 메시지가 달라서 둘 다 잡는다.
#   "OAuth session expired and could not be refreshed"  (2026-09-13)
#   "this login reached its time limit and cannot be renewed"  (2026-12-15)
$AuthFailurePattern = 'Failed to authenticate|OAuth session expired|reached its time limit|claude auth login'

# 실패가 이어지는 동안 몇 시간마다 다시 알릴지. 매시 띄우면 무시하게 된다.
$AuthAlertRepeatHours = 6

function Test-AuthFailure([string]$Text) {
    return [bool]($Text -match $AuthFailurePattern)
}

# 윈도우 알림을 띄운다. 'reminder' 형식이라 직접 닫기 전까지 화면에 남는다.
# pwsh 7에는 WinRT 알림 API가 없으므로 Windows PowerShell 5.1에 맡긴다.
# 한글이 깨지지 않도록 스크립트를 UTF-16 base64(-EncodedCommand)로 넘긴다.
function Show-Toast([string]$Title, [string]$Body) {
    $esc = { param($s) [System.Security.SecurityElement]::Escape($s) }
    $xml = @"
<toast scenario="reminder">
  <visual><binding template="ToastGeneric">
    <text>$(& $esc $Title)</text>
    <text>$(& $esc $Body)</text>
  </binding></visual>
  <actions><action content="닫기" arguments="dismiss" activationType="system"/></actions>
</toast>
"@
    $script = @"
[Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime] | Out-Null
[Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime] | Out-Null
`$doc = New-Object Windows.Data.Xml.Dom.XmlDocument
`$doc.LoadXml(@'
$xml
'@)
`$app = '{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\WindowsPowerShell\v1.0\powershell.exe'
[Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier(`$app).Show([Windows.UI.Notifications.ToastNotification]::new(`$doc))
"@
    $encoded = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($script))
    & powershell.exe -NoProfile -NonInteractive -EncodedCommand $encoded 2>&1 | Out-Null
    return ($LASTEXITCODE -eq 0)
}

# 수집 결과를 보고 알림 상태를 갱신한다.
#   실패 → 마지막 알림 뒤 $AuthAlertRepeatHours 시간이 지났으면 다시 알린다.
#   성공 → 표시 파일을 지워, 다음에 만료되면 곧바로 알리게 한다.
# 반환값은 로그에 남길 문장(알릴 것이 없으면 $null).
function Update-AuthAlert([string]$Output, [string]$StatePath) {
    if (-not (Test-AuthFailure $Output)) {
        if (Test-Path $StatePath) {
            Remove-Item $StatePath -Force
            return '로그인 정상 확인: 알림 상태 초기화'
        }
        return $null
    }

    if (Test-Path $StatePath) {
        $age = (Get-Date) - (Get-Item $StatePath).LastWriteTime
        if ($age.TotalHours -lt $AuthAlertRepeatHours) {
            return ('로그인 실패 (알림은 {0:N1}시간 전에 띄움)' -f $age.TotalHours)
        }
    }

    $shown = Show-Toast '퇴직연금 이슈 수집이 멈췄습니다' `
        'Claude 로그인이 만료됐습니다. Claude Code에서 /login 을 실행해 주세요. 로그인하기 전까지 새 기사가 모이지 않습니다.'
    Set-Content -Path $StatePath -Value (Get-Date -Format 's') -Encoding utf8
    if ($shown) { return '로그인 실패: 사용자에게 알림을 띄움' }
    return '로그인 실패: 알림 띄우기도 실패함'
}
