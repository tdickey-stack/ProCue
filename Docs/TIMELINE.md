# Timeline mode

Available in ProCue 0.8.0 and later.

## Use the editor

1. Choose **Timeline** in the header, or **Display → Timeline Mode** (Command-3). Compact Show also supports the menu shortcut.
2. Choose a song on the left. The song browser follows the existing Playlist / Timecode sort preference. Each playlist occurrence and arrangement has its own grid.
3. **Slip** is the default. Drag a cue block horizontally to move just that cue, to the nearest frame. Its left edge is the cue time; block width is a visual handle, not a duration. Dense cues stack so they can still be selected.
4. Choose **Grid** to snap dragged cues to a musical grid. Enter a quarter-note **BPM** (20–400) and the absolute timecode of **Beat 1**, then click **Set Grid** or press Return. Beat 1 defaults to the first recorded cue; set it to the real musical downbeat when needed. **Use Selected Cue** aligns Beat 1 to that cue.
5. Choose one bar, whole, half, quarter, eighth, sixteenth, thirty-second, eighth-triplet, or sixteenth-triplet spacing. **Beats/bar** counts quarter notes and controls bar labels/the bar subdivision. BPM and bar spacing are constant for each song in this version.
6. Use the zoom slider and horizontal scroll bar, **Fit Song**, and **Find Cue** to navigate. Select a block and use the arrow buttons or Left/Right keys to nudge one frame in Slip or one subdivision in Grid. Double-click a block to open the existing cue editor.

The ruler shows absolute SMPTE timecode; Grid adds bar labels and beat lines. Snap positions use real frame rates and round each absolute musical position independently, including at fractional and drop-frame rates. Zooming out thins visible grid lines while preserving the selected snapping interval.

Dragging previews the position before release; Escape cancels the drag. Each completed move is one **Undo Move Cue** action. Moving a cue never sends a slide command. Record/Follow and Show Lock make the timeline read-only. Take Over remains visible. A drag into another enabled cue's exact timestamp is rejected with an explanation. Moving across another cue is allowed and changes their chronological playback order.

Grid settings are saved with the show and restored by Undo/Redo. Moving the first cue keeps Beat 1 fixed. Shifting the entire song moves its saved Beat 1 by the same amount. Changing BPM or subdivision never automatically quantizes existing cues. Existing show files load normally; older ProCue versions can read the cues but discard the additional grid settings if they re-save the file.

Timeline mode edits cue timing and displays incoming LTC. It does not load audio or change the master Playback clock by dragging/scrubbing the ruler.
