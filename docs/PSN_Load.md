# PSN_Load

Folder-driven image loader for Fusion 20. Wire **PSN_Folder.Output** into its **Folder** input, pick an
image once, and the node loads that file for every frame.

## Controls

- **Folder** — the node's text input connector (`LINK_Main = 1`). Connect **`PSN_Folder.Output`**
  to it; there is no folder picker on PSN_Load. Its value is shown on the Folder line.
- **File** — read-only line with the picked name. With **As sequence** on, frame digits are omitted
  (`b2b_NY_Cstm1_0088.png` shows as `b2b_NY_Cstm1.png`); the real file is still loaded by frame.
- **Browse** — the file field plus its **Browse** button. Text is the full path; Browse opens Fusion's
  image browser in the folder that came from PSN_Folder.
- **Refresh folder** — tick once after connecting; it reads the link, fills File and points Browse at
  that folder without needing a render.
- **As sequence** — on by default. Numbered files are read as a sequence: the project frame (+ time
  offset) chooses the frame. Off: the exact file, frame 0, on every project frame.
- **Time offset** — frames added to the source frame; negative values shift left.
- **Freeze time** — always read **Selected frame**, whatever the project frame is.
- **Selected frame** — disabled until **Freeze time** is checked.

## Behaviour

1. Empty File, or a File outside the linked folder, is replaced with the first image in Folder; the
   File field gets that path, so **Browse opens in the PSN_Folder folder**.
2. File exists → its image is output; sequence files are read at the computed frame.
3. File missing, folder empty, or load error → transparent RGBA `0 0 0 0` at the comp's frame size
   (`Comp.FrameFormat`).
4. A relative File value is resolved against Folder; an absolute path is used as-is.
5. When the linked folder changes, File is re-pointed into the new folder instead of keeping a path
   from the previous one.

## Why a File field, not a dropdown

Fusion fixes a fuse's `ComboControl` entries at `Create`: the list cannot be cleared or refreshed, and
a ComboControl added at runtime never appears in the Inspector. A native Win32 popup was also tested —
`TrackPopupMenu` returns immediately because fuse callbacks are not on Fusion's UI thread. The File
control's **Browse** is the native list, so it is used instead.

## Install

Copy **`PSN_Load.fuse` and `PSN_Load.png`** to `%APPDATA%\Blackmagic Design\Fusion\Fuses\` and restart
Fusion. It sits in **PSN > Load**. Registry ID: `Fuse.PSN_Load`.

## Validation (Fusion Studio 20.0.0.50)

- Folder `_loadtest` with `plate.0001.png`, `plate.0002.png`, `single.png`:
  - first image auto-filled as `…\_loadtest\plate.0001.png`, output 256×64.
  - `File = single.png` (relative) → `…\single.png`, 256×64.
  - `File = nope.png` → 1920×1080 transparent.
  - As sequence + Time offset `1` → `plate.0002.png`; Freeze frame `1` → `plate.0002.png` on every frame.
  - As sequence off + Time offset `1` → still `plate.0001.png`.
- Sequence display: File line shows `b2b_NY_Cstm1.png` for `b2b_NY_Cstm1_0088.png`; Time offset `1`
  loads `b2b_NY_Cstm1_0089.png`; As sequence off shows the full `…0088.png` again.
- PSN_Load shows one text input connector; linking `PSN_Folder.Output` to it delivered the folder
  path, auto-filled `plate.0001.png`, and loaded a 256×64 image.
- Inspector shows Folder, File, `Chosen: plate.0001.png`, As sequence, Time offset, Freeze time, Selected frame.
