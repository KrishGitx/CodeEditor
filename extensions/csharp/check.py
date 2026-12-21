import sys
import os
import shutil
import subprocess


def find_msbuild_manifest(file_path: str):
    cur = os.path.dirname(os.path.abspath(file_path))
    for _ in range(7):
        cands = [os.path.join(cur, f) for f in os.listdir(cur) if f.lower().endswith((".csproj", ".sln"))]
        if cands:
            return cands[0]
        parent = os.path.dirname(cur)
        if parent == cur:
            break
        cur = parent
    return ""


def main():
    if len(sys.argv) < 2 or not shutil.which("dotnet"):
        return
    manifest = find_msbuild_manifest(sys.argv[1])
    if not manifest:
        return

    env = os.environ.copy()
    env["MSBUILDDISABLENODEREUSE"] = "1"
    startupinfo = None
    if hasattr(subprocess, "STARTUPINFO"):
        startupinfo = subprocess.STARTUPINFO()
        startupinfo.dwFlags |= subprocess.STARTF_USESHOWWINDOW

    proc = subprocess.run(
        ["dotnet", "build", manifest, "--no-restore", "--nologo", "-v:q", "-p:GenerateFullPaths=true"],
        cwd=os.path.dirname(manifest), env=env, capture_output=True, text=True, timeout=25.0, startupinfo=startupinfo
    )
    if proc.stdout:
        sys.stdout.write(proc.stdout)
    if proc.stderr:
        sys.stderr.write(proc.stderr)


if __name__ == "__main__":
    main()
