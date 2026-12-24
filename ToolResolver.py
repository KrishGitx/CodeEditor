"""
ToolResolver.py - Generic OS, PATH, Python, and .NET executable resolution helpers.
Extracted from ExtensionManager.py to keep extension lifecycle separate from OS tool probing.
"""

import os
import sys
import json
import shutil
import subprocess
import datetime
import glob
import re
import time
import threading
from typing import Dict, List, Optional, Any

_TOOL_CACHE_TTL = 120.0
_tool_cache_lock = threading.Lock()
_locate_cache: Dict[tuple, tuple] = {}
_python_tool_cache: Dict[tuple, tuple] = {}
_dotnet_tool_cache: Dict[tuple, tuple] = {}


def invalidate_tool_caches():
    """Clears short-lived executable/package resolution caches (e.g. after install/PATH refresh)."""
    with _tool_cache_lock:
        _locate_cache.clear()
        _python_tool_cache.clear()
        _dotnet_tool_cache.clear()


def _cache_lookup(cache_dict: Dict[tuple, tuple], key: tuple, check_path: bool = False):
    now = time.monotonic()
    with _tool_cache_lock:
        entry = cache_dict.get(key)
        if entry is None:
            return False, None
        ts, val = entry
        if now - ts > _TOOL_CACHE_TTL:
            cache_dict.pop(key, None)
            return False, None
    if check_path and isinstance(val, str) and val and not os.path.isfile(val):
        with _tool_cache_lock:
            cache_dict.pop(key, None)
        return False, None
    return True, (dict(val) if isinstance(val, dict) else val)


def _cache_store(cache_dict: Dict[tuple, tuple], key: tuple, val):
    stored = dict(val) if isinstance(val, dict) else val
    with _tool_cache_lock:
        if len(cache_dict) > 256:
            cache_dict.clear()
        cache_dict[key] = (time.monotonic(), stored)

def get_current_os() -> str:

    s = sys.platform.lower()

    if s.startswith("win"):

        return "windows"

    elif s.startswith("darwin"):

        return "macos"

    return "linux"





def _sanitize_secrets(text: str) -> str:

    """Redacts tokens, API keys, credentials, and passwords from logs."""

    if not text:

        return ""

    sanitized = re.sub(r'(Bearer\s+)[a-zA-Z0-9_\-\.]{10,}', r'\1[REDACTED]', text, flags=re.IGNORECASE)

    sanitized = re.sub(r'(sk-[a-zA-Z0-9_\-\.]{15,})', r'[REDACTED_API_KEY]', sanitized)

    sanitized = re.sub(r'((?:api[_-]?key|password|secret|token)\s*[:=]\s*["\']?)([^"\'\s,;]{4,})(["\']?)', r'\1[REDACTED]\3', sanitized, flags=re.IGNORECASE)

    return sanitized





def _log_si(stage: str, message: str, run_id: str = "", details: Optional[Dict[str, Any]] = None) -> None:

    """Emits structured, timestamped Smart Install console logs with stage labels."""

    ts = datetime.datetime.now().strftime("%Y-%m-%d %H:%M:%S.%f")[:-3]

    run_str = f"[{run_id}] " if run_id else ""

    clean_msg = _sanitize_secrets(message)

    print(f"[SmartInstall] [{ts}] {run_str}[{stage}] {clean_msg}")

    if details:

        for k, v in details.items():

            val_str = _sanitize_secrets(str(v))

            if len(val_str) > 400:

                val_str = val_str[:400] + "... (truncated)"

            print(f"[SmartInstall] [{ts}] {run_str}  -> {k}: {val_str}")





def resolve_python_tool(package_name: str, executable_name: Optional[str] = None, python_executable: Optional[str] = None) -> Dict[str, Any]:
    key = (str(package_name or ""), str(executable_name or ""), str(python_executable or ""))
    hit, val = _cache_lookup(_python_tool_cache, key)
    if hit:
        return val
    res = _resolve_python_tool_uncached(package_name, executable_name, python_executable)
    _cache_store(_python_tool_cache, key, res)
    return dict(res)


