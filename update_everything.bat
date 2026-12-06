@echo off
setlocal
cd /d "%~dp0"

:: -------------------------------------------------------------
:: Embedded Python Isolation & Dynamic PyTorch CUDA Detection
:: -------------------------------------------------------------
set "PYTHONNOUSERSITE=1"
set "PATH=%~dp0..\python_embeded;%~dp0..\python_embeded\Scripts;%PATH%"
set "PY=%~dp0..\python_embeded\python.exe"
set "COMFY=%~dp0..\ComfyUI"
set "MANAGER=%COMFY%\custom_nodes\ComfyUI-Manager"
set "FAILLOG=%TEMP%\comfy_node_failures.txt"
set "UPDATLOG=%TEMP%\comfy_update_failures.txt"
set "SNAPSHOT=%TEMP%\comfy_update_snapshot.json"

if not exist "%PY%" (
    echo ERROR: Embedded Python not found: %PY%
    goto :finish
)

if exist "%FAILLOG%" del "%FAILLOG%"
if exist "%UPDATLOG%" del "%UPDATLOG%"
if exist "%SNAPSHOT%" del "%SNAPSHOT%"

:: -------------------------------------------------------------
:: Parse Options (--no-nodes, --no-deps, --no-pause)
:: -------------------------------------------------------------
set "UPDATE_NODES=1"
set "UPDATE_DEPS=1"
set "NO_PAUSE=0"

:parse_args
if "%~1"=="" goto :args_done
if /i "%~1"=="--no-nodes" set "UPDATE_NODES=0"
if /i "%~1"=="--skip-nodes" set "UPDATE_NODES=0"
if /i "%~1"=="--no-deps" set "UPDATE_DEPS=0"
if /i "%~1"=="--no-pause" set "NO_PAUSE=1"
shift
goto :parse_args
:args_done

set "CUDA_TAG=cu130"
if exist "%~dp0launcher_helper.py" (
    for /f "tokens=*" %%T in ('"%PY%" -s "%~dp0launcher_helper.py" get-cuda-tag "%~dp0launcher_config.json" 2^>nul') do (
        if not "%%T"=="" set "CUDA_TAG=%%T"
    )
)

set "TORCH_INDEX=https://download.pytorch.org/whl/%CUDA_TAG%"
set "PIP_EXTRA_INDEX_URL=%TORCH_INDEX%"

echo ==========================================
echo         COMFYUI UPDATE MANAGER
echo ==========================================
echo Update ComfyUI Core:         YES
if "%UPDATE_NODES%"=="1" (echo Update Custom Nodes:         YES) else (echo Update Custom Nodes:         NO)
if "%UPDATE_DEPS%"=="1"  (echo Update Python Dependencies:  YES) else (echo Update Python Dependencies:  NO)
echo PyTorch Target:              %CUDA_TAG%

:: -------------------------------------------------------------
:: Snapshot current versions before updating
:: -------------------------------------------------------------
if exist "%~dp0launcher_helper.py" (
    echo.
    echo Recording current versions...
    "%PY%" -s "%~dp0launcher_helper.py" snapshot "%SNAPSHOT%" "%COMFY%"
)

:: -------------------------------------------------------------
:: Step 1: Update Pip
:: -------------------------------------------------------------
if "%UPDATE_DEPS%"=="1" (
    echo.
    echo Updating pip...
    "%PY%" -s -m pip install --upgrade pip
    if errorlevel 1 echo pip update failed>>"%UPDATLOG%"
)

:: -------------------------------------------------------------
:: Step 2: Update ComfyUI (Stock Behavior: tracks latest master)
:: -------------------------------------------------------------
echo.
echo Updating ComfyUI...
"%PY%" -s "%~dp0..\update\update.py" "%COMFY%"
if errorlevel 1 echo ComfyUI update failed>>"%UPDATLOG%"

