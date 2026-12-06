import argparse
import ast
import importlib.metadata
import json
import os
import re
import shlex
import shutil
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path
from typing import Optional


# =====================================================================
# 1. Version Snapshot & Update Diff Report
# =====================================================================
def normalize_pkg_name(name: str) -> str:
    return re.sub(r"[-_.]+", "-", name).lower()


def find_git_exe() -> Optional[str]:
    git_exe = shutil.which("git")
    if git_exe:
        return git_exe

    candidates = [
        Path(os.environ.get("ProgramFiles", r"C:\Program Files")) / "Git" / "cmd" / "git.exe",
        Path(os.environ.get("ProgramFiles(x86)", r"C:\Program Files (x86)")) / "Git" / "cmd" / "git.exe",
        Path(sys.executable).resolve().parent.parent / "git" / "cmd" / "git.exe",
    ]
    for path in candidates:
        if path.is_file():
            return str(path)
    return None


def read_git_head_fallback(repo_dir: Path) -> Optional[dict]:
    git_dir = repo_dir / ".git"
    head_file = git_dir / "HEAD"
    if not head_file.is_file():
        return None

    try:
        head_text = head_file.read_text(encoding="utf-8", errors="replace").strip()
    except OSError:
        return None

    full_hash = ""
    if head_text.startswith("ref:"):
        ref_name = head_text[4:].strip()
        ref_file = git_dir / ref_name
        if ref_file.is_file():
            full_hash = ref_file.read_text(encoding="utf-8", errors="replace").strip()
        else:
            packed = git_dir / "packed-refs"
            if packed.is_file():
                for line in packed.read_text(encoding="utf-8", errors="replace").splitlines():
                    if line.startswith("#") or line.startswith("^"):
                        continue
                    parts = line.split(" ", 1)
                    if len(parts) == 2 and parts[1].strip() == ref_name:
                        full_hash = parts[0].strip()
                        break
    elif re.fullmatch(r"[0-9a-fA-F]{7,40}", head_text):
        full_hash = head_text

    if not full_hash:
        return None
    return {"full": full_hash, "short": full_hash[:7], "date": ""}


def get_git_info(repo_dir: Path, git_exe: Optional[str]) -> Optional[dict]:
    if not (repo_dir / ".git").exists():
        return None

    if git_exe:
        try:
            proc = subprocess.run(
                [git_exe, "-c", "safe.directory=*", "-C", str(repo_dir), "log", "-1", "--format=%H%n%h%n%cs"],
                capture_output=True,
                text=True,
                encoding="utf-8",
                errors="replace",
                timeout=10,
            )
            if proc.returncode == 0:
                lines = [line.strip() for line in proc.stdout.strip().splitlines()]
                if len(lines) >= 3:
                    return {"full": lines[0], "short": lines[1], "date": lines[2]}
        except Exception:
            pass

    try:
        import pygit2  # type: ignore

        repo = pygit2.Repository(str(repo_dir))
        commit = repo.revparse_single("HEAD")
        full_hash = str(commit.id)
        date_str = datetime.fromtimestamp(commit.commit_time, tz=timezone.utc).strftime("%Y-%m-%d")
        return {"full": full_hash, "short": full_hash[:7], "date": date_str}
    except Exception:
        pass

    return read_git_head_fallback(repo_dir)


def count_commits_between(repo_dir: Path, old_full: str, new_full: str, git_exe: Optional[str]) -> Optional[int]:
    if not git_exe or not old_full or not new_full or old_full == new_full:
        return None
    try:
        proc = subprocess.run(
            [git_exe, "-c", "safe.directory=*", "-C", str(repo_dir), "rev-list", "--count", f"{old_full}..{new_full}"],
            capture_output=True,
            text=True,
            timeout=10,
        )
        if proc.returncode == 0 and proc.stdout.strip().isdigit():
            return int(proc.stdout.strip())
    except Exception:
        pass
    return None