def _resolve_python_tool_uncached(package_name: str, executable_name: Optional[str] = None, python_executable: Optional[str] = None) -> Dict[str, Any]:

    """

    Identifies the active Python interpreter and its environment,

    checks whether package_name is installed in THAT environment,

    and resolves the console-script executable from that environment.

    Caches nothing that can become stale after installation.

    """

    py_exec = python_executable or sys.executable

    if not py_exec or not os.path.exists(py_exec):

        py_exec = sys.executable



    exec_name = executable_name or package_name

    is_win = sys.platform.startswith("win")

    bin_name = f"{exec_name}.exe" if is_win else exec_name



    py_dir = os.path.dirname(os.path.abspath(py_exec))

    env_root = os.path.dirname(py_dir) if os.path.basename(py_dir).lower() in ("scripts", "bin") else py_dir



    candidate_dirs = [

        # 1. Scripts/bin in same dir as python

        py_dir,

        os.path.join(py_dir, "Scripts"),

        os.path.join(py_dir, "bin"),

        # 2. Virtualenv / prefix root

        os.path.join(env_root, "Scripts"),

        os.path.join(env_root, "bin"),

        os.path.join(sys.prefix, "Scripts"),

        os.path.join(sys.prefix, "bin"),

        os.path.join(sys.base_prefix, "Scripts"),

        os.path.join(sys.base_prefix, "bin"),

    ]



    if is_win:

        local_app_data = os.environ.get("LOCALAPPDATA", "")

        if local_app_data:

            candidate_dirs.append(os.path.join(local_app_data, "Programs", "Python", "*", "Scripts"))

            candidate_dirs.append(os.path.join(local_app_data, "Python", "*", "Scripts"))

            candidate_dirs.append(os.path.join(local_app_data, "Programs", "Python", "*"))

        app_data = os.environ.get("APPDATA", "")

        if app_data:

            candidate_dirs.append(os.path.join(app_data, "Python", "*", "Scripts"))



    resolved_path = ""

    for c_dir in candidate_dirs:

        if "*" in c_dir:

            for g_dir in glob.glob(c_dir):

                p = os.path.join(g_dir, bin_name)

                if os.path.isfile(p):

                    resolved_path = os.path.abspath(p)

                    break

        else:

            p = os.path.join(c_dir, bin_name)

            if os.path.isfile(p):

                resolved_path = os.path.abspath(p)

                break

        if resolved_path:

            break



    # If not found directly in candidate dirs, check system PATH

    if not resolved_path:

        w = shutil.which(exec_name)

        if w and os.path.isfile(w):

            resolved_path = os.path.abspath(w)



    # Check whether package is installed in active Python environment

    package_installed = False

    clean_pkg_id = package_name.lower().replace("-", "_")

    try:

        import importlib.util

        if importlib.util.find_spec(clean_pkg_id) is not None:

            package_installed = True

        else:

            check_proc = subprocess.run(

                [py_exec, "-m", "pip", "show", package_name],

                capture_output=True,

                text=True,

                timeout=5

            )

            if check_proc.returncode == 0:

                package_installed = True

    except Exception:

        pass



    return {

        "package": package_name,

        "python": py_exec,

        "package_installed": package_installed,

        "executable": resolved_path,

        "console_script_exists": bool(resolved_path and os.path.isfile(resolved_path))

    }





def resolve_dotnet_global_tool(package_name: str, executable_name: Optional[str] = None, dotnet_executable: Optional[str] = None) -> Dict[str, Any]:
    key = (str(package_name or ""), str(executable_name or ""), str(dotnet_executable or ""))
    hit, val = _cache_lookup(_dotnet_tool_cache, key)
    if hit:
        return val
    res = _resolve_dotnet_global_tool_uncached(package_name, executable_name, dotnet_executable)
    _cache_store(_dotnet_tool_cache, key, res)
    return dict(res)