if exist "%~dp0..\update\update_new.py" (
    move /y "%~dp0..\update\update_new.py" "%~dp0..\update\update.py"
    echo Running updated updater...
    "%PY%" -s "%~dp0..\update\update.py" "%COMFY%" --skip_self_update
    if errorlevel 1 echo Second ComfyUI update failed>>"%UPDATLOG%"
)

:: -------------------------------------------------------------
:: Step 3 & 4: PyTorch CUDA & ComfyUI Core Requirements
:: -------------------------------------------------------------
if "%UPDATE_DEPS%"=="0" (
    echo.
    echo ==========================================
    echo Skipping Python dependency updates.
    echo ==========================================
    goto :skip_deps
)

echo.
echo ==========================================
echo Ensuring PyTorch [%CUDA_TAG%]
echo ==========================================

call :torch_ok
if errorlevel 1 (
    echo [*] PyTorch is missing or is not the [%CUDA_TAG%] build.
    echo [*] Reinstalling PyTorch [%CUDA_TAG%]
    "%PY%" -s -m pip install --force-reinstall torch torchvision torchaudio --index-url %TORCH_INDEX%
    if errorlevel 1 echo PyTorch installation failed>>"%UPDATLOG%"
) else (
    echo [*] PyTorch [%CUDA_TAG%] is already installed. Checking for updates
    "%PY%" -s -m pip install --upgrade torch torchvision torchaudio --index-url %TORCH_INDEX%
    if errorlevel 1 echo PyTorch update failed>>"%UPDATLOG%"
)

echo.
echo ==========================================
echo Installing ComfyUI core dependencies...
echo ==========================================

:: Running without --upgrade keeps CUDA torch intact while updating frontend/kitchen
"%PY%" -s -m pip install -r "%COMFY%\requirements.txt" pygit2
if errorlevel 1 echo ComfyUI core requirements failed>>"%UPDATLOG%"

:skip_deps

:: -------------------------------------------------------------
:: Step 5: Custom Nodes (Update & Run install.py)
:: -------------------------------------------------------------
if "%UPDATE_NODES%"=="0" (
    echo.
    echo ==========================================
    echo Skipping custom node updates.
    echo ==========================================
    goto :skip_nodes
)

echo.
echo ==========================================
echo Updating custom nodes via Manager...
echo ==========================================
if exist "%MANAGER%\cm-cli.py" (
    "%PY%" -s "%MANAGER%\cm-cli.py" update all
    if errorlevel 1 echo Custom node update failed>>"%UPDATLOG%"
) else (
    echo ComfyUI-Manager CLI not found, skipping cm-cli update.
)

if "%UPDATE_DEPS%"=="0" (
    echo.
    echo Skipping custom node requirements.txt / install.py
    goto :skip_nodes
)

echo.
echo Installing custom node dependencies...
for /d %%D in ("%COMFY%\custom_nodes\*") do (
    if /i not "%%~xD"==".disabled" if /i not "%%~nxD"=="__pycache__" (
        if exist "%%D\requirements.txt" (
            echo.
            echo [%%~nxD] Installing requirements...
            "%PY%" -s -m pip install -r "%%D\requirements.txt"
            if errorlevel 1 echo %%~nxD: requirements.txt failed>>"%FAILLOG%"
        )

        if exist "%%D\install.py" (
            ver >nul
            if exist "%~dp0launcher_helper.py" "%PY%" -s "%~dp0launcher_helper.py" check-install "%%D\install.py"
            if errorlevel 10 (
                echo.
                echo [%%~nxD] Skipping A1111-only install.py
            ) else (
                echo.
                echo [%%~nxD] Running install.py...
                pushd "%%D"
                "%PY%" -s install.py
                if errorlevel 1 echo %%~nxD: install.py failed>>"%FAILLOG%"
                popd
            )
        )
    )
)

:skip_nodes