def get_comfy_version(comfy_dir: Path) -> Optional[str]:
    version_file = comfy_dir / "comfyui_version.py"
    if version_file.is_file():
        text = version_file.read_text(encoding="utf-8", errors="replace")
        match = re.search(r"""__version__\s*=\s*["']([^"']+)["']""", text)
        if match:
            return match.group(1)

    pyproject = comfy_dir / "pyproject.toml"
    if pyproject.is_file():
        text = pyproject.read_text(encoding="utf-8", errors="replace")
        match = re.search(r"""(?m)^version\s*=\s*["']([^"']+)["']""", text)
        if match:
            return match.group(1)
    return None


def get_pip_packages() -> dict:
    packages = {}
    try:
        proc = subprocess.run(
            [sys.executable, "-s", "-m", "pip", "list", "--format=json"],
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
            timeout=30,
        )
        if proc.returncode == 0:
            for item in json.loads(proc.stdout):
                name = item["name"]
                packages[normalize_pkg_name(name)] = {
                    "name": name,
                    "version": item["version"],
                }
            return packages
    except Exception:
        pass

    for dist in importlib.metadata.distributions():
        name = dist.metadata.get("Name")
        if name:
            packages[normalize_pkg_name(name)] = {
                "name": name,
                "version": dist.version,
            }
    return packages


def get_custom_nodes(comfy_dir: Path, git_exe: Optional[str]) -> dict:
    nodes = {}
    nodes_dir = comfy_dir / "custom_nodes"
    if not nodes_dir.is_dir():
        return nodes

    for entry in sorted(nodes_dir.iterdir(), key=lambda p: p.name.lower()):
        if not entry.is_dir():
            continue
        if entry.name.startswith(".") or entry.name == "__pycache__" or entry.name.lower().endswith(".disabled"):
            continue
        info = get_git_info(entry, git_exe)
        if info:
            nodes[entry.name] = info
    return nodes


def collect_state(comfy_dir: Path) -> dict:
    git_exe = find_git_exe()
    return {
        "comfy_version": get_comfy_version(comfy_dir),
        "comfy_git": get_git_info(comfy_dir, git_exe),
        "custom_nodes": get_custom_nodes(comfy_dir, git_exe),
        "packages": get_pip_packages(),
    }


def format_git_label(version: Optional[str], git_info: Optional[dict]) -> str:
    parts = []
    if version:
        parts.append(version)
    if git_info:
        git_str = git_info["short"]
        if git_info.get("date"):
            git_str += f", {git_info['date']}"
        parts.append(f"({git_str})" if version else git_str)
    return " ".join(parts) if parts else "unknown"


