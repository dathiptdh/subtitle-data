@echo off
setlocal EnableDelayedExpansion
chcp 65001 >nul
title SubTube Cloud Worker
set "PYTHONUNBUFFERED=1"

echo ==================================================
echo   SUBTUBE CLOUD WORKER (Tu dong cai dat + chay)
echo ==================================================
echo.

set "PATH=%LOCALAPPDATA%\Programs\Python\Python311;%LOCALAPPDATA%\Programs\Python\Python311\Scripts;C:\Program Files\Python311;C:\Program Files\Python311\Scripts;C:\Program Files\nodejs;%PATH%"

echo [%time:~0,8%] [1/5] Kiem tra Python...
where python >nul 2>&1
if errorlevel 1 (
    echo [%time:~0,8%]   Chua co Python, dang cai Python 3.11...
    winget install -e --id Python.Python.3.11 --silent --accept-package-agreements --accept-source-agreements
)
where python >nul 2>&1
if errorlevel 1 (
    echo [%time:~0,8%] LOI: Khong cai duoc Python. Hay cai Python 3.11 thu cong.
    pause
    exit /b 1
)
for /f "tokens=*" %%v in ('python --version 2^>^&1') do echo [%time:~0,8%]   %%v - OK

echo.
echo [%time:~0,8%] [2/5] Kiem tra FFmpeg...
where ffmpeg >nul 2>&1
if errorlevel 1 (
    echo [%time:~0,8%]   Chua co FFmpeg, dang cai...
    winget install -e --id Gyan.FFmpeg --silent --accept-package-agreements --accept-source-agreements
)
where ffmpeg >nul 2>&1
if errorlevel 1 (
    echo [%time:~0,8%] LOI: Khong cai duoc FFmpeg.
    pause
    exit /b 1
)
for /f "tokens=*" %%v in ('ffmpeg -version 2^>^&1 ^| findstr /b "ffmpeg version"') do echo [%time:~0,8%]   %%v

echo.
echo [%time:~0,8%] [3/5] Kiem tra Node.js...
where node >nul 2>&1
if errorlevel 1 (
    echo [%time:~0,8%]   Chua co Node.js, dang cai...
    winget install -e --id OpenJS.NodeJS.LTS --silent --accept-package-agreements --accept-source-agreements
)
where node >nul 2>&1
if errorlevel 1 (
    echo [%time:~0,8%]   Canh bao: Chua co Node.js, co the cham hon.
) else (
    echo [%time:~0,8%]   Node.js da co san.
)

echo.
echo [%time:~0,8%] [4/5] Kiem tra thu vien Python...
echo [%time:~0,8%]   Goi nao co san se bao [OK], goi nao thieu se cai va hien tien do

for %%P in (faster-whisper pypinyin PyGithub requests openai python-dotenv yt-dlp ctranslate2) do (
    python -m pip show %%P >nul 2>&1
    if errorlevel 1 (
        echo [%time:~0,8%]   [THIEU] %%P - Dang cai dat...
        python -m pip install %%P --timeout 120
    ) else (
        echo [%time:~0,8%]   [OK] %%P
    )
)

echo [%time:~0,8%]   Kiem tra nvidia-cublas-cu12 va nvidia-cudnn-cu12 (tuy chon cho GPU)...
python -m pip show nvidia-cublas-cu12 >nul 2>&1
if errorlevel 1 (
    echo [%time:~0,8%]   [THIEU] nvidia-cublas-cu12 - Dang cai, co the lau...
    python -m pip install nvidia-cublas-cu12 --timeout 180
) else (
    echo [%time:~0,8%]   [OK] nvidia-cublas-cu12
)

python -m pip show nvidia-cudnn-cu12 >nul 2>&1
if errorlevel 1 (
    echo [%time:~0,8%]   [THIEU] nvidia-cudnn-cu12 - Dang cai, co the lau...
    python -m pip install nvidia-cudnn-cu12 --timeout 180
) else (
    echo [%time:~0,8%]   [OK] nvidia-cudnn-cu12
)

echo.
echo [%time:~0,8%] [5/5] Bat dau xu ly video...
echo.
python -u "%~dp0cloud_worker.py" %*
set "EXIT_CODE=%ERRORLEVEL%"

echo.
echo ==================================================
echo [%time:~0,8%] Da ket thuc (Ma thoat: %EXIT_CODE%)
echo NHO: Thu hoi token GitHub phu va RELEASE may ao ngay!
echo ==================================================
pause
exit /b %EXIT_CODE%