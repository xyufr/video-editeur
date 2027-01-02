# Video Éditeur · 视频工坊

[简体中文](README.zh-CN.md) | **English**

A native macOS video editor built with Swift and AppKit, featuring French, English, and Chinese subtitles, a dark three-pane workspace, AVPlayer preview, a bilingual timeline, and burned-in video export using H.264/AAC or 10-bit HEVC.

![Video Éditeur workspace](Assets/Photo/pic_1_en.png)

## Getting started

Open the packaged application at `dist/VideoEditeur.app`, or run:

```sh
open dist/VideoEditeur.app
```

### First launch of a downloaded copy

After downloading `VideoEditeur.app.zip` from a GitHub release and unzipping it, the first launch shows “Apple could not verify “VideoEditeur” is free of malware…”. The app is only ad-hoc signed and not notarized by Apple; nothing is wrong with it. Click **Done** (not **Move to Bin**), then:

1. Open **System Settings › Privacy & Security** and scroll down to **Security**.
2. Next to “"VideoEditeur" was blocked to protect your Mac.”, click **Open Anyway**.
3. Enter your password and click **Open** in the dialog that follows. From then on it opens normally.

![System Settings › Privacy & Security › Open Anyway](Assets/Photo/open-anyway.png)

Since macOS 15, right-click › Open no longer bypasses this check. It is needed once per Mac, and may be needed again after updating to a new version.

### Automatic updates

The app checks GitHub for a new release at most once a day, at launch or when you return to it. When there is one, choose **Update and Reopen**, **Later** or **Skip This Version**. Updating downloads the package, checks it, asks about unsaved changes, then replaces the app where it is and reopens it with the saved project you had open. If you are typing, playing or running a task, only the status bar mentions the new version.

- **App menu → Check for Updates…** checks at any time, including for a skipped version. **Check for Updates Automatically** turns the daily check off.
- The package must come from this repository's releases over HTTPS, match the SHA-256 published by GitHub, carry the announced version and have an intact code signature; otherwise nothing is replaced. The app is ad-hoc signed, so this relies on GitHub and does not prove who built it.
- Only the version request and the download are sent; no project, media or account data.
- The app must be in a folder you can write to. A downloaded copy opened straight from Downloads may have to be moved to Applications first. macOS may ask again for folder permissions after an update.
- Version 1.0 and earlier have no updater: install the first version that has it by hand.

To rebuild, use macOS 13+ and Swift 5.10+ with Command Line Tools installed:

```sh
./scripts/build-app.sh
```

This build is intended for local use. It uses ad-hoc signing, has no App Sandbox, and includes no notarization or App Store distribution setup. External tools are not bundled.

The icon source is `Assets/Brand/video-editeur-logo-v1.png`. The packaging script uses macOS `sips` and `iconutil` to generate all icon sizes and include them in the app. Do not edit the contents of `dist` manually.

## Basic workflow

Workspace action buttons show icons only. Hover over an icon to see its name or instructions. The top-left icons are New, Open Project and Import Video, in that order. The **+** in the empty preview also imports video.

1. Click **Import Video** in the toolbar or the empty preview, or drag an MP4/MOV into the preview. This starts a new project. To append video or music to the current project, use **Media → Add Media** or the corresponding command in the video editing menu (`⌘I`). Multiple files can be selected.
2. Click **Generate Subtitles** to choose the video language (**French / English**) and target (**Chinese / English / French**), defaulting to **French → Chinese** in a new project. Matching languages produce transcription only. Subtitle timeline rows appear for the chosen languages; existing subtitle projects show their rows automatically. Whisper transcribes locally, then the model selected in AI Account (**Codex** or **Claude**, signed in locally) translates using the `SubtitleSkill` in the Skill folder (bundled from `video-generate-multilingual-subtitles`). Whisper sometimes invents credit lines over silence or music (for example "Sous-titrage Société Radio-Canada" or "Sous-titres réalisés par la communauté d'Amara.org" at the end of a video); transcription segments that consist only of such known credit lines are removed before translation, while ordinary speech that mentions them is kept. A single bad translation does not stop generation: untranslated names are kept as returned, empty or missing items are skipped, and a batch whose reply is unusable after one retry is skipped; the status bar reports how many cues were skipped. Tool or account failures (for example, not signed in) still stop the job. Generation can be cancelled and retried; changing languages starts a separate job so cached translations cannot be mixed. The selected pair is saved with the project.
3. Switch between **Media** and **Subtitles** in the left panel. Media lists video and music; Subtitles lists language and text tracks with cue counts, rather than every subtitle line. Selecting a track selects its current or first cue. Select individual cues in the timeline or preview; the timeline row holding the selected cue, text, or video clip is highlighted, with a higher-contrast track name and an accent bar on the left. Clicking a track name selects that row's clip at the playhead, or its first clip. Selecting a subtitle or text clip reveals the controls for text, start/end times, font, size, color, outline, background, and position in the right panel. Press Return to commit numeric values.
4. Drag subtitle clips to move them in time, or drag their edges to change duration. Cues on the same language track cannot overlap. Double-click an empty spot of a subtitle or text-track row to add a cue at that time (up to two seconds, stopping at the next cue); it is selected so you can type it in the right panel. Locked or hidden rows do not accept new cues. In the preview, drag text to move it, corner handles to resize the font, and side handles to adjust text-box width and wrapping without changing font size. Properties update during dragging; one undo restores the entire drag. With a subtitle selected, the **arrow keys** move it by one pixel of the picture (**Shift**: ten pixels); holding a key is one undo step, and the status bar shows the position. Arrow keys keep their usual use while typing or in the subtitle list; locked rows do not move. Use the timeline slider to zoom. French, Chinese and English clips appear in purple, orange and blue respectively. The ruler extends across unused space without changing the project duration.
5. Select a subtitle track and click **Add** to insert a cue of up to two seconds at the playhead. Use the trash button to delete the selected cue. Undo and redo are available with `⌘Z` and `⇧⌘Z`.
6. Use the **eye** button on each subtitle language row of the timeline to show or hide that language: either one, both, or neither. The preview and export follow this choice, and hidden rows stay dimmed on the timeline; switching the left panel category does not change it. The timeline and properties follow the current subtitle during playback or seeking, but preview selection outlines are hidden while playing. Editing text or time values pauses playback. Style changes apply to every cue on the same language track and clear its individual style overrides; text and timing changes affect only the selected cue.
7. The app starts with a blank project. The **Save** button and menu item are disabled until you add content or open an existing project. Click **Open Project** in the toolbar (`⇧⌘O`) to choose a saved `.frzh` file. Closing the window or quitting prompts to Save, Don’t Save, or Cancel when there are unsaved changes. Cancelling the save dialog also cancels quitting. Autosave writes only a recovery copy and does not overwrite the explicitly saved project; use Open Project to open saved `.frzh` files or `~/Library/Application Support/VideoEditeur/Recovery.frzh` manually. Missing video or music files can be relocated.
8. **Export** creates an MP4 with visible subtitles, text, and styles burned in. When timeline split lines exist, **Export split videos by split lines** is checked by default so you can export multiple MP4s in one batch (using **Fast Lossless Split** with no re-encoding when the video has no edits that require re-encoding, or **Re-encode** to burn in subtitles and effects). Editing is disabled during export. The destination is replaced only after success; cancellation preserves an existing destination file.