def print_report(before: dict, after: dict, comfy_dir: Path) -> None:
    git_exe = find_git_exe()

    print()
    print("==========================================")
    print("             WHAT GOT UPDATED")
    print("==========================================")

    print("\n[ComfyUI Core]")
    b_ver, a_ver = before.get("comfy_version"), after.get("comfy_version")
    b_git, a_git = before.get("comfy_git"), after.get("comfy_git")
    b_hash = b_git["full"] if b_git else None
    a_hash = a_git["full"] if a_git else None

    if b_ver == a_ver and b_hash == a_hash:
        print(f"  No change: {format_git_label(a_ver, a_git)}")
    else:
        count = count_commits_between(comfy_dir, b_hash, a_hash, git_exe)
        suffix = f" (+{count} commit{'s' if count != 1 else ''})" if count is not None else ""
        print(f"  {format_git_label(b_ver, b_git)} -> {format_git_label(a_ver, a_git)}{suffix}")

    print("\n[Custom Nodes]")
    b_nodes = before.get("custom_nodes", {})
    a_nodes = after.get("custom_nodes", {})
    all_node_names = sorted(set(b_nodes) | set(a_nodes), key=str.lower)

    updated_nodes, added_nodes, removed_nodes = [], [], []
    unchanged_count = 0

    for name in all_node_names:
        b_info = b_nodes.get(name)
        a_info = a_nodes.get(name)
        if b_info and a_info:
            if b_info["full"] != a_info["full"]:
                count = count_commits_between(comfy_dir / "custom_nodes" / name, b_info["full"], a_info["full"], git_exe)
                suffix = f" (+{count} commit{'s' if count != 1 else ''})" if count is not None else ""
                updated_nodes.append(
                    f"  {name}: {format_git_label(None, b_info)} -> {format_git_label(None, a_info)}{suffix}"
                )
            else:
                unchanged_count += 1
        elif a_info and not b_info:
            added_nodes.append(f"  + {name}: {format_git_label(None, a_info)}")
        elif b_info and not a_info:
            removed_nodes.append(f"  - {name}: {format_git_label(None, b_info)}")

    if not updated_nodes and not added_nodes and not removed_nodes:
        print(f"  No custom nodes changed ({unchanged_count} checked)")
    else:
        for line in updated_nodes + added_nodes + removed_nodes:
            print(line)
        if unchanged_count:
            print(f"  ({unchanged_count} other node{'s' if unchanged_count != 1 else ''} unchanged)")

    print("\n[Python Packages]")
    b_pkgs = before.get("packages", {})
    a_pkgs = after.get("packages", {})
    updated_pkgs, added_pkgs, removed_pkgs = [], [], []

    for key in sorted(set(b_pkgs) | set(a_pkgs)):
        b_pkg, a_pkg = b_pkgs.get(key), a_pkgs.get(key)
        if b_pkg and a_pkg:
            if b_pkg["version"] != a_pkg["version"]:
                updated_pkgs.append(f"    {a_pkg['name']}: {b_pkg['version']} -> {a_pkg['version']}")
        elif a_pkg and not b_pkg:
            added_pkgs.append(f"    {a_pkg['name']}: {a_pkg['version']}")
        elif b_pkg and not a_pkg:
            removed_pkgs.append(f"    {b_pkg['name']}: {b_pkg['version']}")

    if not updated_pkgs and not added_pkgs and not removed_pkgs:
        print("  No Python packages changed.")
    else:
        if updated_pkgs:
            print(f"  Updated ({len(updated_pkgs)}):")
            for line in updated_pkgs:
                print(line)
        if added_pkgs:
            print(f"  Installed ({len(added_pkgs)}):")
            for line in added_pkgs:
                print(line)
        if removed_pkgs:
            print(f"  Removed ({len(removed_pkgs)}):")
            for line in removed_pkgs:
                print(line)


# =====================================================================
# 2. A1111 install.py Detector
# =====================================================================
def is_a1111_install_script(script_path: Path) -> bool:
    try:
        tree = ast.parse(script_path.read_text(encoding="utf-8", errors="replace"))
    except Exception:
        return False

    for node in tree.body:
        if isinstance(node, ast.Import) and any(alias.name == "launch" for alias in node.names):
            return True
        if isinstance(node, ast.ImportFrom) and node.module == "launch":
            return True
    return False


# =====================================================================
# 3. Live ComfyUI CLI Flag Extractor
# =====================================================================
def _safe_str(val) -> str:
    if val is None or val is argparse.SUPPRESS:
        return ""
    if hasattr(val, "value"):
        return str(val.value)
    if isinstance(val, (list, tuple)):
        return " ".join(_safe_str(v) for v in val)
    return str(val)


def extract_flags_from_cli_args(comfy_dir: Path) -> Optional[list]:
    orig_argv = sys.argv[:]
    orig_path = sys.path[:]
    try:
        sys.argv = ["main.py"]
        if str(comfy_dir) not in sys.path:
            sys.path.insert(0, str(comfy_dir))
        import comfy.cli_args as cli_args  # type: ignore

        parser = cli_args.parser
        flags = []
        seen = set()

        for action in parser._actions:
            long_opts = [opt for opt in action.option_strings if opt.startswith("--")]
            if not long_opts:
                continue
            flag_name = long_opts[0]
            if flag_name in ("--help",) or flag_name in seen:
                continue
            seen.add(flag_name)

            is_bool = action.nargs == 0
            value_optional = action.nargs in ("?", "*")
            multi_value = action.nargs in ("*", "+")

            choices = []
            if action.choices:
                choices = [_safe_str(c) for c in action.choices]

            default_str = ""
            if not is_bool:
                default_str = _safe_str(action.default)

            help_text = (action.help or "").replace("%(default)s", default_str or "none")
            help_text = re.sub(r"\s+", " ", help_text).strip()

            flags.append({
                "flag": flag_name,
                "takes_value": not is_bool,
                "value_optional": bool(value_optional),
                "multi_value": bool(multi_value),
                "choices": choices,
                "default": default_str,
                "help": help_text,
            })

        return flags
    except BaseException:
        return None
    finally:
        sys.argv = orig_argv
        sys.path = orig_path


