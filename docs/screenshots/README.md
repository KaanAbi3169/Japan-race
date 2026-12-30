# Screenshots

Offline previews of the real game data, rendered with Blender. **They are not taken in Roblox.** Light, sky, materials and
lettering differ there. `index.json` holds the German captions; the dashboard shows them in its section "Screenshots".

New pictures: `luau -O2 --codegen tools/world/export_scene.luau > scene.txt`, then
`python tools/world/render_scene.py scene.txt <out dir> [views]` (needs `bpy`; views are described in the script).
Car pictures come from `assets/previews`. Replace these files with real captures after the first Studio or phone session.