Default French subtitles use Avenir Next Condensed at size 70, with white text and a black outline above the Chinese line. Chinese uses Arial at size 60, with black text on yellow. Both subtitle languages default to 98% text-box width. Existing projects retain their saved styles. Font sizes are relative to a 1080-pixel frame height. Positions are relative to the visible video area, with Y increasing from bottom to top. Preview and export share text layout and rendering code.

## Editing text and the workspace

- **Width %** accepts 10–100; leave it blank for automatic width. Dragging a side handle keeps the opposite edge fixed and stays within the video frame. Older projects without a width value retain automatic layout.
- Select left, center, or right text alignment in the style inspector. Center is the default. Alignment positions text within its box; increase the width to see a clearer difference for short lines. The background follows the text. Style changes apply to the current language or text track and support undo and persistence.
- The readability option adds a contrasting outline and subtle shadow: black around light text, white around dark text. It is enabled by default for light text without a solid background. Disable it to use the custom outline instead.
- **Style** (B / I) makes the track's text bold or italic. Fonts without a bold face are thickened when drawn; fonts without an italic face, and Chinese text whose font has no italic glyphs, are slanted. Select a subtitle or text clip and choose from 6 animated and 12 static styles under **Effect**. Each option shows a sample next to its name. Samples use the same typeface for comparison and reflect your **Effect color** selection. Set **Effect color** to customize it or choose **None** to turn it off. Effects apply to the whole language or text track, support undo and use the same drawing code for preview and export. Older projects retain their appearance.
  - Animated samples loop at the top of the menu. With macOS Reduce Motion enabled, the samples stay still. Playback and export keep the animations.
  - **Typewriter** reveals one character at a time, keeping centered and wrapped lines in place. The first character appears immediately. Each step takes up to 350 ms, and the full text is visible by 80% of the cue duration. Spaces and line breaks appear with the next character. Clear **Show caret** to hide the caret throughout typing. The color well next to it sets the caret color. The caret disappears when typing finishes.
  - **Light sweep** moves a diagonal highlight across the text. **Neon pulse** varies the glow. **Floating trail** moves the text up and down with colored echoes. **Bounce in** plays once at the start of each cue. **Color wipe** fills each line from left to right in reading order, timed to the cue duration without word-level audio alignment.
  - **Gradient** blends the text color into the effect color from top to bottom. **Chrome**, **Two-tone split** and **Rainbow** restart on each line. Two-tone split uses the text color on top and the effect color below. Rainbow uses the effect color at both ends.
  - **Neon glow**, **3D extrude**, **Double outline** and **Hard shadow** add color around or behind the letters.
  - **Color shift** offsets cyan and the effect color on opposite sides. **Comic sticker** adds a white rim and colored backing. **Echo trail** repeats fading copies down and to the left. **Highlighter** draws a band fitted to each line.
- **Add Text** inserts a two-second text clip at the playhead on the track of the selected text clip (a new text track using Arial by default when there is none yet). Existing tracks retain their font. Edit its content, timing, and style in the inspector. Clips on one track cannot overlap; separate tracks can display simultaneously. To put several texts on screen at once, keep clicking **Add Text**: when the chosen track already shows a text at the playhead, a new text track is created automatically with the same font, size and colour, placed at a height not used by texts visible at that moment, so each text can be dragged and styled on its own. Text tracks are saved and burned into exports, independently of language visibility and subtitle regeneration.
- **Delete Track** removes the track of the selected clip: a subtitle language row (after confirmation, like deleting the subtitle file from the list), a text track, an additional video track (unlock it first if locked), or a music clip. The main video track (Video 1) cannot be deleted. Undo restores the entire track.
- Subtitle language rows and text tracks have the same lock and eye buttons as video tracks, under the track name. A locked row cannot be moved, trimmed, retyped, restyled, added to, or deleted (a selected cue shows only its outline); video edits still remap its timing. The eye hides the row: a hidden subtitle language or text track is left out of the preview and export. Hidden rows stay dimmed on the timeline. Lock and visibility are saved with the project (older projects open unlocked and visible) and support undo.
- **Delete** or **Fn+Delete** removes the selected subtitle or text clip. Inside text or property fields, it deletes characters instead.
- **Full Screen Preview** is to the right of **Remove Text** below the player. It shows the video, cover and subtitles without editing handles. Move the pointer to reveal the playback controls. Press **Esc** or click the exit icon to return to the editor at the same playback position.
- **Space** toggles playback. Holding it down toggles only once. It remains a normal space in text fields and does not control playback from dialogs or other windows.
- **Appearance → Media panel / Inspector panel / Timeline panel** (`⌘1` / `⌘2` / `⌘3`) show or close each panel; side panels also have pin and ✕ buttons. Drag the horizontal divider to resize the preview and timeline; drag the vertical dividers to resize side panels. Double-click a divider to restore its default size. Panel sizes and visibility persist across launches.

Use **New** (`⌘N`, or File → New Project) for a blank project. This clears media, subtitles, text tracks, preview, playhead, and undo history. Unsaved work prompts you to save, discard, or cancel; cancelling a save does not clear the project. Source files and saved projects are not deleted. Finish or cancel generation/export before starting a new project.

Drag local videos or audio files from Finder onto the Media card area to append them to the current project. Multiple files are supported; the area highlights when the drop is accepted. Unsupported files are rejected. Dropping clears the filename filter so new cards are visible. Undo with ⌘Z. Drops are disabled during generation/export, and a locked video track rejects video additions. Dropping onto the central preview still starts a new project.

The Media panel uses a responsive thumbnail-card grid, with a **+** import button and filename search at the top. Cards show a preview (or a music-note icon), duration, an Added badge, and the filename below. Click to select the corresponding timeline clip; double-click to open editing settings. Hover to see the full name. Video previews load asynchronously from the retained source range. The Subtitles tab keeps its track list: one row per subtitle language and per text track. The trash button on a row deletes that subtitle file — after confirmation, all cues of that language (text tracks are untouched) and its timeline row are removed — or deletes that text track with its texts; undo with `⌘Z`. Language styles are kept, and generating that language again brings its row back. The sidebar scrollbar stays hidden by default, appears as an overlay while scrolling, and hides after scrolling stops, including when macOS is set to always show scrollbars. It does not reserve a permanent strip on the right.

Drag a video card from Media onto the video track to insert a copy. The insertion line snaps before or after a clip; dropping past the sequence end appends it. The copy retains the card’s source range and effects, with a new clip ID and no incoming dissolve. Existing video and subtitle timings ripple forward; existing subtitles are not copied to the new clip. Music keeps its absolute timing. Use ⌘Z to undo. Locked tracks and active generation/export reject the drop.

Drag video or music files directly from Finder onto the timeline to import them, just like dropping onto Media. Multiple files can be dropped together: videos append to the main video track, and music starts at the playhead with its full source duration. Valid drops highlight the timeline. During generation/export, drops are disabled; locking the main video track blocks video imports but still allows audio. Imported media appears in the library and supports undo.

Settings includes a local library folder picker. The **Local Library** tab sits to the right of Subtitles; the app opens on **Media** by default, while a configured library scans video files recursively in the background. Click **Local Library** to browse it. Search filters filenames; double-click imports a video, or drag its card to the timeline. Browsing does not add media to the project. Hidden files, packages and symbolic links are skipped. The + button in Local Library also selects/rescans a folder. Unreadable folders display a message; source files are never changed.