def extract_flags_from_help(comfy_dir: Path) -> list:
    proc = subprocess.run(
        [sys.executable, "-s", str(comfy_dir / "main.py"), "--help"],
        cwd=str(comfy_dir.parent),
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        timeout=30,
    )
    flags = []
    seen = set()
    pattern = re.compile(
        r"^\s*(?:-\w,\s*)?(--[a-zA-Z0-9][a-zA-Z0-9_-]*)(?:[ \t]+([^\s,]+(?:\s+[^\s,]+)?))?(?:\s{2,}(.*))?$"
    )
    for line in proc.stdout.splitlines():
        m = pattern.match(line)
        if not m:
            continue
        flag_name = m.group(1)
        if flag_name == "--help" or flag_name in seen:
            continue
        seen.add(flag_name)
        arg_hint = (m.group(2) or "").strip()
        help_text = (m.group(3) or "").strip()
        flags.append({
            "flag": flag_name,
            "takes_value": bool(arg_hint),
            "value_optional": arg_hint.startswith("["),
            "multi_value": "..." in arg_hint or arg_hint.startswith("["),
            "choices": [],
            "default": "",
            "help": help_text,
        })
    return flags


def extract_flags(comfy_dir: Path, cache_path: Path) -> list:
    flags = extract_flags_from_cli_args(comfy_dir)
    if not flags:
        flags = extract_flags_from_help(comfy_dir)
    cache_path.write_text(json.dumps(flags, indent=2), encoding="utf-8")
    return flags


# =====================================================================
# 4. Pre-launch Cleanup & ComfyUI Launcher
# =====================================================================
def cleanup_temp_files(comfy_root: Path) -> None:
    print("Cleaning up temp and cache files...")

    tmp_dir = comfy_root / "tmp"
    if tmp_dir.is_dir():
        for pattern in ("tmp*", "pip*"):
            for item in tmp_dir.glob(pattern):
                try:
                    if item.is_dir():
                        shutil.rmtree(item)
                    else:
                        item.unlink()
                except OSError:
                    print(f"[WARN] Failed to delete: {item}")

        gradio_dir = tmp_dir / "gradio"
        if gradio_dir.is_dir():
            for item in gradio_dir.iterdir():
                try:
                    if item.is_dir():
                        shutil.rmtree(item)
                    else:
                        item.unlink()
                except OSError:
                    print(f"[WARN] Failed to delete: {item}")

    pip_cache = comfy_root / "pip" / "cache"
    if pip_cache.is_dir():
        try:
            shutil.rmtree(pip_cache)
        except OSError:
            print(f"[WARN] Failed to delete: {pip_cache}")

    custom_nodes = comfy_root / "ComfyUI" / "custom_nodes"
    if custom_nodes.is_dir():
        for node_dir in custom_nodes.iterdir():
            pip_dir = node_dir / "pip"
            # A leftover pip cache has no Python files; a folder named "pip" that does is part of
            # the node itself and must stay.
            if pip_dir.is_dir() and not any(pip_dir.rglob("*.py")):
                try:
                    shutil.rmtree(pip_dir)
                except OSError:
                    print(f"[WARN] Failed to delete: {pip_dir}")