:: -------------------------------------------------------------
:: Step 6: Post-Node PyTorch Protection Check
:: -------------------------------------------------------------
call :torch_ok
if errorlevel 1 (
    echo.
    echo [!] A custom node changed the PyTorch build
    echo [!] Restoring PyTorch [%CUDA_TAG%]
    "%PY%" -s -m pip install --force-reinstall torch torchvision torchaudio --index-url %TORCH_INDEX%
    if errorlevel 1 echo PyTorch CUDA restore failed>>"%UPDATLOG%"
)

:: -------------------------------------------------------------
:: Step 7: Final GPU Verification
:: -------------------------------------------------------------
echo.
echo ==========================================
echo Final GPU Verification...
echo ==========================================

"%PY%" -s -c "import torch; print('PyTorch Version:', torch.__version__); print('Built CUDA:', torch.version.cuda); print('CUDA Available:', torch.cuda.is_available()); print('Active GPU:', torch.cuda.get_device_name(0) if torch.cuda.is_available() else 'none')"

:: CPU mode has no GPU to verify. For CUDA builds the check above already made sure the right build
:: is installed, so a missing GPU here is a driver/hardware problem and is only reported, not "fixed"
:: with another multi-GB reinstall.
if /i "%CUDA_TAG%"=="cpu" goto :skip_gpu_check
"%PY%" -s -c "import torch; assert torch.cuda.is_available()" >nul 2>&1
if errorlevel 1 (
    echo.
    echo WARNING: the PyTorch CUDA build is installed but no GPU is available right now.
    echo          Check your NVIDIA driver and GPU. PyTorch was not reinstalled.
    echo PyTorch CUDA build installed but no GPU available>>"%UPDATLOG%"
)
:skip_gpu_check

if "%UPDATE_DEPS%"=="1" (
    echo.
    echo Checking dependency consistency...
    "%PY%" -s -m pip check
    if errorlevel 1 echo pip check reported dependency conflicts>>"%UPDATLOG%"
)

:: -------------------------------------------------------------
:: Step 8: Update Report & Refresh Flag Cache
:: -------------------------------------------------------------
if exist "%~dp0launcher_helper.py" (
    "%PY%" -s "%~dp0launcher_helper.py" extract-flags "%COMFY%" "%~dp0flags_cache.json" >nul 2>&1
    if exist "%SNAPSHOT%" (
        "%PY%" -s "%~dp0launcher_helper.py" report "%SNAPSHOT%" "%COMFY%"
        del "%SNAPSHOT%" >nul 2>&1
    )
)

echo.
echo ==========================================
echo               UPDATE REPORT
echo ==========================================

if "%UPDATE_NODES%"=="0" (
    echo Custom node updates were disabled.
) else if "%UPDATE_DEPS%"=="0" (
    echo Custom node git repos updated; dependency installers were skipped.
) else (
    if exist "%FAILLOG%" (
        echo.
        echo Custom node failures:
        type "%FAILLOG%"
    ) else (
        echo All custom node dependency installers completed successfully.
    )
)

if exist "%UPDATLOG%" (
    echo.
    echo Other update problems:
    type "%UPDATLOG%"
) else (
    echo Everything updated and verified successfully!
)

echo.
echo Done.

:finish
echo.
if "%NO_PAUSE%"=="0" pause
endlocal
goto :eof

:: -------------------------------------------------------------
:: Is the installed PyTorch the build %CUDA_TAG% asks for ("cpu" or e.g. "cu130")?
:: Looks at the build, not at torch.cuda.is_available(), so a GPU or driver hiccup
:: can never trigger a reinstall. Sets errorlevel 0 = yes, 1 = no / missing.
:: -------------------------------------------------------------
:torch_ok
if exist "%~dp0launcher_helper.py" (
    "%PY%" -s "%~dp0launcher_helper.py" check-torch %CUDA_TAG% >nul 2>&1
) else if /i "%CUDA_TAG%"=="cpu" (
    "%PY%" -s -c "import torch; assert not torch.version.cuda" >nul 2>&1
) else (
    "%PY%" -s -c "import torch; assert torch.version.cuda" >nul 2>&1
)
exit /b %errorlevel%