The Subtitle Properties panel and Text Content editor also hide their scrollbars by default, including when no subtitle is selected. Scrollbars appear while scrolling and hide after scrolling stops; long content remains scrollable and editable.

The timeline’s bottom scrollbar is hidden while the timeline has no video (including at launch). Once a video is on the timeline, it stays visible as a standard scrollbar that can be dragged directly. The timeline has no right scrollbar; scroll vertically with the mouse wheel or trackpad.

## Multiple video tracks

Video tracks render at the full canvas size, preserving aspect ratio with black bars where needed. Upper visible tracks cover lower tracks; all unmuted audio tracks are mixed.

- **Split screen**: click the split-screen button next to **+** at the top of the Media panel and choose 1–4 videos. Pick a layout — **one row** (side by side, left to right), **one column** (stacked, top to bottom) or **2 × 2** (four videos) — and a canvas. The default, **Auto (show each video whole)**, sizes every cell to its video's proportions (after removing recorded black bars) and the canvas to hold them exactly, so nothing is cropped and no bars are added: a column keeps equal widths with heights following each video, a row keeps equal heights, and 2 × 2 uses the average ratio. Fixed canvases are also available — source ratio, portrait 9:16, landscape 16:9, square 1:1 — where each video fills its cell and the overflow is cropped. Videos are placed in the order chosen. When a cell's video ends before the project does (and nothing follows it on that track), the cell keeps showing its last frame until the end instead of going black, in preview and export; its audio stops. **End together (trim to the shortest)** is checked by default when two or more videos are chosen. For an existing split screen, select one of its videos (or put the playhead on it) and click the end-together button (⇥) after the cut buttons on the timeline toolbar: the longer videos are trimmed so all end with the shortest, and trimming a main-track clip adds the same gap before the next main clip so nothing else moves. Each one gets its own new video track starting at the playhead; with no video yet, the first becomes the main video and all start at 0 s. Text tracks can label each cell. Black bars recorded into a source (letterbox or pillarbox) are detected when the split screen is added and cropped away (about 1% extra hides the soft seam), so each cell is filled with picture. The canvas keeps the largest source's long edge, so a 1080p source gives 1080 × 1920 in portrait. One undo step removes the whole split screen. While paused, a line with a grip appears between adjacent cells in the preview; drag it to change how the cells share the canvas (each keeps at least 5%, one undo step per drag; on 2 × 2 a line moves both rows or columns). The canvas size stays the same, so cells whose shape changes fill and crop again. To change a cell later, double-click the clip (or **Edit / Effects**): **Screen position** offers full canvas or any cell of a 2–4 row, 2–4 column or 2 × 2 layout, **Canvas (whole project)** changes the frame shape (choosing Auto there resizes the canvas so this clip's cell matches its picture), and **Crop % (T B L R)** adjusts the cut-away edges by hand, with **Auto** to detect bars again; all apply in one undo step. Positions affect only that clip. Cutting a split clip keeps its cell; dragging it from Media again places it full-canvas.
- Drag a Media card, a Local Library card or video files from Finder into the area below the timeline to create a new video track (multiple files are placed back to back on that track; dropped audio is still added as music), or onto an existing additional track to place another clip at the drop time. Each track supports multiple clips; overlapping clips on the same track are rejected.
- Drag a timeline video clip by its body onto **any other video track**, including Video 1, or into the bottom drop area to create a new track. This moves the original clip with its source range, effects, and ID. Other clips and music stay in place; cross-track moves leave subtitles at their existing times. Existing destination tracks apply their own hide/mute settings. A turquoise outline marks a valid placement; red means overlap or a locked destination. Release to commit once, ⌘Z to undo, or Esc to cancel. Drag clip edges to trim.
- Split at the playhead with ⌘B or the split button. Both pieces stay on the same track. Delete removes only the selected clip; deleting the last clip removes the empty row.
- Right-click an additional video track for **Move Track Up**, **Move Track Down**, or **Delete Track**. Moving a track changes the order in which videos cover one another; deleting it removes every clip in that track. Locked tracks cannot be changed. Undo restores the operation.
- Double-click a clip to edit its start time, source in/out, fades, brightness, contrast, and saturation. Each track has independent lock, hide, and mute buttons; they affect every clip on that track and are saved with the project.
- The bottom Video 1 track supports dragging a clip body to an exact start time, including leaving an initial gap (for example, 00:05). Other video clips and music keep their positions; associated subtitles follow the moved clip. Same-track overlaps are rejected. Remove an adjacent dissolve before moving a clip involved in that transition. Card drops still insert copies, and trimming retains ripple editing and subtitle remapping. Background music remains at its absolute time.

The project ends at the latest video endpoint. Gaps reveal lower tracks, or black if no track supplies an image. Preview and export use the same composition and project speed. Edits support undo/redo and saving; generation/export disables editing.

## Multiple videos, effects, and HDR

- Append media using **Add Media** (`⌘I`). Videos are arranged sequentially. The top **Import Video** action still starts a new project.
- Select a video in the media list or timeline. Use the video editing menu to move it earlier or later, or delete it. Delete also removes a selected video clip; `⌘Z` restores it.
- To split, place the playhead inside a clip and use the split command (`⌘B`). Splitting inside a dissolve is not allowed.
- Trim by dragging video clip edges, or double-click a clip to open the editing/effects dialog and enter source in/out times. Source files remain unchanged.
- The same dialog provides fade-in/out, a dissolve from the preceding clip, brightness, contrast, and saturation. Apply updates the preview. Dissolves shorten the total duration and crossfade audio; the first clip has no incoming dissolve.
- Subtitles and text tracks are repositioned when video clips are trimmed, split, reordered, or deleted. Text spanning clips is split into separate entries; subtitle ownership switches at the dissolve midpoint. Changes support undo. Subtitle generation uses audio from the edited video sequence, rather than only the first source file.
- The first clip determines canvas size and output frame rate. Other clips are fitted proportionally and centered, with black bars as needed. Projects retain all media paths, source ranges, and effect settings; older projects remain supported.
- Before export, the app shows source color information and available formats. An all-HLG or all-PQ timeline offers the corresponding **BT.2020 / HEVC Main10** output. SDR or mixed transfer-function projects offer **BT.709 / H.264**. Unsupported local encoding capabilities produce an error.
- HDR composition uses half-precision floating point, with subtitles composited as a separate transparent layer before 10-bit encoding. The source image is not first reduced to 8-bit. Export is lossy re-encoding, not bit-exact preservation. Dolby Vision support uses the compatible base layer without dynamic metadata; HDR10 mastering/peak metadata is not passed through. Appearance also depends on the source and HDR display.

Three timeline buttons next to the editing/effects control provide **Split**, **Remove Before Playhead**, and **Remove After Playhead**. They act on selected video or music; without a selection, the video under the playhead is used. The playhead must be inside the clip. Video trimming closes the timeline gap and adjusts subtitles; music trimming leaves video and subtitles in place. Source files are never deleted.