def _resolve_dotnet_global_tool_uncached(package_name: str, executable_name: Optional[str] = None, dotnet_executable: Optional[str] = None) -> Dict[str, Any]:

    """

    Generic environment-aware resolver for .NET global tools.

    1. Checks if dotnet CLI exists.

    2. Identifies .NET global tool directory (%USERPROFILE%\\.dotnet\\tools on Windows, ~/.dotnet/tools on Unix).

    3. Resolves the executable path (e.g. csharpier.exe, dotnet-csharpier.exe, dotnet-ef.exe).

    4. Queries `dotnet tool list --global` to check if package is installed.

    5. Returns structured information including resolved absolute executable path.

    """

    dotnet_bin = dotnet_executable or locate_executable("dotnet") or shutil.which("dotnet")

    is_win = sys.platform.startswith("win")



    # Determine .NET global tools directory

    user_home = os.environ.get("USERPROFILE", os.path.expanduser("~"))

    dotnet_tools_dir = os.environ.get("DOTNET_TOOLS_PATH") or os.path.join(user_home, ".dotnet", "tools")



    # Ensure dotnet tools dir is added to current process PATH

    if os.path.isdir(dotnet_tools_dir) and dotnet_tools_dir.lower() not in os.environ.get("PATH", "").lower():

        os.environ["PATH"] = dotnet_tools_dir + os.pathsep + os.environ.get("PATH", "")



    clean_pkg = (package_name or "").strip()

    exec_candidates = []

    if executable_name:

        exec_candidates.append(executable_name)

    if clean_pkg:

        exec_candidates.append(clean_pkg)

        if not clean_pkg.startswith("dotnet-"):

            exec_candidates.append(f"dotnet-{clean_pkg}")

        else:

            exec_candidates.append(clean_pkg[7:])



    resolved_path = ""

    for candidate in exec_candidates:

        bin_name = f"{candidate}.exe" if is_win else candidate

        p = os.path.join(dotnet_tools_dir, bin_name)

        if os.path.isfile(p):

            resolved_path = os.path.abspath(p)

            break

        w = shutil.which(candidate)

        if w and os.path.isfile(w):

            resolved_path = os.path.abspath(w)

            break



    # Query dotnet global tool list

    global_tool_installed = False

    if dotnet_bin:

        try:

            proc = subprocess.run(

                [dotnet_bin, "tool", "list", "--global"],

                capture_output=True,

                text=True,

                timeout=8

            )

            if proc.returncode == 0:

                output_lower = proc.stdout.lower()

                clean_pkg_lower = clean_pkg.lower()

                for line in output_lower.splitlines():

                    parts = line.split()

                    if parts and parts[0] == clean_pkg_lower:

                        global_tool_installed = True

                        break

        except Exception:

            pass



    if resolved_path and os.path.isfile(resolved_path):

        global_tool_installed = True



    return {

        "package": clean_pkg,

        "dotnet": dotnet_bin or "",

        "global_tool_installed": global_tool_installed,

        "package_installed": global_tool_installed,

        "executable": resolved_path,

        "executable_exists": bool(resolved_path and os.path.isfile(resolved_path)),

        "tools_directory": dotnet_tools_dir

    }





def refresh_system_path():
    """Refreshes os.environ['PATH'] from the Windows Registry (system + user) so newly installed packages are immediately available without restarting."""
    if sys.platform != "win32":
        return
    try:
        import winreg
        paths_to_add = []
        try:
            with winreg.OpenKey(winreg.HKEY_LOCAL_MACHINE, r"SYSTEM\CurrentControlSet\Control\Session Manager\Environment") as k:
                sys_p, _ = winreg.QueryValueEx(k, "Path")
                if sys_p:
                    paths_to_add.extend(sys_p.split(";"))
        except Exception:
            pass

        try:
            with winreg.OpenKey(winreg.HKEY_CURRENT_USER, r"Environment") as k:
                user_p, _ = winreg.QueryValueEx(k, "Path")
                if user_p:
                    paths_to_add.extend(user_p.split(";"))
        except Exception:
            pass

        current_paths = os.environ.get("PATH", "").split(os.pathsep)
        all_paths = paths_to_add + current_paths
        seen = set()
        clean_paths = []
        for p in all_paths:
            p_strip = p.strip().strip('"')
            if p_strip and p_strip.lower() not in seen:
                seen.add(p_strip.lower())
                clean_paths.append(p_strip)
        os.environ["PATH"] = os.pathsep.join(clean_paths)
        invalidate_tool_caches()
    except Exception:
        pass