def apply_comfy_console_colors() -> None:
    if os.name != "nt":
        return
    try:
        import ctypes
        from ctypes import wintypes

        kernel32 = ctypes.windll.kernel32
        STD_OUTPUT_HANDLE = -11
        ENABLE_VIRTUAL_TERMINAL_PROCESSING = 0x0004

        h_out = kernel32.GetStdHandle(STD_OUTPUT_HANDLE)
        mode = wintypes.DWORD()
        if h_out and kernel32.GetConsoleMode(h_out, ctypes.byref(mode)):
            kernel32.SetConsoleMode(h_out, mode.value | ENABLE_VIRTUAL_TERMINAL_PROCESSING)

        if os.environ.get("WT_SESSION"):
            # Windows Terminal: set viewport bg=#211927 (Comfy Ink), fg=#F0EFED (Warm White),
            # plus Comfy palette slots for black/white/gray/yellow
            osc = (
                "\x1b]11;rgb:21/19/27\x07"
                "\x1b]10;rgb:f0/ef/ed\x07"
                "\x1b]4;0;rgb:21/19/27\x07"
                "\x1b]4;7;rgb:c2/bf/b9\x07"
                "\x1b]4;8;rgb:7e/7c/78\x07"
                "\x1b]4;11;rgb:f2/ff/59\x07"
                "\x1b]4;15;rgb:f0/ef/ed\x07"
                "\x1b[0m"
            )
            sys.stdout.write(osc)
            sys.stdout.flush()
        else:
            # Classic Console Host (conhost.exe): customize the 16-color palette (BGR format)
            class COORD(ctypes.Structure):
                _fields_ = [("X", ctypes.c_short), ("Y", ctypes.c_short)]

            class SMALL_RECT(ctypes.Structure):
                _fields_ = [
                    ("Left", ctypes.c_short),
                    ("Top", ctypes.c_short),
                    ("Right", ctypes.c_short),
                    ("Bottom", ctypes.c_short),
                ]

            class CONSOLE_SCREEN_BUFFER_INFOEX(ctypes.Structure):
                _fields_ = [
                    ("cbSize", wintypes.ULONG),
                    ("dwSize", COORD),
                    ("dwCursorPosition", COORD),
                    ("wAttributes", wintypes.WORD),
                    ("srWindow", SMALL_RECT),
                    ("dwMaximumWindowSize", COORD),
                    ("wPopupAttributes", wintypes.WORD),
                    ("bFullscreenSupported", wintypes.BOOL),
                    ("ColorTable", wintypes.COLORREF * 16),
                ]

            csbi = CONSOLE_SCREEN_BUFFER_INFOEX()
            csbi.cbSize = ctypes.sizeof(CONSOLE_SCREEN_BUFFER_INFOEX)
            if h_out and kernel32.GetConsoleScreenBufferInfoEx(h_out, ctypes.byref(csbi)):
                csbi.srWindow.Right += 1
                csbi.srWindow.Bottom += 1
                csbi.ColorTable[0] = 0x00271921   # Comfy Ink #211927
                csbi.ColorTable[7] = 0x00EDEFF0   # Warm White #F0EFED
                csbi.ColorTable[8] = 0x00787C7E   # Warm Gray #7E7C78
                csbi.ColorTable[14] = 0x0059FFF2  # Comfy Yellow #F2FF59
                csbi.ColorTable[15] = 0x00EDEFF0  # Warm White #F0EFED
                csbi.wAttributes = 0x07
                kernel32.SetConsoleScreenBufferInfoEx(h_out, ctypes.byref(csbi))
    except Exception:
        pass