Video clips use a teal header with filename and duration, a filmstrip in the middle, and a source-audio waveform below. Dark seams separate clips; the selected clip has a white rounded outline and trim handles. Waveforms load asynchronously from the retained source range and show the first source audio track, independently of mute and effects. Missing or unavailable audio shows a baseline. These visual separators do not introduce playback gaps. Music clips show a waveform of their used range as well: it is read once per file in the background, so trimming or moving a music clip redraws immediately; bar height also follows the clip volume (a quiet clip keeps a visible minimum).

The video track displays filmstrip thumbnails sampled from each clip's retained source range. Trimming, splitting, or replacing a video reloads them asynchronously. Thumbnails show the original source, without subtitle or color effects.

The left side of the video track has three controls: **Lock**, **Hide**, and **Mute**. Lock blocks video clip edits (including split, trim, reorder, delete, and appending videos), while selection and playback remain available. Hide removes source video imagery from both preview and export, leaving a black canvas with any visible subtitles; audio is controlled separately. Mute synchronizes with **Mute Original Video** and leaves background music unchanged. All three states are saved with the project and support undo.

## Playback and export speed

Use the speed menu beside Play to choose 0.25×, 0.5×, 0.75×, 1×, 1.25×, 1.5×, or 2×. This is a whole-project setting: both preview and exported video use it. At 2×, output duration is halved; at 0.5× it doubles. Video, subtitles, text, transitions, original audio, and background music are retimed together, with audio pitch preservation. The editing timeline and its timestamps stay in original project time. Transcription also uses original timing. Speed is saved in the project and supports undo; old projects default to 1×. For a single clip, use **Speed…** below.

## Clip speed and speed ramps

Select a video clip (main track or an extra track) and choose **Video Editing → Speed…** (`⇧⌘R`).

- **Constant** plays the whole clip at one speed from 0.1× to 10×.
- **Speed ramp** applies a preset curve: *Montage*, *Hero*, *Bullet Time*, *Jump Cut*, *Flash In* or *Flash Out*. **Curve strength** (0.2–5×) multiplies every speed in the curve. If the clip already has a ramp, **Current curve** rescales that ramp.
- **Reset to 1×** removes any speed change.

The dialog shows the clip's new timeline length as you type.

**How the timeline changes.** The clip's length on the timeline follows its speed. On the main track, later clips and their subtitles move with it. On an extra track, a clip that grows into the next clip on the same track is refused.

**Ramps and editing.** Ramp keyframes are stored in source time, so a ramp stays on the same picture after a split, a trim or a timeline drag. Dragging a clip edge trims in timeline time at the clip's current speed. Region text removal and filmstrip thumbnails follow the speed.

**Sound and timing.** Sound keeps its pitch. Transcription, preview and export all use the sped-up or slowed-down timing.

**Rendering.** A ramp is rendered as constant-speed pieces of 40–200 ms of source time, so very slow ramps on low-frame-rate footage repeat frames.

**On the timeline.** A sped-up or slowed-down clip shows ⏩ 2× or ⏩ Speed ramp in its title.

**Projects.** Speed is saved per clip as optional `speed` or `speedRamp` fields. Older projects play at 1×. The whole-project playback speed (see above) still applies on top.

**MCP and AI.** MCP clients and **AI…** can use the `set_speed` and `set_speed_ramp` tools.

## Background music and muting video audio

Use **Media → Add Media** to select MP3 files or other audio formats supported by the system. Music appears in the media list and on separate green timeline rows, starting at the playhead with a default volume of 30%.

The full audio duration is retained on import. Scroll horizontally to see longer music; it does not extend the exported video. Drag clips to move them, drag edges to trim, or double-click to edit timing and volume. The shared editing/effects button also opens music settings when music is selected.

Select music and place the playhead inside its clip to use **Split (`⌘B`) / Remove Before / Remove After**. Splitting retains source positions and volume without moving video or subtitles. Delete removes the selected music; `⌘Z` restores it. Clicking the timeline ruler seeks while keeping the music selected.

Use the speaker button on the left of each video track to mute its original audio; the main track and each additional video track are independent, and background music remains audible. Preview and export share the same mix. Music beyond the video end is not exported; shorter music does not loop automatically. Multiple music clips can overlap. Paths, source ranges, start positions, volume, and mute state are saved with the project. Missing music can be relocated when reopening.

Subtitle transcription always uses the original video audio, excluding background music and ignoring the mute switch.

### Lyrics from an audio file (LRC)

When a project has audio but no video (for example, a new project with an MP3 added through **Add Media**), the audio becomes the timeline: its length follows the end of the last audio clip, the first audio imports at 100% volume, and Play, Space, and seeking play it. **Generate Subtitles** asks only for the audio language (**French / English / Chinese**) and transcribes the audio as placed on the timeline with local Whisper; no translation is performed. Optionally choose a lyrics **TXT** file in the same dialog (one lyric per line; blank lines and leading LRC `[..]` tags are ignored). The text's lines then replace the transcribed text: each line is placed where its words were heard, matching words while ignoring case and accents (Chinese per character), so recognition errors are tolerated. Lines whose words were not recognized share the time between their placed neighbours by length, unless that leaves less than 0.7 s per line: such lines are not sung there (for example web page text copied with the lyrics, such as "You might also like" or artist names) and are left out of the timeline and the LRC; the status bar reports how many lines were placed. Without a TXT, the transcription itself is used. The result appears as an ordinary subtitle row, so words can be checked while listening and corrected, retimed, added, or deleted with the usual tools and undo. The lyrics are saved in the `.frzh` project.

**Export** then writes an `.lrc` file, named after the audio plus the lyrics language (for example `Song.fr.lrc`), in the last export folder or else next to the audio; if several subtitle languages contain cues, the save dialog asks which one, and switching it updates the suggested name unless you typed your own. Times are relative to the start of the first audio clip. Each cue becomes one `[mm:ss.xx]` line, with an empty timestamp where a pause follows. Trimming the audio shortens the timeline and trims or removes cues past its end. Adding a video turns the project back into a video project whose length follows the video. The source audio is never modified.

## Region text removal

1. Pause and enable the region text-removal tool at the bottom right of the preview. Drag a box around the text or watermark. The region is added to the video shown under the middle of the box at the playhead — in a split screen, the video in that cell (the topmost visible one when tracks overlap).
2. Press **Delete** to set coordinates, the time range within the clip, and the **Method**:
   - **Smart repair (default)** — every frame, the background is estimated from the picture around the box; only pixels that differ clearly from it (the text strokes, slightly widened to cover outlines and shadows) are replaced, filled from nearby non-text pixels inside the box. The rest of the box keeps the original picture, so it suits textured or moving backgrounds and watermarks.
   - **Patch** — fills the whole box from the surrounding pixels; for large, dense text.
   - **Solid · bottom-edge colour** / **Solid · manual colour** — covers the box with one colour, suited to plain news banners. The manual colour defaults to the pixel where the drag started.
3. Apply. Preview and export use the same region. Undo with `⌘Z`; press Esc or click the tool again to exit selection mode. The video editing menu manages saved regions.

Smart repair and patch are interpolation from the surrounding picture, not AI inpainting or motion tracking: large text over detailed scenery can leave a soft area, and moving text is not followed. The default time range covers the whole clip; adjust it to the text's actual appearance. Regions stay fixed in the frame and are drawn before app-added subtitles. Source files remain unchanged. Settings are saved using source-video times and follow trimming/splitting. Older projects keep their solid-colour regions. Filmstrip thumbnails still show the original source.

