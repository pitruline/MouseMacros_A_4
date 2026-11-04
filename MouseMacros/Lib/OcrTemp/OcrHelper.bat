@echo off
powershell -NoProfile -ExecutionPolicy Bypass -File "%~1" -ImagePath "%~2" -Language "%~3" -OutPath "%~4"