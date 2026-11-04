# Запускать из корня репозитория: powershell -ExecutionPolicy Bypass -File check_before_publish.ps1
$ErrorActionPreference = "SilentlyContinue"
$bad = 0
Write-Host "== 1. Запрещённые файлы в индексе git ==" -ForegroundColor Cyan
$tracked = git ls-files
$forbidden = $tracked | Where-Object { $_ -match '(^|/)(Clients|Dumps|Logs|OcrTemp)/|\.bin$|\.log$|\.iolog$|(^|/)settings\.ini$|(^|/)InputOverlay\.ini$|_export\.json$' }
if ($forbidden) { $forbidden | ForEach-Object { Write-Host "  ЗАПРЕЩЕНО: $_" -ForegroundColor Red }; $bad++ } else { Write-Host "  чисто" -ForegroundColor Green }

Write-Host "== 2. Личные пути, почта, имя пользователя в текстовых файлах ==" -ForegroundColor Cyan
$pat = '[A-Za-z]:\\Users\\[^\\\s"]+|[\w.+-]+@[\w-]+\.[\w.]+|' + [regex]::Escape($env:USERNAME)
$hits = $tracked | Where-Object { $_ -match '\.(ahk|ini|md|py|txt|json|ps1)$' } | ForEach-Object { Select-String -Path $_ -Pattern $pat -AllMatches | Where-Object { $_.Line -notmatch '@example\.(com|org)|Users\\Имя|Users\\<' } | ForEach-Object { "  {0}:{1}: {2}" -f $_.Path, $_.LineNumber, $_.Line.Trim() } }
if ($hits) { $hits | Select-Object -First 40; $bad++ } else { Write-Host "  чисто" -ForegroundColor Green }

Write-Host "== 3. Похожее на ключи/токены (значения, не имена переменных) ==" -ForegroundColor Cyan
$sec = $tracked | Where-Object { $_ -match '\.(ahk|ini|json|md|py)$' } | ForEach-Object { Select-String -Path $_ -Pattern '(?i)(token|password|secret|api[_-]?key)\s*[=:]\s*["'']?[A-Za-z0-9+/=_-]{12,}' | ForEach-Object { "  {0}:{1}: {2}" -f $_.Path, $_.LineNumber, $_.Line.Trim() } }
if ($sec) { $sec | Select-Object -First 40; $bad++ } else { Write-Host "  чисто" -ForegroundColor Green }

Write-Host "== 4. Лицензия ==" -ForegroundColor Cyan
if (Select-String -Path LICENSE -Pattern '<ВАШЕ ИМЯ') { Write-Host "  в LICENSE не подставлено имя" -ForegroundColor Yellow; $bad++ } else { Write-Host "  ок" -ForegroundColor Green }

if ($bad -eq 0) { Write-Host "`nМожно публиковать." -ForegroundColor Green } else { Write-Host "`nИсправьте замечания выше перед git push." -ForegroundColor Red }