def set_console_branding(title: str, ico_path: Path) -> None:
    if os.name != "nt":
        return
    try:
        import ctypes
        from ctypes import wintypes

        kernel32 = ctypes.windll.kernel32
        user32 = ctypes.windll.user32
        shell32 = ctypes.windll.shell32

        try:
            shell32.SetCurrentProcessExplicitAppUserModelID("ComfyUI.Console")
        except Exception:
            pass

        kernel32.GetConsoleWindow.restype = wintypes.HWND
        kernel32.SetConsoleTitleW.argtypes = [wintypes.LPCWSTR]
        user32.GetSystemMetrics.argtypes = [ctypes.c_int]
        user32.GetSystemMetrics.restype = ctypes.c_int
        user32.LoadImageW.argtypes = [wintypes.HINSTANCE, wintypes.LPCWSTR, wintypes.UINT, ctypes.c_int, ctypes.c_int, wintypes.UINT]
        user32.LoadImageW.restype = wintypes.HANDLE
        user32.SendMessageW.argtypes = [wintypes.HWND, wintypes.UINT, wintypes.WPARAM, wintypes.HANDLE]
        user32.SendMessageW.restype = ctypes.c_ssize_t

        kernel32.SetConsoleTitleW(title)
        hwnd = kernel32.GetConsoleWindow()
        if hwnd:
            try:
                dwmapi = ctypes.windll.dwmapi
                dark = ctypes.c_int(1)
                if dwmapi.DwmSetWindowAttribute(hwnd, 20, ctypes.byref(dark), ctypes.sizeof(dark)) != 0:
                    dwmapi.DwmSetWindowAttribute(hwnd, 19, ctypes.byref(dark), ctypes.sizeof(dark))
            except Exception:
                pass

            if ico_path.is_file():
                sm_w = user32.GetSystemMetrics(49)
                sm_h = user32.GetSystemMetrics(50)
                lg_w = user32.GetSystemMetrics(11)
                lg_h = user32.GetSystemMetrics(12)
                h_small = user32.LoadImageW(None, str(ico_path), 1, sm_w, sm_h, 0x0010)
                h_big = user32.LoadImageW(None, str(ico_path), 1, lg_w, lg_h, 0x0010)
                if h_small:
                    user32.SendMessageW(hwnd, 0x0080, 0, h_small)
                if h_big:
                    user32.SendMessageW(hwnd, 0x0080, 1, h_big)
    except Exception:
        pass


def launch_comfy(comfy_root: Path, config_path: Path, cache_path: Path) -> int:
    os.environ["PYTHONNOUSERSITE"] = "1"
    ico_path = Path(__file__).resolve().parent / "assets" / "icon_yellow.ico"
    set_console_branding("ComfyUI", ico_path)

    config = {
        "clean_before_launch": True,
        "skip_custom_nodes": False,
        "enabled_flags": {
            "--windows-standalone-build": "",
            "--fast": "",
            "--enable-manager": "",
        },
    }
    if config_path.is_file():
        try:
            loaded = json.loads(config_path.read_text(encoding="utf-8-sig"))
            config.update(loaded)
        except Exception as e:
            print(f"[WARN] Failed to read {config_path.name}: {e}")

    if config.get("clean_before_launch", True):
        cleanup_temp_files(comfy_root)

    flag_meta = {}
    if cache_path.is_file():
        try:
            for item in json.loads(cache_path.read_text(encoding="utf-8-sig")):
                flag_meta[item["flag"]] = item
        except Exception as e:
            print(f"[WARN] Failed to read {cache_path.name}: {e}")

    cmd = [sys.executable, "-s", str(comfy_root / "ComfyUI" / "main.py")]
    enabled_flags = config.get("enabled_flags", {})

    for flag, raw_val in enabled_flags.items():
        val = str(raw_val or "").strip()
        meta = flag_meta.get(flag, {})
        takes_val = meta.get("takes_value", bool(val))
        val_optional = meta.get("value_optional", True)
        multi_val = meta.get("multi_value", False)

        if not takes_val:
            cmd.append(flag)
        elif val:
            cmd.append(flag)
            if multi_val:
                parts = shlex.split(val, posix=False)
                for p in parts:
                    if len(p) >= 2 and ((p[0] == p[-1] == '"') or (p[0] == p[-1] == "'")):
                        p = p[1:-1]
                    cmd.append(p)
            else:
                cmd.append(val)
        elif val_optional:
            cmd.append(flag)
        else:
            print(f"[WARN] Skipping {flag} because it requires a value and none was set.")

    print()
    print("\x1b[38;2;242;255;89mLaunching ComfyUI:\x1b[0m")
    print("\x1b[38;2;194;191;185m ", " ".join(cmd), "\x1b[0m")
    print()

    proc = subprocess.run(cmd, cwd=str(comfy_root))
    return proc.returncode