def locate_executable(cmd: str, custom_path: Optional[str] = None) -> Optional[str]:
    key = (str(cmd or ""), str(custom_path or ""))
    hit, val = _cache_lookup(_locate_cache, key, check_path=True)
    if hit:
        return val
    res = _locate_executable_uncached(cmd, custom_path)
    _cache_store(_locate_cache, key, res)
    return res


def _locate_executable_uncached(cmd: str, custom_path: Optional[str] = None) -> Optional[str]:

    """

    Comprehensive multi-location locator for executables across:

      1. User-configured custom path

      2. System PATH

      3. Active Python environment's Scripts / bin directory (where pip packages like clang-format, autopep8 install)

      4. AppData / Homebrew / npm / cargo / go / .dotnet tool directories

      5. Standard Visual Studio / LLVM / MinGW / MSYS2 locations on Windows

    """

    if not cmd:

        return None



    is_win = sys.platform.startswith("win")

    bin_name = f"{cmd}.exe" if is_win else cmd



    # 1. User configured custom path

    if custom_path and os.path.isfile(custom_path):

        if not is_win or custom_path.lower().endswith((".exe", ".cmd", ".bat", ".com")):

            return os.path.abspath(custom_path)



    # 2. Standard system PATH

    found = shutil.which(cmd)

    if found and os.path.isfile(found):

        return os.path.abspath(found)



    # 3. Environment-specific tool directories

    candidates = []

    py_dir = os.path.dirname(sys.executable)

    user_home = os.environ.get("USERPROFILE", os.path.expanduser("~"))



    candidates.append(os.path.join(py_dir, "Scripts", bin_name))

    candidates.append(os.path.join(py_dir, "bin", bin_name))

    candidates.append(os.path.join(sys.prefix, "Scripts", bin_name))

    candidates.append(os.path.join(sys.prefix, "bin", bin_name))

    candidates.append(os.path.join(user_home, ".dotnet", "tools", bin_name))

    candidates.append(os.path.join(os.path.expanduser("~"), ".dotnet", "tools", bin_name))

    candidates.append(os.path.join(os.path.expanduser("~"), ".pod", "bin", bin_name))
    candidates.append(os.path.join(os.path.expanduser("~"), ".dgx", "bin", bin_name))

    candidates.append(os.path.join(os.path.expanduser("~"), ".local", "bin", bin_name))

    candidates.append(os.path.join(os.path.expanduser("~"), ".cargo", "bin", bin_name))

    candidates.append(os.path.join(os.path.expanduser("~"), "go", "bin", bin_name))



    if is_win:

        local_app_data = os.environ.get("LOCALAPPDATA", "")

        app_data = os.environ.get("APPDATA", "")

        if local_app_data:

            for p in glob.glob(os.path.join(local_app_data, "Python", "*", "Scripts", bin_name)):

                candidates.append(p)

            for p in glob.glob(os.path.join(local_app_data, "Programs", "Python", "*", "Scripts", bin_name)):

                candidates.append(p)

        if app_data:

            for p in glob.glob(os.path.join(app_data, "Python", "*", "Scripts", bin_name)):

                candidates.append(p)

            candidates.append(os.path.join(app_data, "npm", f"{cmd}.cmd"))

            candidates.append(os.path.join(app_data, "npm", bin_name))



    # 4. Common locations on Windows

    if is_win:

        cmd_l = cmd.lower()

        sys_drive = os.environ.get("SystemDrive", "C:")

        prog_files = os.environ.get("ProgramFiles", os.path.join(sys_drive, r"\Program Files"))

        prog_files_x86 = os.environ.get("ProgramFiles(x86)", os.path.join(sys_drive, r"\Program Files (x86)"))

        local_app = os.environ.get("LOCALAPPDATA", "")

        if cmd_l.startswith("clang-format"):

            vs_globs = [

                os.path.join(prog_files, r"Microsoft Visual Studio\*\*\VC\Tools\Llvm\bin\clang-format.exe"),

                os.path.join(prog_files_x86, r"Microsoft Visual Studio\*\*\VC\Tools\Llvm\bin\clang-format.exe"),

                os.path.join(prog_files, r"Microsoft Visual Studio\*\*\VC\Tools\Llvm\x64\bin\clang-format.exe"),

                os.path.join(prog_files, r"LLVM\bin\clang-format.exe"),

                os.path.join(prog_files_x86, r"LLVM\bin\clang-format.exe"),

                os.path.join(sys_drive, r"\msys64\mingw64\bin\clang-format.exe"),

                os.path.join(sys_drive, r"\msys64\ucrt64\bin\clang-format.exe"),

                os.path.join(sys_drive, r"\msys64\clang64\bin\clang-format.exe"),

                os.path.join(sys_drive, r"\MinGW\bin\clang-format.exe")

            ]

            for pattern in vs_globs:

                for match in glob.glob(pattern):

                    if os.path.isfile(match):

                        return os.path.abspath(match)

        elif cmd_l in ("g++", "gcc", "clang", "clang++"):

            cpp_globs = [

                os.path.join(os.path.join(sys_drive, r"\msys64\mingw64\bin"), bin_name),

                os.path.join(os.path.join(sys_drive, r"\msys64\ucrt64\bin"), bin_name),

                os.path.join(os.path.join(sys_drive, r"\msys64\clang64\bin"), bin_name),

                os.path.join(os.path.join(sys_drive, r"\MinGW\bin"), bin_name),

                os.path.join(os.path.join(sys_drive, r"\TDM-GCC-64\bin"), bin_name),

                os.path.join(os.path.join(prog_files, r"LLVM\bin"), bin_name)

            ]

            for pattern in cpp_globs:

                for match in glob.glob(pattern):

                    if os.path.isfile(match):

                        return os.path.abspath(match)

        elif cmd_l in ("java", "javac", "javaw"):

            java_home = os.environ.get("JAVA_HOME", "")

            if java_home:

                jp = os.path.join(java_home, "bin", bin_name)

                if os.path.isfile(jp):

                    return os.path.abspath(jp)

            java_globs = [

                os.path.join(os.path.join(prog_files, "Java"), "*", "bin", bin_name),

                os.path.join(os.path.join(prog_files_x86, "Java"), "*", "bin", bin_name),

                os.path.join(os.path.join(prog_files, "Eclipse Adoptium"), "*", "bin", bin_name),

                os.path.join(os.path.join(prog_files, "Microsoft"), "jdk-*", "bin", bin_name),

                os.path.join(os.path.join(prog_files, "Amazon Corretto"), "*", "bin", bin_name),

                os.path.join(os.path.join(prog_files, "BellSoft"), "*", "bin", bin_name),

                os.path.join(os.path.join(prog_files, "Zulu"), "*", "bin", bin_name)

            ]

            for pattern in java_globs:

                for match in glob.glob(pattern):

                    if os.path.isfile(match):

                        return os.path.abspath(match)

        elif cmd_l in ("node", "npm", "npx"):

            node_paths = [

                os.path.join(os.path.join(prog_files, "nodejs"), bin_name),

                os.path.join(os.path.join(prog_files_x86, "nodejs"), bin_name)

            ]

            for np in node_paths:

                if os.path.isfile(np):

                    return os.path.abspath(np)

        elif cmd_l in ("go", "gofmt"):

            goroot = os.environ.get("GOROOT", "")

            if goroot:

                gp = os.path.join(goroot, "bin", bin_name)

                if os.path.isfile(gp):

                    return os.path.abspath(gp)

            go_paths = [os.path.join(os.path.join(prog_files, r"Go\bin"), bin_name)]

            for gp in go_paths:

                if os.path.isfile(gp):

                    return os.path.abspath(gp)

        elif cmd_l in ("dotnet", "csharpier"):

            dotnet_paths = [

                os.path.join(os.path.join(prog_files, "dotnet"), bin_name),

                os.path.join(os.path.join(prog_files_x86, "dotnet"), bin_name)

            ]

            for dp in dotnet_paths:

                if os.path.isfile(dp):

                    return os.path.abspath(dp)

        elif cmd_l in ("sqlcmd", "sqlcmd.exe"):

            sqlcmd_globs = [

                r"C:\Program Files\Microsoft SQL Server\Client SDK\ODBC\*\Tools\Binn\sqlcmd.exe",

                r"C:\Program Files (x86)\Microsoft SQL Server\Client SDK\ODBC\*\Tools\Binn\sqlcmd.exe",

                r"C:\Program Files\Microsoft SQL Server\*\Tools\Binn\sqlcmd.exe",

                r"C:\Program Files (x86)\Microsoft SQL Server\*\Tools\Binn\sqlcmd.exe",

                r"C:\Program Files\SqlCmd\sqlcmd.exe",

                r"C:\Program Files (x86)\SqlCmd\sqlcmd.exe",

                os.path.join(os.environ.get("LOCALAPPDATA", ""), "Programs", "sqlcmd", "sqlcmd.exe"),

            ]

            for pattern in sqlcmd_globs:

                for match in glob.glob(pattern):

                    if os.path.isfile(match):

                        return os.path.abspath(match)

        elif cmd_l in ("psql", "psql.exe"):

            psql_globs = [

                r"C:\Program Files\PostgreSQL\*\bin\psql.exe",

                r"C:\Program Files (x86)\PostgreSQL\*\bin\psql.exe",

            ]

            for pattern in psql_globs:

                for match in glob.glob(pattern):

                    if os.path.isfile(match):

                        return os.path.abspath(match)

        elif cmd_l in ("sqlite3", "sqlite3.exe"):

            sqlite_paths = [

                r"C:\sqlite\sqlite3.exe",

                r"C:\Program Files\SQLite\sqlite3.exe",

                r"C:\Program Files (x86)\SQLite\sqlite3.exe",

            ]

            for sp in sqlite_paths:

                if os.path.isfile(sp):

                    return os.path.abspath(sp)

        elif cmd_l in ("mysql", "mysql.exe"):

            mysql_globs = [

                r"C:\Program Files\MySQL\MySQL Server *\bin\mysql.exe",

                r"C:\Program Files\MySQL\MySQL Workbench *\mysql.exe",

            ]

            for pattern in mysql_globs:

                for match in glob.glob(pattern):

                    if os.path.isfile(match):

                        return os.path.abspath(match)



        # Check Windows Registry Machine/User PATH for newly installed tools not yet in current process PATH

        try:

            import winreg

            for root_key, subkey in [

                (winreg.HKEY_LOCAL_MACHINE, r"SYSTEM\CurrentControlSet\Control\Session Manager\Environment"),

                (winreg.HKEY_CURRENT_USER, r"Environment")

            ]:

                try:

                    with winreg.OpenKey(root_key, subkey) as key:

                        val, _ = winreg.QueryValueEx(key, "Path")

                        for dir_path in val.split(";"):

                            dir_path = dir_path.strip()

                            if dir_path and os.path.isdir(dir_path):

                                target = os.path.join(dir_path, bin_name)

                                if os.path.isfile(target):

                                    return os.path.abspath(target)

                except Exception:

                    pass

        except Exception:

            pass



    # 5. Common locations for Unix / macOS

    if not is_win:

        unix_paths = [

            f"/opt/homebrew/bin/{cmd}",

            f"/usr/local/bin/{cmd}",

            f"/usr/bin/{cmd}",

            f"/bin/{cmd}",

            os.path.expanduser(f"~/.local/bin/{cmd}"),

            os.path.expanduser(f"~/.cargo/bin/{cmd}"),

            os.path.expanduser(f"~/go/bin/{cmd}")

        ]

        for p in unix_paths:

            if os.path.isfile(p):

                return os.path.abspath(p)



    for c in candidates:

        if os.path.isfile(c):

            return os.path.abspath(c)



    return None


