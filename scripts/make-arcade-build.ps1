# Daily Arcade 플랫폼 전용 빌드 생성.
#
# 웹/Play용 index.html은 그대로 두고, 여기서 Arcade SDK를 쓰는 별도 빌드를 찍어낸다.
#  - CrazyGames SDK 로더와 서비스 워커 등록을 빼고 Arcade SDK(/__sdk/v1.js)를 넣는다.
#    (플랫폼 게임 CDN은 서비스 워커 스크립트 요청을 403으로 막는다)
#  - Firebase 리더보드를 끈다 (LB_URL=''). 순위는 플랫폼이 맡는다.
#  - 게임 시작/종료를 Arcade.gameplay에, 게임오버 공식 점수(세 런 합계)를 Arcade.score.submit에 연결하고,
#    게임오버 때 판 사이 광고(Arcade.ad.break)를 요청한다.
#    플랫폼 밖에서 열면 SDK가 로컬 모드로 돌아가므로 이 빌드도 단독으로 열린다.
#
#   .\scripts\make-arcade-build.ps1
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$html = [System.IO.File]::ReadAllText("$root\index.html", [System.Text.Encoding]::UTF8)
# 줄바꿈을 LF로 통일한다. 체크아웃 설정(CRLF/LF)에 따라 아래 패턴이 어긋나지 않게.
$html = $html -replace "`r`n", "`n"

function Replace-Once([string]$text, [string]$old, [string]$new, [string]$what) {
  if (($text -split [regex]::Escape($old)).Count -ne 2) { throw "$what 를 정확히 한 번 찾지 못했습니다 — index.html 구조가 바뀌었는지 확인" }
  return $text.Replace($old, $new)
}

# --- 1. CrazyGames SDK 로더 → 제거 (Arcade SDK는 아래에서 별도 <script src>로 넣는다) ---
$cgPattern = '(?s)// CrazyGames SDK.*?\n\}\)\(\);'
if ($html -notmatch $cgPattern) { throw 'CrazyGames SDK 블록을 찾지 못했습니다' }
$html = [regex]::Replace($html, $cgPattern, '// Arcade SDK는 바로 위 <script src="/__sdk/v1.js">에서 로드된다 (Daily Arcade 빌드)', 1)

# --- 2. 서비스 워커 등록 제거 ---
$swPattern = "(?s)// PWA 서비스워커 등록.*?\n\}\n"
if ($html -notmatch $swPattern) { throw '서비스 워커 등록 블록을 찾지 못했습니다' }
$html = [regex]::Replace($html, $swPattern, '', 1)

# --- 3. Arcade SDK 로드: 첫 인라인 스크립트(방금 비운 로더 자리) 바로 앞에 넣는다 ---
$marker = "<script>`n// Arcade SDK는"
$html = Replace-Once $html $marker ("<script src=`"/__sdk/v1.js`"></script>`n" + $marker) 'SDK 삽입 지점'

# --- 4. Firebase 리더보드 끄기 ---
$html = Replace-Once $html "const LB_URL = 'https://neon-glide-6e378-default-rtdb.firebaseio.com/neonglide';" "const LB_URL = '';   // Daily Arcade 빌드: 순위는 플랫폼이 맡는다" 'LB_URL'

# --- 5. 게임플레이 구간과 점수 제출 ---
$startLine = "    try { if (window.CrazyGames) CrazyGames.SDK.game.gameplayStart(); } catch (_) {}"
$html = Replace-Once $html $startLine ($startLine + "`n    try { if (window.Arcade) window.Arcade.gameplay.start(); } catch (_) {}") 'gameplayStart'

$stopLine = "    try { if (window.CrazyGames) CrazyGames.SDK.game.gameplayStop(); } catch (_) {}"
$stopNew = $stopLine + @"

    try { if (window.Arcade) window.Arcade.gameplay.stop(); } catch (_) {}
    // 공식 점수 = 오늘 세 런 최고점의 합. 어느 런을 개선해도 단조 증가하므로 그대로 최고점 보드에 맞는다.
    try { if (window.Arcade && submitScore > 0) window.Arcade.score.submit({ score: submitScore }); } catch (_) {}
    // 판 사이 광고 요청. 첫 판 전 금지·90초 간격 같은 빈도 제한은 플랫폼이 판단한다.
    try { if (window.Arcade) window.Arcade.ad.break('next'); } catch (_) {}
"@ -replace "`r`n", "`n"
$html = Replace-Once $html $stopLine $stopNew 'gameplayStop'

# --- 검증 ---
if ($html -match 'sdk\.crazygames\.com') { throw 'CrazyGames SDK가 남아 있습니다' }
if ($html -match 'serviceWorker\.register') { throw '서비스 워커 등록이 남아 있습니다' }
if ($html -match 'neon-glide-6e378') { throw 'Firebase 리더보드 주소가 남아 있습니다' }
if ($html -notmatch 'Arcade\.score\.submit' -or $html -notmatch '/__sdk/v1\.js') { throw 'Arcade SDK 연결 실패' }

# --- 출력 ---
$out = "$root\dist\arcade"
if (Test-Path $out) { Remove-Item $out -Recurse -Force }
New-Item -ItemType Directory -Path $out -Force | Out-Null
[System.IO.File]::WriteAllText("$out\index.html", $html, (New-Object System.Text.UTF8Encoding $false))
'manifest.webmanifest','icon-192.png','icon-512.png','icon-maskable-512.png' | ForEach-Object { Copy-Item "$root\$_" $out }

# 인라인 스크립트 문법 검사 — 깨진 빌드를 내보내지 않는다
$i = 0
foreach ($m in [regex]::Matches($html, '(?s)<script>(.*?)</script>')) {
  $i++
  $tmp = [System.IO.Path]::GetTempFileName() + '.js'
  [System.IO.File]::WriteAllText($tmp, $m.Groups[1].Value, [System.Text.Encoding]::UTF8)
  node --check $tmp
  if ($LASTEXITCODE -ne 0) { throw "Arcade 빌드 인라인 스크립트 $i 문법 오류" }
  Remove-Item $tmp -Force
}
"Arcade 빌드 생성 완료: $out (인라인 스크립트 $($i)개 검사 통과)"
