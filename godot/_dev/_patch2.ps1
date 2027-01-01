$p="grass_probe.gd"
$t=[System.IO.File]::ReadAllText($p,[System.Text.Encoding]::UTF8)
$t=$t.Replace('var f := FileAccess.open("res://capture/grass_probe.txt", FileAccess.WRITE)', 'var out_path := ProjectSettings.globalize_path("res://").path_join("../capture/grass_probe.txt")' + "`r`n" + 'var f := FileAccess.open(out_path, FileAccess.WRITE)')
$t=$t.Replace('print("wrote capture/grass_probe.txt  lines=", out.size())', 'print("wrote ", out_path, "  lines=", out.size())')
[System.IO.File]::WriteAllText($p,$t,(New-Object System.Text.UTF8Encoding($false)))
