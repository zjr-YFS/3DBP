"""重建 v20 绿色包：v19 全部条目 + 新 pck + 新 使用说明.txt / 一键安装并启动.bat"""
import zipfile, os, time
src = r"C:/Users/win/Downloads/3DBP电竞馆-3d引擎BP-v19.zip"
dst = r"C:/Users/win/Downloads/3DBP-中世纪小屋-3D引擎BP-v20.zip"
new_pck = r"C:/Users/win/WorkBuddy/2026-12-13-20-01-43/3dbp/stage_out/3dbp-stage.pck"
NEW_ROOT, OLD_ROOT = "3DBP-中世纪小屋-BP-v20/", "3DBP-Esports-BP-v19/"
# 说明与 bat 文本从上一版 v20 包里读取，保证一致
prev = zipfile.ZipFile(dst) if os.path.exists(dst) else None
readme = prev.read(NEW_ROOT + "使用说明.txt") if prev else None
bat = prev.read(NEW_ROOT + "一键安装并启动.bat") if prev else None
if prev: prev.close()
BIG = (".pck", ".exe", ".dll", ".jpg", ".jpeg", ".png", ".bin", ".hdr", ".exr", ".glb", ".gltf", ".bmp", ".ico", ".dat")
tmp = dst + ".tmp"
t0 = time.time()
zin = zipfile.ZipFile(src)
zout = zipfile.ZipFile(tmp, "w", zipfile.ZIP_DEFLATED, compresslevel=6, allowZip64=True)
n = 0
for info in zin.infolist():
    name = info.filename
    if info.is_dir(): continue
    rel = name[len(OLD_ROOT):] if name.startswith(OLD_ROOT) else name
    zi = zipfile.ZipInfo(NEW_ROOT + rel, date_time=info.date_time)
    zi.external_attr = info.external_attr
    if rel == "使用说明.txt" and readme:
        data, zi.compress_type = readme, zipfile.ZIP_DEFLATED
    elif rel == "一键安装并启动.bat" and bat:
        data, zi.compress_type = bat, zipfile.ZIP_DEFLATED
    elif rel == "AppData/neo-bpsys-wpf/PluginConfigs/top.plfjy.bpsys.Stage3D/stage/3dbp-stage.pck":
        data, zi.compress_type = open(new_pck, "rb").read(), zipfile.ZIP_STORED
    else:
        data = zin.read(info)
        zi.compress_type = zipfile.ZIP_STORED if rel.lower().endswith(BIG) else zipfile.ZIP_DEFLATED
    zout.writestr(zi, data); n += 1
zout.close(); zin.close()
os.replace(tmp, dst)
print("v20 rebuilt:", n, "entries", round(os.path.getsize(dst)/1048576, 1), "MB in", round(time.time()-t0, 1), "s")
