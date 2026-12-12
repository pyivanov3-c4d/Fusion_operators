# PSN_Folder

Outputs a folder path as a single **Text** value. The path comes from a folder field with a
**Browse** button; when the field is empty the node returns the folder that contains the current
composition, so downstream tools can build project-relative paths without hard-coding them.

## Controls

- **Folder** — a file control set to folder browsing (`FC_PathBrowse = true`). The **Browse**
  button opens Fusion's folder picker; a path can also be typed or pasted.
- **Output** — one Text output on the node's right edge. It carries the resolved folder path.

## Resolution rules

1. Non-empty **Folder** → that folder, with trailing separators removed (a drive root such as
   `C:\` keeps its slash). Both `/` and `\` input are accepted.
2. Empty **Folder**, saved comp → the folder that holds the `.comp` file.
3. Empty **Folder**, unsaved comp → an empty string.

The project folder is read from `self.Comp.Filename` at process time, so after the next evaluation
it follows the comp when the comp is saved under another name or moved.

## Variations / versions

Fusion's own **Versions** bar (the layered-squares button in the Inspector header) gives the node
six parameter sets. Each set stores its own **Folder** value, so six different folders can be kept
on one node and switched with one click. All versions are saved inside the comp with the node.

## Using the output

- Reference it from any expression field: `=PSN_Folder1.Output` (or pick-whip the parameter to the
  node's output). The expression returns the text directly.
- Or connect the Text output to any Text input that accepts a link.

Example: a Loader whose file field starts from
`=PSN_Folder1.Output .. "\\plates\\shot010.####.exr"`.

## Install

Copy **`PSN_Folder.fuse` and `PSN_Folder.png`** to
`%APPDATA%\Blackmagic Design\Fusion\Fuses\` and restart Fusion. Press **Shift+Space** and search
**PSN_Folder** — it sits in **PSN > Load** in the Effects Library, and under
**Add Tool > PSN > Load**.
Registry ID: `Fuse.PSN_Folder`. No Python or MCP is needed to use the installed node.

## Icon

`PSN_Folder.png` is the folder glyph shown in the Effects Library and on the toolbar: 32×32,
transparent background, glyph about 20 px inside the canvas, drawn in Fusion's icon grey
(#828282). As with the other PSN tools, the fuse resolves the PNG at load time — next to the
`.fuse`, then in the Fuses folder, then in `Icons` — because `REGS_IconID` only accepts an absolute
path. Without the PNG the node falls back to Fusion's default icon.

## Notes and limitations

- The node has **no mask input** (`REG_OpNoMask = true`): a folder value has nothing to mask.
- The output is **Text**, not an image, so the node has no image output and cannot be viewed in a
  viewer. That is expected for a data tool.
- Fusion caches tool results per frame. If the node is evaluated while the comp is still unsaved
  and the comp is saved afterwards, the cached empty string can remain: change one frame or
  re-enter the **Folder** field once to make the node re-read the project path.
- Registry category is **`PSN\Load`** — the PSN group's Load subsection.

## Validation

Measured on Fusion Studio 20.0.0.50:

- Fresh unsaved comp: output `""`.
- Same comp saved as `…\renders\_pf\PSN_Folder_Final.comp`: after the input is touched, output
  `C:\__Work\_DeepSeek\Fusion\renders\_pf`.
- Explicit `C:\__Work\_DeepSeek\Fusion\fuse\` → output `C:\__Work\_DeepSeek\Fusion\fuse`;
  `D:\Shots\010` → `D:\Shots\010`.
- A second PSN_Folder with its Folder field expressed as `PSN_Folder1.Output` resolved the first
  node's value (`C:\AAA`), so the Text output links into expressions.
- No `EffectMask` / `MaskChannel` inputs remain after `REG_OpNoMask = true`.
- `fu.GetToolIcon("Fuse.PSN_Folder")` returns a 32×32 bitmap loaded from the shipped PNG.
- No console errors from the final fuse.
