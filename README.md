# ComfyUI Launcher

A lightweight Windows launcher for ComfyUI Portable with a full updater and startup flag manager.

![ComfyUI Launcher Preview](assets/preview.png)

## Features
* **Launch / Update & Launch** — update ComfyUI core, custom nodes (`ComfyUI-Manager`), and Python dependencies before starting, with a version-diff summary at the end.
* **Startup Flag Manager** — automatically reads ComfyUI's available CLI flags with search, presets, and saved settings.
* **PyTorch CUDA Protection & Cleanup** — verifies CUDA PyTorch after custom node updates and optionally cleans `tmp` / `pip` cache folders before launch.

## Installation

1. Download the latest `ComfyUI_Launcher.zip` from [**Releases**](../../releases/latest).
2. Extract the `ComfyUI_Launcher` folder into your main **ComfyUI Portable** directory, right next to `ComfyUI`, `python_embeded`, and `run_nvidia_gpu.bat`:

   ```text
   ComfyUI_windows_portable/
   ├── ComfyUI/
   ├── python_embeded/
   ├── update/
   ├── run_nvidia_gpu.bat
   └── ComfyUI_Launcher/        <-- place here
       ├── ComfyUI Launcher.exe
       ├── launcher.ps1
       ├── launcher_helper.py
       ├── update_everything.bat
       └── assets/

3.  Double-click ComfyUI Launcher.exe (or pin it to your Desktop / Taskbar).

> **Note:** PyTorch CUDA version is auto-detected from your installed PyTorch (`cu130`, `cu126`, `cu124`, etc.). You can also select a specific CUDA version or CPU mode from **Configure Flags...**.

## Windows SmartScreen / antivirus

`ComfyUI Launcher.exe` is a tiny unsigned program that starts `launcher.ps1` (the actual launcher) in PowerShell. Windows SmartScreen or an antivirus may therefore warn about it. The release is built by the public [GitHub Action](.github/workflows/release.yml) straight from this repository, and every release lists a SHA256 checksum (`SHA256SUMS.txt`) you can compare against your download:

```powershell
Get-FileHash .\ComfyUI_Launcher.zip -Algorithm SHA256
```

If you prefer not to run the exe, you can run `launcher.ps1` directly (right-click, *Run with PowerShell*).

## License

[GNU General Public License v3.0](LICENSE), the same license as ComfyUI.
