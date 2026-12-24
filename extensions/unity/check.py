import sys
import os
import re
import glob
import hashlib
import shutil
import tempfile
import subprocess
import xml.etree.ElementTree as ET


def find_unity_root(file_path: str):
    cur = os.path.dirname(os.path.abspath(file_path))
    for _ in range(7):
        if os.path.isfile(os.path.join(cur, "ProjectSettings", "ProjectVersion.txt")) and os.path.isdir(os.path.join(cur, "Assets")):
            return cur
        parent = os.path.dirname(cur)
        if parent == cur:
            break
        cur = parent
    return ""


def build_unity_shadow_csproj(unity_root: str) -> str:
    pv_path = os.path.join(unity_root, "ProjectSettings", "ProjectVersion.txt")
    u_ver = ""
    try:
        m = re.search(r"m_EditorVersion:\s*([^\s\r\n]+)", open(pv_path, "r", encoding="utf-8", errors="ignore").read())
        if m:
            u_ver = m.group(1).strip()
    except Exception:
        pass

    pf = os.environ.get("ProgramFiles", r"C:\Program Files")
    pf86 = os.environ.get("ProgramFiles(x86)", r"C:\Program Files (x86)")
    managed_dirs = []
    if u_ver:
        for base in [
            os.path.join(pf, "Unity Hub", "Unity Editor", u_ver, "Editor", "Data", "Managed"),
            os.path.join(pf, "Unity", "Hub", "Editor", u_ver, "Editor", "Data", "Managed"),
            os.path.join(pf86, "Unity Hub", "Unity Editor", u_ver, "Editor", "Data", "Managed"),
        ]:
            if os.path.isdir(base):
                managed_dirs.append(base)
                ue = os.path.join(base, "UnityEngine")
                if os.path.isdir(ue):
                    managed_dirs.append(ue)
                break

    proj_hash = hashlib.md5(unity_root.lower().encode("utf-8")).hexdigest()[:10]
    shadow_dir = os.path.join(tempfile.gettempdir(), f"pod_unity_cs_{proj_hash}")
    os.makedirs(shadow_dir, exist_ok=True)
    csproj_path = os.path.join(shadow_dir, "UnityShadow.csproj")

    proj_el = ET.Element("Project", Sdk="Microsoft.NET.Sdk")
    pg = ET.SubElement(proj_el, "PropertyGroup")
    ET.SubElement(pg, "TargetFramework").text = "netstandard2.1"
    ET.SubElement(pg, "EnableDefaultCompileItems").text = "false"
    ET.SubElement(pg, "EnableDefaultItems").text = "false"
    ET.SubElement(pg, "ProduceReferenceAssembly").text = "false"
    ET.SubElement(pg, "GenerateAssemblyInfo").text = "false"
    ET.SubElement(pg, "AllowUnsafeBlocks").text = "true"
    ET.SubElement(pg, "NoWarn").text = "0169;0649;0414;CS8632"

    ig_cs = ET.SubElement(proj_el, "ItemGroup")
    assets_dir = os.path.join(unity_root, "Assets")
    buf_file = os.environ.get("POD_BUFFER_FILE") or os.environ.get("DGX_BUFFER_FILE", "")
    target_file = os.environ.get("POD_TARGET_FILE") or os.environ.get("DGX_TARGET_FILE", "")
    norm_target = os.path.normcase(os.path.abspath(target_file)) if target_file else ""
    for cs_file in glob.glob(os.path.join(assets_dir, "**", "*.cs"), recursive=True):
        if os.sep + "Editor" + os.sep in cs_file:
            continue
        if norm_target and os.path.normcase(os.path.abspath(cs_file)) == norm_target and buf_file and os.path.isfile(buf_file):
            continue
        ET.SubElement(ig_cs, "Compile", Include=cs_file)
    if buf_file and os.path.isfile(buf_file):
        ET.SubElement(ig_cs, "Compile", Include=buf_file)

    ig_ref = ET.SubElement(proj_el, "ItemGroup")
    seen_dlls = set()
    script_asm = os.path.join(unity_root, "Library", "ScriptAssemblies")
    search_dll_dirs = [script_asm] + managed_dirs
    has_modular_unity = any(
        os.path.isfile(os.path.join(d, "UnityEngine.CoreModule.dll"))
        for d in search_dll_dirs if os.path.isdir(d)
    )
    for d in search_dll_dirs:
        if not os.path.isdir(d):
            continue
        for fn in os.listdir(d):
            if not fn.lower().endswith(".dll"):
                continue
            fl = fn.lower()
            if has_modular_unity and fl == "unityengine.dll":
                continue
            if fl.startswith("assembly-csharp") or ".editor" in fl or ".tests" in fl or fl.startswith("nunit"):
                continue
            if fl in seen_dlls:
                continue
            seen_dlls.add(fl)
            ref = ET.SubElement(ig_ref, "Reference", Include=os.path.splitext(fn)[0])
            ET.SubElement(ref, "HintPath").text = os.path.join(d, fn)
            ET.SubElement(ref, "Private").text = "false"

    import io
    buf = io.BytesIO()
    ET.ElementTree(proj_el).write(buf, encoding="utf-8", xml_declaration=True)
    new_bytes = buf.getvalue()
    try:
        if os.path.isfile(csproj_path):
            with open(csproj_path, "rb") as existing_f:
                if existing_f.read() == new_bytes:
                    return csproj_path
    except Exception:
        pass
    with open(csproj_path, "wb") as out_f:
        out_f.write(new_bytes)
    return csproj_path


def _run_dotnet(cmd, cwd, env, timeout, startupinfo):
    proc = subprocess.Popen(
        cmd,
        cwd=cwd,
        env=env,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
        startupinfo=startupinfo,
    )
    try:
        out, err = proc.communicate(timeout=timeout)
        return out or "", err or ""
    except subprocess.TimeoutExpired:
        try:
            if sys.platform == "win32":
                creationflags = getattr(subprocess, "CREATE_NO_WINDOW", 0)
                subprocess.run(["taskkill", "/T", "/F", "/PID", str(proc.pid)], capture_output=True, timeout=3.0, creationflags=creationflags)
            else:
                proc.kill()
        except Exception:
            try:
                proc.kill()
            except Exception:
                pass
        try:
            proc.communicate(timeout=2.0)
        except Exception:
            pass
        return "", ""


def main():
    if len(sys.argv) < 2 or not shutil.which("dotnet"):
        return
    unity_root = find_unity_root(sys.argv[1])
    if not unity_root:
        return
    manifest = build_unity_shadow_csproj(unity_root)

    env = os.environ.copy()
    env["MSBUILDDISABLENODEREUSE"] = "1"
    startupinfo = None
    if hasattr(subprocess, "STARTUPINFO"):
        startupinfo = subprocess.STARTUPINFO()
        startupinfo.dwFlags |= subprocess.STARTF_USESHOWWINDOW

    assets_json = os.path.join(os.path.dirname(manifest), "obj", "project.assets.json")
    if not os.path.isfile(assets_json):
        _run_dotnet(
            ["dotnet", "restore", manifest, "--nologo", "-v:q"],
            os.path.dirname(manifest), env, 15.0, startupinfo
        )

    out, err = _run_dotnet(
        ["dotnet", "build", manifest, "--no-restore", "--nologo", "-v:q", "-p:GenerateFullPaths=true"],
        os.path.dirname(manifest), env, 25.0, startupinfo
    )
    if out:
        sys.stdout.write(out)
    if err:
        sys.stderr.write(err)


if __name__ == "__main__":
    main()