# =====================================================================
# CLI Entry Point
# =====================================================================
def get_cuda_tag(config_path: Optional[Path] = None) -> str:
    # 1. Check user config override first
    if config_path and config_path.is_file():
        try:
            cfg = json.loads(config_path.read_text(encoding="utf-8-sig"))
            custom = (cfg.get("cuda_version") or "").strip().lower()
            if custom and custom != "auto":
                if not custom.startswith("cu") and custom != "cpu":
                    custom = f"cu{custom.replace('.', '')}"
                return custom
        except Exception:
            pass

    # 2. Auto-detect from the installed torch build. This looks at the CUDA version torch was built
    #    for, not at torch.cuda.is_available(): a GPU or driver hiccup must not make the updater
    #    think a working CUDA install is missing.
    try:
        import torch  # type: ignore

        if torch.version.cuda:
            ver_clean = torch.version.cuda.replace(".", "")
            return f"cu{ver_clean}"
    except Exception:
        pass

    # 3. Default fallback if torch is missing/uninstalled
    return "cu130"


def torch_matches_tag(tag: str) -> bool:
    """True if the installed PyTorch is the build `tag` asks for ("cpu" or e.g. "cu130")."""
    try:
        import torch  # type: ignore
    except Exception:
        return False
    built_for = getattr(torch.version, "cuda", None)
    if tag == "cpu":
        return not built_for
    return bool(built_for) and f"cu{built_for.replace('.', '')}" == tag


def main() -> int:
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")

    if len(sys.argv) < 2:
        print("Usage: launcher_helper.py <snapshot|report|check-install|check-torch|extract-flags|launch|get-cuda-tag> ...")
        return 1

    mode = sys.argv[1].lower()

    if mode == "get-cuda-tag":
        cfg = Path(sys.argv[2]) if len(sys.argv) >= 3 else None
        print(get_cuda_tag(cfg))
        return 0

    if mode == "check-torch":
        # exit code 0: the installed PyTorch is the requested build; 1: reinstall needed
        return 0 if torch_matches_tag(sys.argv[2].strip().lower() if len(sys.argv) >= 3 else "") else 1

    if mode == "check-install":
        if len(sys.argv) < 3:
            return 0
        return 10 if is_a1111_install_script(Path(sys.argv[2])) else 0

    if mode == "snapshot" and len(sys.argv) >= 4:
        state = collect_state(Path(sys.argv[3]))
        Path(sys.argv[2]).write_text(json.dumps(state, indent=2), encoding="utf-8")
        return 0

    if mode == "report" and len(sys.argv) >= 4:
        snapshot_path = Path(sys.argv[2])
        if not snapshot_path.is_file():
            print("Update snapshot not found; skipping version diff.")
            return 0
        before = json.loads(snapshot_path.read_text(encoding="utf-8"))
        after = collect_state(Path(sys.argv[3]))
        print_report(before, after, Path(sys.argv[3]))
        return 0

    if mode == "extract-flags" and len(sys.argv) >= 4:
        extract_flags(Path(sys.argv[2]), Path(sys.argv[3]))
        return 0

    if mode == "launch" and len(sys.argv) >= 5:
        return launch_comfy(Path(sys.argv[2]), Path(sys.argv[3]), Path(sys.argv[4]))

    if mode == "update-and-launch" and len(sys.argv) >= 6:
        comfy_root = Path(sys.argv[2]).resolve()
        config_path = Path(sys.argv[3]).resolve()
        cache_path = Path(sys.argv[4]).resolve()
        update_bat = Path(sys.argv[5]).resolve()
        extra_args = sys.argv[6:]

        ico_path = Path(__file__).resolve().parent / "assets" / "icon_yellow.ico"
        set_console_branding("ComfyUI - Updating...", ico_path)
        if not update_bat.is_file():
            print(f"[ERROR] Updater script not found: {update_bat}")
        else:
            subprocess.run(["cmd.exe", "/c", str(update_bat), *extra_args], cwd=str(update_bat.parent))
        return launch_comfy(comfy_root, config_path, cache_path)

    print(f"Invalid arguments for mode: {mode}")
    return 1


if __name__ == "__main__":
    raise SystemExit(main())