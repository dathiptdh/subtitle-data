@echo off
setlocal EnableDelayedExpansion
chcp 65001 >nul
title SubTube Cloud Worker
set "PYTHONUNBUFFERED=1"

echo ==================================================
echo   SUBTUBE CLOUD WORKER (Tu dong cai dat + chay)
echo ==================================================
echo.

set "TS=%time: =0%"
set "WINGET_LINKS=%LOCALAPPDATA%\Microsoft\WinGet\Links"
set "PATH=%WINGET_LINKS%;%LOCALAPPDATA%\Programs\Python\Python311;%LOCALAPPDATA%\Programs\Python\Python311\Scripts;C:\Program Files\Python311;C:\Program Files\Python311\Scripts;C:\Program Files\nodejs;%PATH%"

:: ============================================================
:: [1/5] PYTHON THAT - tranh alias gia Microsoft Store
:: ============================================================
echo [%TS:~0,8%] [1/5] Kiem tra Python that...
set "PYEXE="

if exist "%LOCALAPPDATA%\Programs\Python\Python311\python.exe" set "PYEXE=%LOCALAPPDATA%\Programs\Python\Python311\python.exe"
if not defined PYEXE if exist "C:\Program Files\Python311\python.exe" set "PYEXE=C:\Program Files\Python311\python.exe"

if not defined PYEXE (
    for /d %%D in ("%LOCALAPPDATA%\Programs\Python\Python3*") do (
        if exist "%%D\python.exe" set "PYEXE=%%D\python.exe"
    )
)
if not defined PYEXE (
    for /d %%D in ("C:\Program Files\Python3*") do (
        if exist "%%D\python.exe" set "PYEXE=%%D\python.exe"
    )
)

:: Kiem tra lenh python trong PATH co phai Python that khong
if not defined PYEXE (
    python -c "import sys; assert sys.version_info >= (3,10)" >nul 2>&1
    if not errorlevel 1 set "PYEXE=python"
)

if not defined PYEXE (
    echo [%TS:~0,8%]   Chua co Python that, dang cai Python 3.11...
    where winget >nul 2>&1
    if not errorlevel 1 (
        winget install -e --id Python.Python.3.11 --scope user --silent --accept-package-agreements --accept-source-agreements
    )
    :: Lam moi PATH ngay lap tuc
    if exist "%WINGET_LINKS%\python.exe" set "PATH=%WINGET_LINKS%;%PATH%"
    if exist "%LOCALAPPDATA%\Programs\Python\Python311\python.exe" set "PYEXE=%LOCALAPPDATA%\Programs\Python\Python311\python.exe"
)

if not defined PYEXE if exist "%LOCALAPPDATA%\Programs\Python\Python311\python.exe" set "PYEXE=%LOCALAPPDATA%\Programs\Python\Python311\python.exe"
if not defined PYEXE if exist "C:\Program Files\Python311\python.exe" set "PYEXE=C:\Program Files\Python311\python.exe"

if not defined PYEXE (
    echo [%TS:~0,8%]   Dang tai Python 3.11.9 installer truc tiep...
    powershell -NoProfile -Command "Invoke-WebRequest -Uri 'https://www.python.org/ftp/python/3.11.9/python-3.11.9-amd64.exe' -OutFile ($env:TEMP + '\py311.exe'); Start-Process -FilePath ($env:TEMP + '\py311.exe') -ArgumentList '/quiet InstallAllUsers=0 PrependPath=1 Include_test=0' -Wait"
    if exist "%LOCALAPPDATA%\Programs\Python\Python311\python.exe" set "PYEXE=%LOCALAPPDATA%\Programs\Python\Python311\python.exe"
    if not defined PYEXE if exist "C:\Program Files\Python311\python.exe" set "PYEXE=C:\Program Files\Python311\python.exe"
)

if not defined PYEXE (
    echo [%TS:~0,8%] LOI: Khong tim thay hoac cai duoc Python that.
    pause
    exit /b 1
)

for %%P in ("%PYEXE%") do set "PYDIR=%%~dpP"
set "PATH=%PYDIR%;%PYDIR%Scripts;%PATH%"

for /f "tokens=*" %%v in ('"%PYEXE%" --version 2^>^&1') do echo [%TS:~0,8%]   %%v - OK
echo [%TS:~0,8%]   Duong dan: %PYEXE%

:: ============================================================
:: [2/5] FFMPEG - lam moi PATH va quet truc tiep WinGet Packages
:: ============================================================
echo.
echo [%TS:~0,8%] [2/5] Kiem tra FFmpeg...
where ffmpeg >nul 2>&1
if errorlevel 1 (
    echo [%TS:~0,8%]   Chua co FFmpeg, dang cai...
    where winget >nul 2>&1
    if not errorlevel 1 (
        winget install -e --id Gyan.FFmpeg --silent --accept-package-agreements --accept-source-agreements
    )
)

:: Lam moi PATH tu registry
for /f "tokens=2*" %%A in ('reg query "HKCU\Environment" /v Path 2^>nul') do set "USERPATH=%%B"
for /f "tokens=2*" %%A in ('reg query "HKLM\SYSTEM\CurrentControlSet\Control\Session Manager\Environment" /v Path 2^>nul') do set "SYSPATH=%%B"
if defined USERPATH set "PATH=%USERPATH%;%PATH%"
if defined SYSPATH set "PATH=%SYSPATH%;%PATH%"

