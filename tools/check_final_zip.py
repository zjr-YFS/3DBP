import zipfile

z = zipfile.ZipFile(r"C:\Users\win\Downloads\3DBP-中世纪小屋-NeoBP-v22.zip")
names = z.namelist()
print("entries:", len(names), "testzip:", z.testzip())
sa = z.read("3DBP-NeoBP-v22/start_all.bat").decode("utf-8")
ps = z.read("3DBP-NeoBP-v22/tools/autoweb.ps1")
rd = z.read("3DBP-NeoBP-v22/使用说明.txt").decode("utf-8")
print("start_all has detached autoweb:", "/b powershell" in sa)
print("start_all steps:", sa.count("[1/4]"), sa.count("[4/4]"))
print("autoweb BOM:", ps[:3] == b"\xef\xbb\xbf", "bytes:", len(ps))
print("readme one-click section:", "一键用起来" in rd)
print("readme faq web-renderer:", "宿主 Web 推流没开" in rd)