## Subtitles already in the picture (text recognition)

For videos with burned-in subtitles, **Generate Subtitles › Subtitle source › Subtitles already in the picture (text recognition)** reads them instead of transcribing the speech:

1. Choose the video language (French or English) and the target language. A frame of the video is shown; drag on it to frame where the subtitles are (the default is the bottom 20%; **Reset** restores it). The choice and the area are remembered.
2. The main track is read three times a second through the same composition as the preview (trims, speed and gaps are followed; added tracks, text removal, looks and subtitles are left out). Text recognition is Apple Vision on this Mac; the picture is not uploaded. White or light text and yellow text without an outline are both read; logos and clocks at the edges of a wide area are ignored.
3. Readings are merged into timed cues and, when the target differs, translated by the selected model (Codex or Claude) with a note that the source is OCR and may contain recognition errors. The translation is placed just above the original subtitles and the original row is hidden (its eye icon shows it again); an existing target style is kept. With the same source and target language, only the recognised subtitles are added.

Only the picture inside the area is read: frame it around the subtitles only, and frame again if nothing is found. Recognition errors can remain in unusual fonts, low resolution or busy backgrounds. AI can start the same task ("read the French subtitles in the video and translate them into Chinese"), and MCP offers it as `recognize_screen_subtitles` (`source_language`, `target_language`, optional `region` normalised with y downwards).

## Subtitle files with the video

The export dialog has **Also export subtitle files (SRT)** under the output format (remembered between exports; greyed out when the project has no subtitles). After the video is written successfully, one SRT per subtitle language row is saved beside it as `<video name>.<language>.srt` (for example `Paris-subtitles.fr.srt`, `Paris-subtitles.zh.srt`), with times in export time (playback speed applied) and clipped to the video. Text tracks are on-screen titles and are not included. Files with the same names are replaced, like the video itself. **Subtitles Only** in the same dialog skips the video and writes the SRT files straight into the export folder as `<source video name>.<language>.srt` (numbered `-2`, `-3`… instead of replacing existing files), then shows them in Finder.

## Split export (export multiple videos with split lines)

Add split lines along the timeline to slice one project into multiple videos and export them in one batch:

- **Add split lines**: move the playhead and click the **Add Split Line** icon on the timeline toolbar, press `⇧⌘B` (**Video Editing → Add Split Line at Playhead**), double-click the timeline ruler, or right-click the ruler. To paste or edit multiple timestamps at once (one per line, such as `00:04:40`, `00:09:06`, `00:13:32`, supporting `HH:MM:SS`, `MM:SS`, decimals, plain seconds, and optional trailing labels), click the **Enter Split Times** icon on the timeline toolbar or choose **Video Editing → Enter Split Times…** (press `Return` for new lines and `⌘↩` to apply; supports live preview/validation and merging with existing lines). The same dialog also offers **Add Split Lines…** to place lines evenly into *N* parts, at a fixed duration (seconds), or at main-track clip boundaries.
- **Adjust and navigate**: drag an orange split marker on the ruler to move it (the preview follows live; press `Esc` to cancel a drag). Click a split line to select it, use `←` / `→` to nudge by 0.1 s (`Shift`: 1 s), press `Delete` to remove it, or jump between lines with `⌘[` / `⌘]`. Right-click a split line to jump, delete, or clear all split lines. Every add, drag, nudge, delete, batch split, and clear operation supports Undo (`⌘Z`) and Redo (`⇧⌘Z`).
- **Batch export**: click the **Split Export** icon on the timeline toolbar, choose **File → Split Export…** (`⇧⌘E`), or click **Export** (when split lines exist, **Export split videos by split lines** is checked by default; uncheck it to export one full video). In the Split Export dialog, choose the **Export mode**:
  - **Fast Lossless Split (no re-encoding, same size)** — selected by default when the video has no edits that require re-encoding (no visible subtitles/text, music, extra tracks, effects, LUT, text removal, crop, split screen, speed change, mute/hide, or cover art; contiguous clips from splitting one file are supported). Copies the original audio/video streams directly via `AVAssetExportPresetPassthrough` for near-instant export, zero quality loss, and total file size close to the source (cuts align near keyframes).
  - **Re-encode (frame-accurate, burns in subtitles & effects)** — re-encodes in the chosen format (SDR / HDR) so subtitles, text tracks, music, additional tracks, effects, LUTs, erase regions, clip speeds/ramps, and playback speed are preserved in each segment.
  You can also set the filename prefix (outputs `<prefix>-01.mp4`, `<prefix>-02.mp4`, …), output folder, which segments to include, and whether to save time-aligned SRT subtitle files per segment. Existing filenames prompt to auto-rename or overwrite; source files are never overwritten, and split lines are saved with `.frzh` projects (older projects open without split lines).

In Generate Subtitles, **SRT files only (do not add to video)** is unchecked by default. Leave it off for editable subtitles that are burned in when you export video. Enable it to write separate source and target SRT files without changing project subtitles or exporting a video. Files go directly into the last chosen video export directory, falling back to the source video directory; video export also defaults to this directory. File names use the source video stem and language codes, with numeric suffixes to preserve existing files. Identical languages produce two identical files labelled source/target. SRT timing follows the project export speed. Cancellation or failure retains internal task caches for retry, without inserting partial cues into the project.

## Export file size

The export bitrate follows the source videos: 1.5× the highest bitrate shown at once (side-by-side split cells add up), never above a cap for busy footage (6 bits per pixel per second, 12 for HDR) and never below a floor that keeps burned-in subtitles sharp (0.6 bits per pixel per second, at least 0.8 Mbps; doubled for HDR). A still-image music video therefore stays close to its original size; with **Use Cover Image for Whole Video** a still-picture rate is used (0.25 bits per pixel per second, at least 0.3 Mbps) with keyframes every 30 seconds, since only subtitles change. Keyframes are placed at most every 5 seconds (VideoToolbox otherwise adds one per second, which on grainy still pictures made up most of the file). Audio is AAC 192 kbps.

## MP4 cover

Click **Cover** at the bottom right of the preview:

- **Use Current Frame as Cover** — the frame at the playhead, exactly as exported (subtitles, text, effects, split screen and region removal included).
- **Choose Image as Cover…** — any local image (JPEG, PNG, HEIC…); the file is only read and is referenced by the project.
- **Use Cover Image for Whole Video** (image covers only; without one it first asks for an image) — every frame of the preview and export shows the cover image instead of the video picture, fitted with black bars; sound, music and subtitles are unchanged and timeline tiles show the image. Useful for still-image music videos. Click it again to restore the video picture; choosing another image keeps the switch.
- **Swap Cover Photo (Whole Picture, Sound Unchanged)…** — saves `<name>-cover.mp4` next to the project's video (numbered if the name is taken) and shows it in Finder: the whole picture becomes the cover photo (fitted with black bars, still-picture bitrate, keyframes every 30 s), the sound is copied byte for byte, and the photo is embedded as the thumbnail. No subtitles or edits are applied and the original is not changed. It needs an image cover (it asks for one if none is set); a project without video asks for the MP4, a read-only folder asks where to save. Embedded text-subtitle tracks cannot be carried by the MP4 writer and are left out. For subtitles burned in as well, use **Use Cover Image for Whole Video** and export.
- **Preview Cover** shows the result; **Clear Cover** returns to no cover (players then show the first frame).