where ffmpeg >nul 2>&1
if errorlevel 1 (
    if exist "%WINGET_LINKS%\ffmpeg.exe" set "PATH=%WINGET_LINKS%;%PATH%"
    for /f "delims=" %%F in ('dir /s /b "%LOCALAPPDATA%\Microsoft\WinGet\Packages\Gyan.FFmpeg*\bin\ffmpeg.exe" 2^>nul') do (
        set "FFDIR=%%~dpF"
        set "PATH=%%~dpF;!PATH!"
    )
)

where ffmpeg >nul 2>&1
if errorlevel 1 (
    echo [%TS:~0,8%]   Thu tai FFmpeg ban zip truc tiep...
    powershell -NoProfile -Command "Invoke-WebRequest -Uri 'https://www.gyan.dev/ffmpeg/builds/ffmpeg-release-essentials.zip' -OutFile ($env:TEMP + '\ffmpeg.zip'); Expand-Archive -Path ($env:TEMP + '\ffmpeg.zip') -DestinationPath 'C:\ffmpeg' -Force"
    for /d %%D in ("C:\ffmpeg\ffmpeg-*") do (
        if exist "%%D\bin\ffmpeg.exe" set "PATH=%%D\bin;!PATH!"
    )
)

where ffmpeg >nul 2>&1
if errorlevel 1 (
    echo [%TS:~0,8%] LOI: Khong cai duoc FFmpeg.
    pause
    exit /b 1
)
for /f "tokens=*" %%v in ('ffmpeg -version 2^>^&1 ^| findstr /b "ffmpeg version"') do echo [%TS:~0,8%]   %%v

:: ============================================================
:: [3/5] NODE.JS - ho tro yt-dlp tot hon
:: ============================================================
echo.
echo [%TS:~0,8%] [3/5] Kiem tra Node.js...
where node >nul 2>&1
if errorlevel 1 (
    echo [%TS:~0,8%]   Chua co Node.js, dang cai...
    where winget >nul 2>&1
    if not errorlevel 1 (
        winget install -e --id OpenJS.NodeJS.LTS --silent --accept-package-agreements --accept-source-agreements
    )
    if exist "C:\Program Files\nodejs\node.exe" set "PATH=C:\Program Files\nodejs;%PATH%"
    if exist "%WINGET_LINKS%\node.exe" set "PATH=%WINGET_LINKS%;%PATH%"
)

where node >nul 2>&1
if errorlevel 1 (
    echo [%TS:~0,8%]   Canh bao: Chua co Node.js, yt-dlp van chay nhung co the cham hon.
) else (
    for /f "tokens=*" %%v in ('node -v 2^>^&1') do echo [%TS:~0,8%]   Node %%v - OK
)

:: ============================================================
:: [4/5] THU VIEN PYTHON
:: ============================================================
echo.
echo [%TS:~0,8%] [4/5] Kiem tra thu vien Python...
"%PYEXE%" -c "import faster_whisper, pypinyin, github, openai, yt_dlp, requests, dotenv" >nul 2>&1
if errorlevel 1 (
    echo [%TS:~0,8%]   Dang cai thu vien con thieu...
    "%PYEXE%" -m pip install --upgrade pip --quiet
    "%PYEXE%" -m pip install --quiet faster-whisper "av<19" pypinyin PyGithub requests openai python-dotenv
    "%PYEXE%" -m pip install --quiet -U --pre "yt-dlp[default]"
) else (
    echo [%TS:~0,8%]   Thu vien Python co ban da du - OK
)

echo [%TS:~0,8%]   Kiem tra CUDA libs cho GPU...
"%PYEXE%" -c "import nvidia.cublas, nvidia.cudnn" >nul 2>&1
if errorlevel 1 (
    echo [%TS:~0,8%]   Dang cai nvidia-cublas-cu12 va nvidia-cudnn-cu12...
    "%PYEXE%" -m pip install --quiet --timeout 120 nvidia-cublas-cu12 nvidia-cudnn-cu12
    if errorlevel 1 (
        echo [%TS:~0,8%]   Canh bao: Khong cai duoc CUDA libs, se fallback CPU neu GPU loi.
    ) else (
        echo [%TS:~0,8%]   CUDA libs da cai xong - OK
    )
) else (
    echo [%TS:~0,8%]   CUDA libs da co san - OK
)

:: ============================================================
:: [5/5] CHAY WORKER
:: ============================================================
echo.
echo [%TS:~0,8%] [5/5] Bat dau xu ly video...
echo.
pushd "%~dp0"
"%PYEXE%" -u "%~dp0cloud_worker.py" %*
set "EXIT_CODE=%ERRORLEVEL%"
popd

echo.
echo ==================================================
echo [%TS:~0,8%] Da ket thuc. Ma thoat: %EXIT_CODE%
echo NHO: Thu hoi token GitHub phu va RELEASE may ao ngay!
echo ==================================================
pause
exit /b %EXIT_CODE%