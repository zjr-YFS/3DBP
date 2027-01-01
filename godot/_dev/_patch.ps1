$p="grass_probe.gd"
$t=[System.IO.File]::ReadAllText($p,[System.Text.Encoding]::UTF8)
$t=$t.Replace("	get_root().add_child(root)`r`n","")
$t=$t.Replace("			var xf := m.global_transform","			var xf := _world_xf(m)")
$t=$t.Replace("func _vertex_y_range","func _world_xf(n: Node3D) -> Transform3D:`r`n`tvar t := n.transform`r`n`tvar p := n.get_parent()`r`n`twhile p is Node3D:`r`n`t`tt = (p as Node3D).transform * t`r`n`t`tp = p.get_parent()`r`n`treturn t`r`n`r`n`r`nfunc _vertex_y_range")
[System.IO.File]::WriteAllText($p,$t,(New-Object System.Text.UTF8Encoding($false)))
Select-String -Path $p -Pattern "add_child|_world_xf|global_transform" | ForEach-Object { "$($_.LineNumber): $($_.Line.Trim())" }