In the preview, the cover is shown like a player poster: right after you choose it, and whenever playback is paused at the very start. Press play, or move the playhead, to see the video again; a frame cover redraws after edits.

The cover is saved in the project (undo with `⌘Z`) and written into the exported MP4 as iTunes cover art (`covr`, JPEG, longest edge at most 1280 px), which Finder, QuickTime, Photos, VLC and ffmpeg-based players read as the video's poster. A frame cover keeps its timeline time; if the project becomes shorter it uses the last frame. Older projects export without cover art as before. Upload sites that ask for their own cover may ignore embedded cover art.

## Auto Cut to Beat

**Video Editing → Auto Cut to Beat…** (`⇧⌘J`, also in the **AI** menu) cuts the main video track to the beat of the selected music clip (or the first one). The app decodes the music's used range, finds the tempo and beats locally (onset envelope, tempo from autocorrelation between 60 and 200 BPM, beat tracking by dynamic programming; nothing is uploaded), and shows the BPM and beat count. Choose:

- **Cut every** — every beat, or every 2 / 4 / 8 beats (default 2). These are the possible cut points.
- **Longest clip** — *No limit* shortens each clip to the last cut point it still reaches; *1 / 2 / 4 intervals* make a faster montage by keeping only the first few intervals of each clip.

Clips are placed back to back in their order from the first clip's start; each clip end moves back to a cut point, so clips only get shorter and source files are untouched. A clip too short to reach the next cut point keeps its length. Dissolves and gaps between clips are removed, fades are clamped to the new length, subtitles follow their clips as with any trim, and music keeps its absolute position. Extra video tracks are not changed. The whole cut is one undo step; a locked main track refuses it.

## LUT colour grading

**Video Editing → LUT Color Grade…** (`⇧⌘L`) applies a look to the selected clip (main track or extra track), or with **Apply to all video clips** to every clip on unlocked tracks. Pick a built-in look — *AI Video Polish* (gentle contrast and highlight roll-off for generated video), *Flat/Log Restore (Drone)* (generic contrast and saturation restore for flat profiles, not a camera-specific log conversion), *Teal & Orange*, *Warm Film*, *Cool Blue*, *Vivid*, *Faded Matte*, *Black & White* — or **Load .cube File…** for an Adobe/Resolve 3D LUT (any size; above 64³ it is resampled to 33³) or 1D LUT with a 0–1 domain. **Intensity** mixes the graded picture with the original (0–100%).

The LUT is applied after brightness/contrast/saturation and before region text removal, in the shared compositor, so preview, export and frame covers match. Looks are saved per clip as an optional `look` field (older projects have none; splits keep it). `.cube` files are referenced, not copied; if one goes missing the clip shows ungraded. LUTs are designed for SDR (Rec.709) pictures; on HDR timelines highlights above SDR white are clipped by the cube. Filmstrip thumbnails still show the source.

## Find a moment (AI Vision and search)

**AI → Find a Moment…** (`⌘F`) searches the timeline for:

- what is visible: people, places and things ("dog", "sunset at the beach", "海边日落", "voiture");
- on-screen text, for example a sign or a title ("BONJOUR");
- words in the subtitles ("what was said").

Type in Chinese, French or English. Results list each moment's timeline range, what matched (a label with its confidence, the text line, or the subtitle) and the clip. Click a result to select the clip and move the playhead there. Matches are also marked in yellow under the ruler and over the clips; closing the panel removes the marks.

**How it works.** Footage is analysed on this Mac with Apple Vision; nothing is uploaded and no account is used. About one frame per second is sampled (fewer for files over 10 minutes, at most about 600 frames per file). For each frame the app stores:

- scene and object labels (1,303 categories);
- recognised text (Chinese, French, English);
- the number of faces.

The first search starts the analysis in the background, and results fill in as it runs. **AI → Analyse Footage (AI Vision)** starts it without searching.

**Caching.** Each source file is analysed once as a whole and cached in `~/Library/Application Support/VideoEditeur/Vision/` until the file changes. Trims, splits, speed changes and copies reuse the same analysis, and results are mapped to the clip's current place on the timeline. **Re-analyse** in the panel ignores the cache.

**Matching.** Words are matched to Vision labels through a built-in Chinese/French/English vocabulary. Unknown words go through the system's word embeddings: for example "puppy" → dog and "小狗狗" → 狗. Text and subtitles match the whole query or all of its words, ignoring case and accents.

**Limits.** Labels are generic categories with a confidence. A missed or wrong label means a missed or wrong result. Faces are counted, not recognised, so the app cannot find a specific person. Moments are accurate to about half a second.

**Highlight reel.** **AI → Highlight Reel…** (also under **Video Editing**, `⇧⌘H`) builds a highlight reel from the main track, for example "keep the best 3 seconds where the Eiffel Tower is fully visible and sharp, in time with the music". The options are:

- **Look for** — what to find.
- **Seconds per piece** — 1–30.
- **Must be fully in frame and sharp** — on by default.
- **Sync to the music beat** — needs music.
- **Confirm with AI** — see below.

The analysis also records, for every sampled frame:

- **focus** — sharpness, from the variance of the Laplacian;
- **Apple's aesthetics score** — macOS 15 and later;
- **the main salient subject's box** — a subject touching the frame edge counts as cut off.

For each clip, the app scores every window of the chosen length. A window qualifies when the subject is recognised in at least 60% of its frames. Its score is the recognition confidence times picture quality: half focus, a quarter aesthetics, a quarter framing. With **fully in frame and sharp**, windows that are mostly cut off or blurred are skipped.

**Building the reel.** The best window of each clip is kept. Clips are placed back to back in their order, and clips without a match are removed. With beat sync, each piece ends on the beat nearest the chosen length (at 120 BPM, 3 s is exactly 6 beats), so every cut lands on a beat. A piece may grow slightly into the clip's unused source to reach the beat, and clip speed is kept. Extra video tracks and music do not move, subtitles follow their pictures, and the whole reel is one undo step.

**Landmark confirmation.** On-device vision only knows general categories, such as "tower", not "Eiffel Tower". With **Confirm with AI**, up to 3 candidate frames per clip (at most 24) are saved as JPEGs and sent to the AI account chosen in **AI → AI Account…**:

- Claude reads them with its read-only Read tool only;
- Codex receives them with `--image`.

The model answers, for each frame, whether it shows the target, fully and sharply. Each clip keeps its best confirmed window, and clips with none are removed. This uploads those frames and uses account quota; the frames are deleted afterwards (kept with the log if the model fails).

**AI and MCP.** **AI…** can plan `make_highlights` without confirmation. MCP clients can call `make_highlights` with `confirm_with_ai`.

**With AI and MCP.** **AI…** also receives a short "what is visible when" description of each clip, so requests like "delete the shots with cars" or "删掉有狗的镜头" can work. The analysis starts when the AI dialog opens, and the request waits up to a minute for it. MCP clients can call `search_footage`.

## MCP and AI

**MCP server.** Claude, ChatGPT/Codex or any other MCP client can edit the project that is open in the app. Turn on **AI → Allow MCP Connections**, then add the app as a stdio server — **AI → MCP Connection Setup…** shows and copies the configuration, for example:

```sh
claude mcp add video-editeur -- /Applications/VideoEditeur.app/Contents/MacOS/VideoEditeur --mcp
```

`VideoEditeur --mcp` speaks MCP (JSON-RPC over stdio) and forwards each tool call to the running app through a Unix socket in `~/Library/Application Support/VideoEditeur/mcp.sock` (mode 0600, only the same user is accepted). If the app is not running it is opened once. Tools: `get_project`, `list_subtitles`, `add_subtitle`, `edit_subtitle`, `delete_subtitles`, `split_clip`, `trim_clip`, `delete_clip`, `move_clip`, `set_clip_effects`, `set_speed`, `set_speed_ramp`, `list_looks`, `set_look`, `detect_beats`, `auto_cut_to_beat`, `search_footage`, `make_highlights`, `recognize_screen_subtitles`, `seek`, `playback`, `history` (undo/redo) and `save_project`. Times are integer milliseconds. Each editing call is one undo step in the app and goes through the same validation and lock rules as manual edits; refused edits return an error instead of opening an alert. Edits are refused while a task is running or a dialog is open. Export is not exposed.

**AI** (the **AI** button next to **Generate Subtitles**, or **AI → AI…**, `⌘K`) takes one sentence, such as *“cut to the beat every 2 beats and give every clip the Teal & Orange look at 70%”*; `@playhead` (`@播放头`) refers to the playhead. The model chosen in AI Account (Codex or Claude CLI, the same paths used for translation, run read-only with a JSON schema) receives the project summary, up to 400 subtitles and the request, and returns a list of the editing tools above. The app checks each operation, skips any that fail validation, and applies the rest as **one** undo step, then shows the model's summary with what was done and what was not. Subtitle text and file names are sent to the model as untrusted data; only whitelisted editing operations can be returned. Using AI consumes the selected account's quota.

Example requests (Chinese or English; several can be combined in one request, which is still one undo step):

| Area | Examples |
| --- | --- |
| Clips | "Delete the second clip" · "Move the third clip to the front" · "Split the first clip at 5 s" · "Keep only 3–10 s of the first clip" |
| Speed | "Play clip 2 at half speed" · "Speed up every clip to 1.5×" · "Bullet time on the first clip" · "Ramp the first clip from 3× down to 0.5×" · "Remove the speed change from clip 2" |
| Colour & fades | "Teal & orange on all clips" · "Clip 1 black and white at 50%" · "Restore the flat drone footage" · "Brighter, less saturated second clip" · "Fade in 0.5 s and out 1 s on every clip" |
| Beat cutting | "Cut to the beat" · "Cut every 4 beats" · "Fast montage, at most two beats per clip" |
| Subtitles | "Add a Chinese subtitle 欢迎来到巴黎 from 3 to 5 s" · "Replace 巴黎 with Paris in the Chinese subtitles" · "Delete English subtitles after 20 s" · "Fix typos in the Chinese subtitles" |
| Picture content | "Delete the shots with cars" · "Slow down the part with the dog" · "Put a bullet-time ramp on the beach clip" · "Keep the best 3 s of every beach shot, on the beat" |
| Combined | "Delete clip 2, give the rest the warm film look and slow down the last clip" |

AI cannot export, transcribe speech into subtitles (it can start reading subtitles already in the picture), import media, change subtitle styles (font, size, position), move music or change its volume, or add dissolves; edits on locked tracks are refused. With MCP, a client chat can also read the project, seek, play/pause, undo/redo and save ("What clips are in my project?", "Jump to 30 s and play", "Undo that", "Save the project").

## AI account

Subtitle translation and AI editing use one AI account: Claude or Codex, through that tool's own command-line sign-in. **AI → AI Account…** (also in the app menu) lets you choose Claude or Codex and shows whether it is signed in, with the account. The dialog also edits that tool's command-line path and, for Claude, the Claude model; **Done** saves them and makes the choice the AI for both. **Sign In** opens Terminal running `claude auth login` or `codex login`; finish authorizing in the browser, and the status bar reports when it has gone through. Choosing one does not sign the other tool out, so Claude Code or Codex used outside the app keep working. Errors caused by an expired or missing sign-in (for example "OAuth session expired") show a **Sign in** button directly. The app never reads or stores passwords or tokens; when the model fails, its log folder under `~/Library/Application Support/VideoEditeur/ai-edit/` is kept so the path in the error opens.

## Keyboard shortcuts

Shortcuts never hijack text fields or modal dialogs:

| Action | Shortcut |
| --- | --- |
| New / Import Video / Open Project / Save | `⌘N` / `⌘O` / `⇧⌘O` / `⌘S` |
| Undo / Redo | `⌘Z` / `⇧⌘Z` |
| Play / Pause | `Space` |
| Add Media / Edit Clip & Effects | `⌘I` / `⌘E` |
| Split Clip at Playhead | `⌘B` |
| Add Split Line at Playhead / Split Export… | `⇧⌘B` / `⇧⌘E` |
| Jump to Previous / Next Split Line | `⌘[` / `⌘]` |
| Nudge Selected Subtitle (1 px / 10 px) or Split Line (0.1 s / 1 s) | `←` `→` (`↑` `↓` for subtitles), add `Shift` for larger step |
| Delete Selected Subtitle, Clip, Music, or Split Line | `Delete` or `Fn+Delete` |
| Cancel Drag / Exit Erase Mode / Exit Full Screen | `Esc` |
| Clip Speed / LUT Color Grade / Auto Cut to Beat / Highlight Reel | `⇧⌘R` / `⇧⌘L` / `⇧⌘J` / `⇧⌘H` |
| AI Edit / Find a Moment | `⌘K` / `⌘F` |
| Show/Hide Media / Inspector / Timeline Panel | `⌘1` / `⌘2` / `⌘3` |

## Interface language

Chinese is the default regardless of the macOS language. Choose **中文 / English** under the app's interface-language menu or in settings, the interface switches at once, without restarting, and keeps open projects, undo history and playback. The choice persists.

English covers app menus, panels, editing controls, generation progress, and application errors. Native file dialogs follow macOS. Interface language does not translate existing subtitles, project names, or paths, and does not change the generation language selection.

## Colour themes

**Appearance → Color Theme** switches the interface colours at once and remembers the choice: Dark (default) and Light; the light-based Sunny Day, Mango Paradise, Icy Mint, Cool Breeze, Bubblegum and Silky Pink; the dark-based Juicy Plum, Moonlight Glow, Mystical Forest, Spicy Red and Cool Slate; and **Use System Setting**, which follows the macOS light / dark appearance. The window background carries the theme colour, panels and the timeline are lightly tinted, and selection marks, segmented controls and highlights use the theme accent. Themes match the Windows edition and do not affect the video preview or exported video.

## Panels

The media panel on the left and the inspector on the right have two title-bar buttons, like Visual Studio tool windows: the pin (**Auto Hide**) folds the panel into a narrow vertical tab at the window edge, click the tab to bring it back; ✕ (**Close**) hides it, reopen it with **Appearance → Media panel / Inspector panel** (`⌘1` / `⌘2`). Panel widths are kept and the panel states are remembered.

## Local dependencies and project data

Configure paths through the toolbar gear or `⌘,`:

| Tool | Default path / requirement |
| --- | --- |
| ffmpeg | `/opt/homebrew/bin/ffmpeg`; used for audio extraction, no libass required |
| Python | `/opt/homebrew/anaconda3/bin/python3`; requires `mlx-whisper` or `faster-whisper` |
| Model | Set in **AI → AI Account…**, not in Settings. Choose **Codex** or **Claude**; the command-line path field follows the selection and each model keeps its own path. Claude keeps an executable configured path, otherwise detects `claude` in PATH, Homebrew, `~/.local/bin`, `~/.claude/local` and `~/.npm-global/bin`; it runs `claude -p` with tools disabled and a JSON schema. When Claude is selected, **Claude model** picks **Default** (the CLI's current default, no `--model`), **Opus**, **Sonnet** or **Haiku**. For Codex, **Codex model** starts with **Default** (no `-m`, the model in `~/.codex/config.toml`), followed by the models the installed Codex lists with `codex debug models`, in its priority order; a saved model it no longer lists stays at the end. Codex keeps an executable configured path; otherwise detects ChatGPT/Codex app bundles in `/Applications` and `~/Applications`, PATH, and common CLI install locations. AI Account shows the detected path; if none is found, configure it manually. Sign in beforehand; uses your default model and existing session, no API key required |
| Subtitle skill | Defaults to the bundled `Contents/Resources/SubtitleSkill`; both models read its `SKILL.md` translation rules. Requires `SKILL.md` and `scripts/transcribe_srt.py` |

Subtitle validation accepts equivalent ellipsis-only cues (`...` → `……`); empty translations and untranslated French sentences are still rejected.

Transcription runs locally and may download a Whisper model on first use. Subtitle text is sent to the selected model (Codex or Claude) for online translation and uses account quota; source video and audio are not sent. Codex runs read-only and Claude runs with all tools disabled; both return structured translations with IDs, rather than executing media commands. Saved settings from earlier versions keep Codex.

MLX is tried first, with faster-whisper as fallback. MLX and video export checks need access to Metal and system media services; a restricted sandbox can prevent these checks from running correctly.

Recovery data, task logs, temporary audio, and internal SRT files live in `~/Library/Application Support/VideoEditeur/`. Each launch starts a blank project; previous projects and generation tasks are not restored automatically. Open a saved `.frzh`, or `Recovery.frzh` in that folder, with **Open Project** (`⇧⌘O`). Interrupted generation retains batch caches for continuation. Manual edits start a new task so retries do not overwrite them. Unnamed projects are archived under `Recovered Projects/` before switching videos. Task caches are not automatically removed; you can clean `Jobs/` when no task is running.

Projects reference media without copying it. Share the source files alongside a `.frzh` project. Inputs must be decodable by AVFoundation. Subtitles are burned into the video; SRT files can be exported with the video or on their own (see “Subtitle files with the video”). Per-clip speed and speed ramps are supported (see “Clip speed and speed ramps”). It does not include picture-in-picture layers, general keyframe animation, or soft-subtitle muxing.

## Building and verification

```sh
# Core checks: no network or account required
./scripts/check.sh
# Build and package the current application
./scripts/build-app.sh
# Zip it for sharing (keeps permissions and signature; checks the unzipped copy)
# Not notarized: on another Mac, after the first blocked launch use System Settings › Privacy & Security › Open Anyway
./scripts/package-zip.sh
# Publish VERSION as a GitHub release, which installed copies offer as an update (raise VERSION, commit and push first)
./scripts/release.sh
# Update the app bundle this runs from, without dialogs, and reopen it: run it from a throwaway copy
/tmp/copy/VideoEditeur.app/Contents/MacOS/VideoEditeur --smoke-update
# Rendering/encoding in a normal macOS session; use a valid local video
dist/VideoEditeur.app/Contents/MacOS/VideoEditeur --smoke-export input.mp4 /tmp/output.mp4
# Split lines (add/move/nudge/delete + undo/redo), re-encode batch MP4+SRT export, and fast lossless passthrough split
dist/VideoEditeur.app/Contents/MacOS/VideoEditeur --smoke-split-export input.mp4 /tmp/video-editeur-split-export
# Process cancellation, timeout, recovery, export cancellation, source protection
dist/VideoEditeur.app/Contents/MacOS/VideoEditeur --smoke-services input.mp4 /tmp/video-editeur-service-checks
# MCP stdio ↔ app bridge, LUT rendering, clip speed/ramps, music waveform, beat detection and auto cut, AI Vision (all media optional)
dist/VideoEditeur.app/Contents/MacOS/VideoEditeur --check-ai-tools input.mp4 music.m4a footage.mp4
# On-screen subtitle OCR on this Mac (no model, no network); region bottom20/top20/x,y,w,h, language fr/en
dist/VideoEditeur.app/Contents/MacOS/VideoEditeur --smoke-ocr input.mp4 /tmp/ocr.srt bottom20 fr
# Real Whisper + translation with the selected model (Codex or Claude): downloads/uses models and consumes account quota
dist/VideoEditeur.app/Contents/MacOS/VideoEditeur --smoke-generate french.mp4 /tmp/video-editeur-generation
```

`CoreChecks` uses a standalone assertion runner without the full Xcode XCTest runtime. Checks cover SRT parsing, time boundaries, translation IDs, project persistence, geometry, and editing rules. Use a fresh directory for service checks, which intentionally preserve checkpoints.

For media regression checks, rebuild first, then run `./scripts/smoke-media.sh` or `./scripts/check-editing.sh`. These require ffmpeg/ffprobe; editing/HDR checks also require libx265. The editing script generates temporary landscape/portrait sources, audio tracks, and HLG/PQ gradients to check sequence duration, transcription audio, 10-bit output, color tags, and highlight gradations.

See [VALIDATION.md](VALIDATION.md) for recorded results and limitations. Real generation sends subtitle text and consumes account quota; it is unnecessary for ordinary UI changes.

## Code structure and contribution notes

- `Sources/SubtitleCore`: versioned projects, subtitle/music models, clip time mapping and speed, split-line slicing and lossless passthrough rules, SRT, translation merging, geometry, beat detection, LUT parsing, footage search and highlight scoring, AI/MCP tool definitions, and interface localization.
- `Sources/VideoEditeur`: AppKit controllers, timeline, shared text rendering, custom AVVideoCompositing, H.264/AAC, 10-bit HEVC and lossless passthrough split export, local tool tasks (Whisper, Codex/Claude), Apple Vision footage analysis, the MCP bridge and AI editing.
- `Tests/CoreChecks`: core checks independent of network access and accounts.

Subtitle times use integer milliseconds and half-open intervals `[start, end)`. Stable UUIDs associate transcriptions with translations. French and Chinese tracks are edited separately. Export captures a project snapshot, applies source rotation, and rounds dimensions to even values for H.264 encoding.

See [AGENTS.md](AGENTS.md) for repository conventions covering compatibility, undo, preview/export consistency, music duration, and verification. Documentation-only changes do not require an application rebuild.

The subtitle skill source is `Assets/Skills/video-generate-multilingual-subtitles/` and is bundled at build time. The bundled version is used by default; a custom skill path can be set in Settings. Translation uses the bundled multilingual rules. English subtitles default to Arial, size 70, width 98%.
